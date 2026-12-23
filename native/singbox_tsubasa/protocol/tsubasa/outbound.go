//go:build with_tsubasa

package tsubasa

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/AFK-in-RL/tsubasa/crypto"
	"github.com/AFK-in-RL/tsubasa/relay"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common"
	"github.com/sagernet/sing/common/bufio"
	"github.com/sagernet/sing/common/control"
	E "github.com/sagernet/sing/common/exceptions"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/service"
)

const handshakeDeadline = 12 * time.Second

func RegisterOutbound(registry *outbound.Registry) {
	outbound.Register[option.TsubasaOutboundOptions](registry, C.TypeTsubasa, NewOutbound)
}

var (
	_ adapter.Outbound                = (*Outbound)(nil)
	_ adapter.InterfaceUpdateListener = (*Outbound)(nil)
	_ adapter.IdleConnectionKeeper    = (*Outbound)(nil)
	_ adapter.OutboundWithMultiplex   = (*Outbound)(nil)
)

type Outbound struct {
	outbound.Adapter
	baseCtx   context.Context
	ctx       context.Context
	cancel    context.CancelFunc
	logger    log.ContextLogger
	server    M.Socksaddr
	dnsRouter adapter.DNSRouter
	relayCfg  relay.Config

	mu       sync.Mutex
	session  *clientSession
	keepIdle atomic.Bool
}

type clientSession struct {
	ctx      context.Context
	cancel   context.CancelFunc
	app      *idlePacketIO
	client   *relay.Client
	ready    chan struct{}
	startErr error
	closeMu  sync.Once
}

func (s *clientSession) close() {
	s.closeMu.Do(func() {
		if s.cancel != nil {
			s.cancel()
		}
		if s.app != nil {
			_ = s.app.Close()
			s.app.WakeRead()
		}
	})
}

func NewOutbound(ctx context.Context, router adapter.Router, logger log.ContextLogger, tag string, options option.TsubasaOutboundOptions) (adapter.Outbound, error) {
	server := options.ServerOptions.Build()
	if !server.IsValid() || server.Port == 0 {
		return nil, E.New("invalid tsubasa server address")
	}
	if strings.TrimSpace(options.Password) == "" {
		return nil, E.New("missing tsubasa password")
	}

	win, err := relay.ParseWindowIPTotal("auto")
	if err != nil {
		return nil, E.Cause(err, "parse tsubasa window")
	}
	pol, err := relay.ParsePolicy("auto")
	if err != nil {
		return nil, E.Cause(err, "parse tsubasa policy")
	}

	fecEnabled := true
	if options.FEC != nil {
		fecEnabled = *options.FEC
	}
	harqEnabled := true
	if options.HARQ != nil {
		harqEnabled = *options.HARQ
	}
	mtu := options.MTU
	if mtu <= 0 {
		mtu = 1452
	}
	paths := options.Paths
	if paths <= 0 {
		paths = 4
	}
	transport := strings.ToLower(strings.TrimSpace(options.Transport))
	if transport == "" {
		transport = "udp"
	}
	look := strings.ToLower(strings.TrimSpace(options.Look))
	lookName := strings.TrimSpace(options.LookName)
	if look == "quic" && lookName == "" {
		if server.IsDomain() {
			lookName = server.Fqdn
		} else {
			lookName = "www.cloudflare.com"
		}
	}

	controlFunc := buildControlFunc(ctx, options.DialerOptions)
	cfg := relay.Config{
		PSK:        crypto.DerivePSK(options.Password),
		Win:        win,
		MaxWire:    mtu,
		Policy:     pol,
		Calibrate:  true,
		FEC:        relay.FECConfig{Enabled: fecEnabled, MaxGen: 16, ResidualTarget: 0.001, HARQ: harqEnabled},
		Obfs:       options.Obfs && look == "",
		ObfsPrefix: strings.TrimSpace(options.ObfsPrefix),
		Look:       look,
		LookName:   lookName,
		Reorder:    true,
		Transport:  transport,
		Paths:      paths,
		Hop:        time.Duration(options.Hop),
		Control:    controlFunc,
	}
	cfg.Calib.DiscoverMTU = true
	if err := cfg.Validate(); err != nil {
		return nil, E.Cause(err, "validate tsubasa config")
	}

	networkList := options.Network.Build()
	outCtx, outCancel := context.WithCancel(ctx)
	return &Outbound{
		Adapter:   outbound.NewAdapterWithDialerOptions(C.TypeTsubasa, tag, networkList, options.DialerOptions),
		baseCtx:   ctx,
		ctx:       outCtx,
		cancel:    outCancel,
		logger:    logger,
		server:    server,
		dnsRouter: service.FromContext[adapter.DNSRouter](ctx),
		relayCfg:  cfg,
	}, nil
}

