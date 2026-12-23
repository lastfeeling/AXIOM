//go:build !with_tsubasa

package include

import (
	"context"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	E "github.com/sagernet/sing/common/exceptions"
)

func registerTsubasaOutbound(registry *outbound.Registry) {
	outbound.Register[option.TsubasaOutboundOptions](registry, C.TypeTsubasa, func(ctx context.Context, router adapter.Router, logger log.ContextLogger, tag string, options option.TsubasaOutboundOptions) (adapter.Outbound, error) {
		return nil, E.New(`tsubasa outbound is not included in this build, rebuild with -tags with_tsubasa`)
	})
}