func buildControlFunc(ctx context.Context, options option.DialerOptions) control.Func {
	var controlFunc control.Func
	networkManager := service.FromContext[adapter.NetworkManager](ctx)
	platformInterface := service.FromContext[adapter.PlatformInterface](ctx)
	var interfaceFinder control.InterfaceFinder
	if networkManager != nil {
		interfaceFinder = networkManager.InterfaceFinder()
	} else {
		interfaceFinder = control.NewDefaultInterfaceFinder()
	}
	if options.BindInterface != "" {
		controlFunc = control.Append(controlFunc, control.BindToInterface(interfaceFinder, options.BindInterface, -1))
	} else if networkManager != nil {
		defaultOptions := networkManager.DefaultOptions()
		if defaultOptions.BindInterface != "" {
			controlFunc = control.Append(controlFunc, control.BindToInterface(interfaceFinder, defaultOptions.BindInterface, -1))
		} else if networkManager.AutoDetectInterface() {
			if platformInterface != nil && platformInterface.UsePlatformNetworkInterfaces() {
				controlFunc = control.Append(controlFunc, networkManager.ProtectFunc())
			} else {
				controlFunc = control.Append(controlFunc, networkManager.AutoDetectInterfaceFunc())
			}
		}
		if C.IsLinux && options.RoutingMark == 0 && defaultOptions.RoutingMark != 0 {
			controlFunc = control.Append(controlFunc, control.RoutingMark(defaultOptions.RoutingMark))
		}
	}
	if C.IsLinux && options.RoutingMark > 0 {
		controlFunc = control.Append(controlFunc, control.RoutingMark(uint32(options.RoutingMark)))
	}
	if networkManager != nil {
		controlFunc = control.Append(controlFunc, networkManager.AutoRedirectOutputMarkFunc())
	}
	if options.ProtectPath != "" {
		controlFunc = control.Append(controlFunc, control.ProtectPath(options.ProtectPath))
	}
	return controlFunc
}

func (h *Outbound) Start(stage adapter.StartStage, scope *adapter.Scope) error {
	if stage != adapter.StartStateInitialize {
		return nil
	}
	scope.Add(func() error {
		h.cancel()
		h.resetSession()
		return nil
	})
	return nil
}

func (h *Outbound) MultiplexEnabled() bool {
	return true
}

func (h *Outbound) SetKeepIdleConnections(keep bool) {
	h.keepIdle.Store(keep)
}

func (h *Outbound) CloseIdleConnections() {
	if h.keepIdle.Load() {
		return
	}
	h.mu.Lock()
	sess := h.session
	if sess != nil {
		select {
		case <-sess.ready:
			if sess.client != nil && sess.client.StreamsOpen() == 0 {
				h.session = nil
			} else {
				sess = nil
			}
		default:
			sess = nil
		}
	}
	h.mu.Unlock()
	if sess != nil {
		go func() {
			sess.close()
			if sess.client != nil {
				sess.client.Wait()
			}
		}()
	}
}

func (h *Outbound) InterfaceUpdated(_ context.Context) {
	h.resetSession()
}

func (h *Outbound) resetSession() {
	h.mu.Lock()
	sess := h.session
	h.session = nil
	h.mu.Unlock()
	if sess != nil {
		go func() {
			sess.close()
			if sess.client != nil {
				<-sess.ready
				sess.client.Wait()
			}
		}()
	}
}

func (h *Outbound) resolveServerAddrs(ctx context.Context) ([]*net.UDPAddr, error) {
	if h.server.IsIP() {
		return []*net.UDPAddr{net.UDPAddrFromAddrPort(h.server.AddrPort())}, nil
	}
	var ips []netip.Addr
	if h.dnsRouter != nil {
		addrs, err := h.dnsRouter.Lookup(ctx, h.server.Fqdn, adapter.DNSQueryOptions{})
		if err == nil && len(addrs) > 0 {
			ips = addrs
		}
	}
	if len(ips) == 0 {
		addrs, err := net.DefaultResolver.LookupNetIP(ctx, "ip", h.server.Fqdn)
		if err != nil {
			return nil, E.Cause(err, "resolve tsubasa server ", h.server.Fqdn)
		}
		ips = addrs
	}
	out := make([]*net.UDPAddr, 0, len(ips))
	for _, ip := range ips {
		unmapped := ip.Unmap()
		out = append(out, &net.UDPAddr{
			IP:   unmapped.AsSlice(),
			Port: int(h.server.Port),
		})
	}
	if len(out) == 0 {
		return nil, E.New("no addresses resolved for ", h.server.Fqdn)
	}
	return out, nil
}

func (h *Outbound) ensureClient(ctx context.Context) (*relay.Client, error) {
	if err := h.ctx.Err(); err != nil {
		return nil, err
	}
	for {
		h.mu.Lock()
		sess := h.session
		if sess != nil && sess.ctx.Err() != nil {
			h.session = nil
			sess = nil
		}
		creator := false
		if sess == nil {
			sessCtx, sessCancel := context.WithCancel(h.ctx)
			sess = &clientSession{
				ctx:    sessCtx,
				cancel: sessCancel,
				app:    newIdlePacketIO(),
				ready:  make(chan struct{}),
			}
			h.session = sess
			creator = true
		}
		h.mu.Unlock()

		if creator {
			h.startSession(sess)
		}

		select {
		case <-sess.ready:
			if sess.startErr != nil {
				return nil, sess.startErr
			}
			if sess.ctx.Err() != nil {
				continue
			}
			return sess.client, nil
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-h.ctx.Done():
			return nil, h.ctx.Err()
		}
	}
}

func (h *Outbound) startSession(sess *clientSession) {
	defer close(sess.ready)

	resolveCtx, resolveCancel := context.WithTimeout(sess.ctx, handshakeDeadline)
	addrs, err := h.resolveServerAddrs(resolveCtx)
	resolveCancel()
	if err != nil {
		sess.startErr = err
		sess.close()
		h.clearFailedSession(sess)
		return
	}

	cli := relay.NewPacketClient(sess.app, addrs, h.relayCfg, 15*time.Second)
	sess.client = cli

	timer := time.AfterFunc(handshakeDeadline, func() {
		sess.close()
	})
	err = cli.Start(sess.ctx)
	stopped := timer.Stop()
	if err == nil && (!stopped || sess.ctx.Err() != nil) {
		err = E.New("tsubasa handshake timed out")
	}
	if err != nil {
		if errors.Is(err, context.Canceled) && h.ctx.Err() == nil {
			err = E.New("tsubasa handshake timed out reaching ", h.server)
		}
		sess.startErr = err
		sess.close()
		h.clearFailedSession(sess)
		return
	}
}

func (h *Outbound) clearFailedSession(sess *clientSession) {
	h.mu.Lock()
	if h.session == sess {
		h.session = nil
	}
	h.mu.Unlock()
}

func (h *Outbound) DialContext(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	ctx, metadata := adapter.ExtendContext(ctx)
	metadata.Outbound = h.Tag()
	metadata.Destination = destination

	switch N.NetworkName(network) {
	case N.NetworkTCP:
		if !common.Contains(h.Network(), N.NetworkTCP) {
			return nil, E.New("TCP disabled on tsubasa outbound")
		}
		h.logger.InfoContext(ctx, "outbound connection to ", destination)
		cli, err := h.ensureClient(ctx)
		if err != nil {
			return nil, err
		}
		conn, err := cli.OpenStream(destination.String())
		if err != nil {
			return nil, E.Cause(err, "open tsubasa stream to ", destination)
		}
		return conn, nil
	case N.NetworkUDP:
		if !common.Contains(h.Network(), N.NetworkUDP) {
			return nil, E.New("UDP disabled on tsubasa outbound")
		}
		pConn, err := h.ListenPacket(ctx, destination)
		if err != nil {
			return nil, err
		}
		return bufio.NewBindPacketConn(pConn, destination), nil
	default:
		return nil, E.New("unsupported network: ", network)
	}
}

func (h *Outbound) ListenPacket(ctx context.Context, destination M.Socksaddr) (net.PacketConn, error) {
	ctx, metadata := adapter.ExtendContext(ctx)
	metadata.Outbound = h.Tag()
	metadata.Destination = destination

	if !common.Contains(h.Network(), N.NetworkUDP) {
		return nil, E.New("UDP disabled on tsubasa outbound")
	}
	h.logger.InfoContext(ctx, "outbound packet connection to ", destination)
	cli, err := h.ensureClient(ctx)
	if err != nil {
		return nil, err
	}
	if !cli.DatagramsAvailable() {
		return nil, E.New("tsubasa server does not advertise UDP datagram streams")
	}
	return newTsubasaPacketConn(h.ctx, cli), nil
}

type idlePacketIO struct {
	wake   chan struct{}
	closed chan struct{}
	once   sync.Once
}

func newIdlePacketIO() *idlePacketIO {
	return &idlePacketIO{
		wake:   make(chan struct{}, 1),
		closed: make(chan struct{}),
	}
}

func (a *idlePacketIO) WakeRead() {
	select {
	case a.wake <- struct{}{}:
	default:
	}
}

func (a *idlePacketIO) ReadPacket() ([]byte, error) {
	select {
	case <-a.closed:
		return nil, relay.ErrNoPacket
	case <-a.wake:
		return nil, relay.ErrNoPacket
	case <-time.After(time.Second):
		return nil, relay.ErrNoPacket
	}
}

func (a *idlePacketIO) WritePacket(_ []byte) error {
	return nil
}

func (a *idlePacketIO) Close() error {
	a.once.Do(func() {
		close(a.closed)
	})
	return nil
}

type inboundUDP struct {
	data []byte
	addr net.Addr
}

type tsubasaPacketConn struct {
	parentCtx context.Context
	client    *relay.Client

	mu      sync.Mutex
	flows   map[string]relay.DatagramFlow
	closed  bool
	closeCh chan struct{}
	inCh    chan inboundUDP

	deadlineMu   sync.Mutex
	readDeadline time.Time
	deadlineWake chan struct{}
}

func newTsubasaPacketConn(parentCtx context.Context, client *relay.Client) *tsubasaPacketConn {
	return &tsubasaPacketConn{
		parentCtx:    parentCtx,
		client:       client,
		flows:        make(map[string]relay.DatagramFlow),
		closeCh:      make(chan struct{}),
		inCh:         make(chan inboundUDP, 256),
		deadlineWake: make(chan struct{}, 1),
	}
}

func (c *tsubasaPacketConn) getOrOpenFlow(dest M.Socksaddr) (relay.DatagramFlow, error) {
	key := dest.String()
	c.mu.Lock()
	if c.closed {
		c.mu.Unlock()
		return nil, net.ErrClosed
	}
	if existing, ok := c.flows[key]; ok {
		c.mu.Unlock()
		return existing, nil
	}
	c.mu.Unlock()

	flow, err := c.client.OpenUDP(key)
	if err != nil {
		return nil, err
	}

	c.mu.Lock()
	if c.closed {
		c.mu.Unlock()
		_ = flow.Close()
		return nil, net.ErrClosed
	}
	if existing, ok := c.flows[key]; ok {
		c.mu.Unlock()
		_ = flow.Close()
		return existing, nil
	}
	c.flows[key] = flow
	c.mu.Unlock()

	go c.pumpFlow(key, dest, flow)
	return flow, nil
}

func (c *tsubasaPacketConn) pumpFlow(key string, dest M.Socksaddr, flow relay.DatagramFlow) {
	var retAddr net.Addr
	if dest.IsIP() {
		retAddr = dest.UDPAddr()
	} else {
		retAddr = dest
	}
	defer func() {
		_ = flow.Close()
		c.mu.Lock()
		if c.flows[key] == flow {
			delete(c.flows, key)
		}
		c.mu.Unlock()
	}()
	for {
		pkt, err := flow.ReadDatagram()
		if err != nil {
			return
		}
		cp := append([]byte(nil), pkt...)
		select {
		case c.inCh <- inboundUDP{data: cp, addr: retAddr}:
		case <-c.closeCh:
			return
		case <-c.parentCtx.Done():
			return
		}
	}
}

func (c *tsubasaPacketConn) ReadFrom(p []byte) (int, net.Addr, error) {
	for {
		c.deadlineMu.Lock()
		dl := c.readDeadline
		c.deadlineMu.Unlock()

		var timer *time.Timer
		var timeoutCh <-chan time.Time
		if !dl.IsZero() {
			wait := time.Until(dl)
			if wait <= 0 {
				return 0, nil, os.ErrDeadlineExceeded
			}
			timer = time.NewTimer(wait)
			timeoutCh = timer.C
		}

		select {
		case item := <-c.inCh:
			if timer != nil {
				timer.Stop()
			}
			n := copy(p, item.data)
			return n, item.addr, nil
		case <-timeoutCh:
			return 0, nil, os.ErrDeadlineExceeded
		case <-c.deadlineWake:
			if timer != nil {
				timer.Stop()
			}
			continue
		case <-c.closeCh:
			if timer != nil {
				timer.Stop()
			}
			return 0, nil, net.ErrClosed
		case <-c.parentCtx.Done():
			if timer != nil {
				timer.Stop()
			}
			return 0, nil, net.ErrClosed
		}
	}
}

func (c *tsubasaPacketConn) WriteTo(p []byte, addr net.Addr) (int, error) {
	dest := M.SocksaddrFromNet(addr)
	if !dest.IsValid() || dest.Port == 0 {
		return 0, E.New("invalid UDP target address: ", addr)
	}
	flow, err := c.getOrOpenFlow(dest)
	if err != nil {
		return 0, err
	}
	if err := flow.SendDatagram(p); err != nil && !errors.Is(err, relay.ErrDatagramTooLarge) {
		return 0, err
	}
	return len(p), nil
}

func (c *tsubasaPacketConn) Close() error {
	c.mu.Lock()
	if c.closed {
		c.mu.Unlock()
		return nil
	}
	c.closed = true
	close(c.closeCh)
	flows := make([]relay.DatagramFlow, 0, len(c.flows))
	for k, f := range c.flows {
		flows = append(flows, f)
		delete(c.flows, k)
	}
	c.mu.Unlock()
	for _, f := range flows {
		_ = f.Close()
	}
	return nil
}

func (c *tsubasaPacketConn) LocalAddr() net.Addr {
	return &net.UDPAddr{IP: net.IPv4zero, Port: 0}
}

func (c *tsubasaPacketConn) SetDeadline(t time.Time) error {
	return c.SetReadDeadline(t)
}

func (c *tsubasaPacketConn) SetReadDeadline(t time.Time) error {
	c.deadlineMu.Lock()
	c.readDeadline = t
	c.deadlineMu.Unlock()
	select {
	case c.deadlineWake <- struct{}{}:
	default:
	}
	return nil
}

func (c *tsubasaPacketConn) SetWriteDeadline(_ time.Time) error {
	return nil
}
