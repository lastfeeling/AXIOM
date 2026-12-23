import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/compiler/singbox_config_compiler.dart';
import '../../core/l10n/app_i18n.dart';
import '../../core/utils/formatters.dart';
import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';
import '../settings/settings_subscreens.dart';

class NodeEditorScreen extends ConsumerStatefulWidget {
  const NodeEditorScreen({super.key, this.initialNode});

  final ProxyNode? initialNode;

  @override
  ConsumerState<NodeEditorScreen> createState() => _NodeEditorScreenState();
}

class _NodeEditorScreenState extends ConsumerState<NodeEditorScreen> {
  final _formKey = GlobalKey<FormState>();

  late ProxyProtocol _protocol;
  late TransportType _transport;
  late TlsSecurityType _tls;
  late String _groupId;
  String? _detourNodeId;
  bool _allowInsecure = false;
  bool _tlsFragment = false;
  bool _tlsRecordFragment = false;
  bool _echEnabled = false;
  bool _tsubasaFec = true;
  late String _tsubasaCamouflage;

  late final TextEditingController _nameCtrl;
  late final TextEditingController _serverCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _uuidCtrl;
  late final TextEditingController _passwordCtrl;
  late final TextEditingController _usernameCtrl;
  late final TextEditingController _methodCtrl;
  late final TextEditingController _flowCtrl;
  late final TextEditingController _pathCtrl;
  late final TextEditingController _hostCtrl;
  late final TextEditingController _serviceNameCtrl;
  late final TextEditingController _sniCtrl;
  late final TextEditingController _alpnCtrl;
  late final TextEditingController _fpCtrl;
  late final TextEditingController _pbkCtrl;
  late final TextEditingController _sidCtrl;
  late final TextEditingController _echConfigCtrl;
  late final TextEditingController _obfsTypeCtrl;
  late final TextEditingController _obfsPassCtrl;
  late final TextEditingController _mportCtrl;
  late final TextEditingController _hopIntervalCtrl;
  late final TextEditingController _upMbpsCtrl;
  late final TextEditingController _downMbpsCtrl;
  late final TextEditingController _wgPrivKeyCtrl;
  late final TextEditingController _wgPubKeyCtrl;
  late final TextEditingController _wgPskCtrl;
  late final TextEditingController _wgAddrCtrl;
  late final TextEditingController _wgReservedCtrl;
  late final TextEditingController _wgMtuCtrl;
  late final TextEditingController _tsubasaLookNameCtrl;
  late final TextEditingController _tsubasaPathsCtrl;

  @override
  void initState() {
    super.initState();
    final n = widget.initialNode;
    final ui = ref.read(appStateProvider);
    _protocol = n?.protocol ?? ProxyProtocol.vless;
    _transport = n?.transport ?? TransportType.tcp;
    _tls = n?.tls ?? TlsSecurityType.tls;
    _groupId = n?.groupId ?? ui.activeGroup.id;
    _detourNodeId = n?.detourNodeId;
    _allowInsecure = n?.allowInsecure ?? false;
    _tlsFragment = n?.tlsFragment ?? false;
    _tlsRecordFragment = n?.tlsRecordFragment ?? false;
    _echEnabled = n?.echEnabled ?? false;
    _tsubasaFec = n?.tsubasaFec ?? true;
    _tsubasaCamouflage = (n != null && n.tsubasaLook.isNotEmpty)
        ? n.tsubasaLook
        : ((n?.tsubasaObfs == true) ? 'obfs' : (n == null ? 'quic' : 'none'));

    _nameCtrl = TextEditingController(text: n?.name ?? '');
    _serverCtrl = TextEditingController(text: n?.server ?? '');
    _portCtrl = TextEditingController(
      text: (n?.port ?? _protocol.defaultPort).toString(),
    );
    _uuidCtrl = TextEditingController(text: n?.uuid ?? '');
    _passwordCtrl = TextEditingController(text: n?.password ?? '');
    _usernameCtrl = TextEditingController(text: n?.username ?? '');
    _methodCtrl = TextEditingController(text: n?.method ?? '');
    _flowCtrl = TextEditingController(text: n?.flow ?? '');
    _pathCtrl = TextEditingController(text: n?.path ?? '');
    _hostCtrl = TextEditingController(text: n?.host ?? '');
    _serviceNameCtrl = TextEditingController(text: n?.serviceName ?? '');
    _sniCtrl = TextEditingController(text: n?.sni ?? '');
    _alpnCtrl = TextEditingController(text: n?.alpn.join(',') ?? '');
    _fpCtrl = TextEditingController(text: n?.fingerprint ?? 'chrome');
    _pbkCtrl = TextEditingController(text: n?.realityPublicKey ?? '');
    _sidCtrl = TextEditingController(text: n?.realityShortId ?? '');
    _echConfigCtrl = TextEditingController(text: n?.echConfig ?? '');
    _obfsTypeCtrl = TextEditingController(text: n?.obfsType ?? '');
    _obfsPassCtrl = TextEditingController(text: n?.obfsPassword ?? '');
    _mportCtrl = TextEditingController(text: n?.serverPorts ?? '');
    _hopIntervalCtrl = TextEditingController(
      text: n?.hopIntervalSec?.toString() ?? '',
    );
    _upMbpsCtrl = TextEditingController(text: n?.upMbps?.toString() ?? '');
    _downMbpsCtrl = TextEditingController(text: n?.downMbps?.toString() ?? '');
    _wgPrivKeyCtrl = TextEditingController(text: n?.wgPrivateKey ?? '');
    _wgPubKeyCtrl = TextEditingController(text: n?.wgPublicKey ?? '');
    _wgPskCtrl = TextEditingController(text: n?.wgPreSharedKey ?? '');
    _wgAddrCtrl = TextEditingController(
      text: (n != null && n.wgLocalAddresses.isNotEmpty)
          ? n.wgLocalAddresses.join(', ')
          : '172.16.0.2/32',
    );
    _wgReservedCtrl = TextEditingController(
      text: (n != null && n.wgReserved.isNotEmpty)
          ? n.wgReserved.join(',')
          : '',
    );
    _wgMtuCtrl = TextEditingController(text: n?.wgMtu?.toString() ?? '');
    _tsubasaLookNameCtrl = TextEditingController(
      text: n?.tsubasaLookName.isNotEmpty == true
          ? n!.tsubasaLookName
          : 'www.cloudflare.com',
    );
    _tsubasaPathsCtrl = TextEditingController(
      text: (n?.tsubasaPaths ?? 4).toString(),
    );
  }

  @override
  void dispose() {
    for (final c in [
      _nameCtrl,
      _serverCtrl,
      _portCtrl,
      _uuidCtrl,
      _passwordCtrl,
      _usernameCtrl,
      _methodCtrl,
      _flowCtrl,
      _pathCtrl,
      _hostCtrl,
      _serviceNameCtrl,
      _sniCtrl,
      _alpnCtrl,
      _fpCtrl,
      _pbkCtrl,
      _sidCtrl,
      _echConfigCtrl,
      _obfsTypeCtrl,
      _obfsPassCtrl,
      _mportCtrl,
      _hopIntervalCtrl,
      _upMbpsCtrl,
      _downMbpsCtrl,
      _wgPrivKeyCtrl,
      _wgPubKeyCtrl,
      _wgPskCtrl,
      _wgAddrCtrl,
      _wgReservedCtrl,
      _wgMtuCtrl,
      _tsubasaLookNameCtrl,
      _tsubasaPathsCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _formCard(BuildContext context, String title, List<Widget> children) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 14, bottom: 7),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: MifanSurfaceLevel.card.colorOf(scheme),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final candidateRelays = ui.data.nodes
        .where((n) => n.id != widget.initialNode?.id)
        .toList();

    return LiquidGlassBackdrop(
      enabled: ui.data.settings.liquidGlassEnabled,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(
            widget.initialNode == null ? tr('New Node') : tr('Edit Node'),
          ),
          actions: [
            FilledButton(
              onPressed: _save,
              child: Text(tr('Save')),
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: Form(
          key: _formKey,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
                children: [
                  _formCard(context, tr('Basic Info'), [
                    DropdownButtonFormField<ProxyProtocol>(
                      initialValue: _protocol,
                      decoration: InputDecoration(labelText: tr('Protocol')),
                      items: [
                        for (final p in ProxyProtocol.values)
                          DropdownMenuItem(
                            value: p,
                            child: Text(p.displayName),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            if (_portCtrl.text.isEmpty ||
                                _portCtrl.text ==
                                    _protocol.defaultPort.toString()) {
                              _protocol = v;
                              _portCtrl.text = v.defaultPort.toString();
                            } else {
                              _protocol = v;
                            }
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _nameCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Node Name'),
                        hintText: 'Tokyo-Edge-01',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextFormField(
                            controller: _serverCtrl,
                            decoration: InputDecoration(
                              labelText: tr('Server'),
                              hintText: tr('Domain or IP'),
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? tr('Server is required')
                                : null,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextFormField(
                            controller: _portCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(labelText: tr('Port')),
                            validator: (v) {
                              final p = int.tryParse(v ?? '');
                              if (p == null || p < 1 || p > 65535) {
                                return tr('Invalid port');
                              }
                              return null;
                            },
                          ),
                        ),
                      ],
                    ),
                  ]),
                  if (_protocol == ProxyProtocol.wireguard) ...[
                    const SizedBox(height: 16),
                    _formCard(context, 'WireGuard', [
                      TextFormField(
                        controller: _wgPrivKeyCtrl,
                        decoration: InputDecoration(
                          labelText: tr('Private Key'),
                        ),
                        validator: (v) =>
                            (_protocol == ProxyProtocol.wireguard &&
                                    (v == null || v.trim().isEmpty))
                                ? tr('Required')
                                : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _wgPubKeyCtrl,
                        decoration: InputDecoration(
                          labelText: tr('Peer Public Key'),
                        ),
                        validator: (v) =>
                            (_protocol == ProxyProtocol.wireguard &&
                                    (v == null || v.trim().isEmpty))
                                ? tr('Required')
                                : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _wgPskCtrl,
                        decoration: InputDecoration(
                          labelText: tr('Pre-Shared Key'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _wgAddrCtrl,
                        decoration: InputDecoration(
                          labelText: tr('Local Address'),
                          hintText: '172.16.0.2/32, 2606:4700:110::2/128',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _wgReservedCtrl,
                              decoration: InputDecoration(
                                labelText: tr('Reserved'),
                                hintText: '12,34,56',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: _wgMtuCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'MTU',
                                hintText: '1280',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ]),
                  ] else ...[
                    const SizedBox(height: 16),
                    _formCard(context, tr('Authentication'), [
                    if (_protocol == ProxyProtocol.vless ||
                        _protocol == ProxyProtocol.vmess ||
                        _protocol == ProxyProtocol.tuic) ...[
                      TextFormField(
                        controller: _uuidCtrl,
                        decoration: const InputDecoration(labelText: 'UUID'),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_protocol == ProxyProtocol.trojan ||
                        _protocol == ProxyProtocol.shadowsocks ||
                        _protocol == ProxyProtocol.hysteria2 ||
                        _protocol == ProxyProtocol.tuic ||
                        _protocol == ProxyProtocol.anytls ||
                        _protocol == ProxyProtocol.tsubasa ||
                        _protocol == ProxyProtocol.socks ||
                        _protocol == ProxyProtocol.http) ...[
                      TextFormField(
                        controller: _passwordCtrl,
                        decoration: InputDecoration(labelText: tr('Password')),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_protocol == ProxyProtocol.socks ||
                        _protocol == ProxyProtocol.http) ...[
                      TextFormField(
                        controller: _usernameCtrl,
                        decoration: InputDecoration(labelText: tr('Username')),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_protocol == ProxyProtocol.shadowsocks ||
                        _protocol == ProxyProtocol.vmess) ...[
                      TextFormField(
                        controller: _methodCtrl,
                        decoration: InputDecoration(
                          labelText: tr('Cipher'),
                          hintText: _protocol == ProxyProtocol.shadowsocks
                              ? 'aes-256-gcm'
                              : 'auto',
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_protocol == ProxyProtocol.vless)
                      TextFormField(
                        controller: _flowCtrl,
                        decoration: InputDecoration(
                          labelText: tr('Flow'),
                          hintText: 'xtls-rprx-vision',
                        ),
                      ),
                  ]),
                  ],
                  if (_protocol == ProxyProtocol.vless ||
                      _protocol == ProxyProtocol.vmess ||
                      _protocol == ProxyProtocol.trojan) ...[
                    const SizedBox(height: 16),
                    _formCard(context, tr('Transport'), [
                      DropdownButtonFormField<TransportType>(
                        initialValue: _transport,
                        decoration: InputDecoration(
                          labelText: tr('Transport Protocol'),
                        ),
                        items: [
                          for (final t in TransportType.values)
                            DropdownMenuItem(
                              value: t,
                              child: Text(t.displayName),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _transport = v);
                        },
                      ),
                      if (_transport == TransportType.ws ||
                          _transport == TransportType.httpUpgrade ||
                          _transport == TransportType.http) ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _pathCtrl,
                          decoration: InputDecoration(
                            labelText: tr('Path'),
                            hintText: '/ws',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _hostCtrl,
                          decoration: InputDecoration(
                            labelText: tr('Host Header'),
                          ),
                        ),
                      ],
                      if (_transport == TransportType.grpc) ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _serviceNameCtrl,
                          decoration: InputDecoration(
                            labelText: tr('gRPC Service Name'),
                          ),
                        ),
                      ],
                    ]),
                  ],
                  if (_protocol != ProxyProtocol.wireguard &&
                      _protocol != ProxyProtocol.tsubasa &&
                      _protocol != ProxyProtocol.shadowsocks &&
                      _protocol != ProxyProtocol.socks) ...[
                  const SizedBox(height: 16),
                  _formCard(context, tr('TLS & Security'), [
                    DropdownButtonFormField<TlsSecurityType>(
                      initialValue: _tls,
                      decoration: InputDecoration(labelText: tr('Security')),
                      items: [
                        for (final s in TlsSecurityType.values)
                          DropdownMenuItem(
                            value: s,
                            child: Text(s.displayName),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _tls = v);
                      },
                    ),
                    if (_tls != TlsSecurityType.none) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _sniCtrl,
                        decoration: const InputDecoration(labelText: 'SNI'),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _fpCtrl,
                              decoration: InputDecoration(
                                labelText: tr('Fingerprint'),
                                hintText: 'chrome',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: _alpnCtrl,
                              decoration: const InputDecoration(
                                labelText: 'ALPN',
                                hintText: 'h2,http/1.1',
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_tls == TlsSecurityType.reality) ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _pbkCtrl,
                          decoration: InputDecoration(
                            labelText: tr('Public Key'),
                          ),
                        ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _sidCtrl,
                            decoration: InputDecoration(
                              labelText: tr('Short ID'),
                            ),
                          ),
                        ],
                      ],
                      if (_echEnabled) ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _echConfigCtrl,
                          decoration: InputDecoration(
                            labelText: tr('ECH Domain / Config'),
                            hintText: 'cloudflare-ech.com',
                          ),
                        ),
                      ],
                    ]),
                  if (_tls != TlsSecurityType.none) ...[
                    const SizedBox(height: 10),
                    SettingsSection(
                      children: [
                        SettingsSwitchRow(
                          icon: Icons.gpp_maybe_outlined,
                          title: tr('Skip Cert Verify'),
                          value: _allowInsecure,
                          onChanged: (v) => setState(() => _allowInsecure = v),
                        ),
                        if (_protocol != ProxyProtocol.hysteria2 &&
                            _protocol != ProxyProtocol.tuic) ...[
                          SettingsSwitchRow(
                            icon: Icons.segment_rounded,
                            title: tr('TLS Fragment'),
                            value: _tlsFragment,
                            onChanged: (v) => setState(() => _tlsFragment = v),
                          ),
                          SettingsSwitchRow(
                            icon: Icons.view_stream_outlined,
                            title: tr('Record Fragment'),
                            value: _tlsRecordFragment,
                            onChanged: (v) =>
                                setState(() => _tlsRecordFragment = v),
                          ),
                        ],
                        SettingsSwitchRow(
                          icon: Icons.enhanced_encryption_outlined,
                          title: 'ECH',
                          value: _echEnabled,
                          onChanged: (v) => setState(() => _echEnabled = v),
                        ),
                      ],
                    ),
                  ],
                  ],
                  if (_protocol == ProxyProtocol.hysteria2) ...[
                    const SizedBox(height: 16),
                    _formCard(context, 'Hysteria2', [
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _upMbpsCtrl,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: tr('Upload Mbps'),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: _downMbpsCtrl,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: tr('Download Mbps'),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _obfsTypeCtrl,
                        decoration: InputDecoration(
                          labelText: tr('Obfs Type'),
                          hintText: 'salamander',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _obfsPassCtrl,
                        decoration: InputDecoration(
                          labelText: tr('Obfs Password'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: TextFormField(
                              controller: _mportCtrl,
                              decoration: InputDecoration(
                                labelText: tr('Port Hopping'),
                                hintText: '20000-50000',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: _hopIntervalCtrl,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: tr('Hop Interval'),
                                hintText: '30',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ]),
                  ],
                  if (_protocol == ProxyProtocol.tsubasa) ...[
                    const SizedBox(height: 16),
                    _formCard(context, 'Tsubasa', [
                      DropdownButtonFormField<String>(
                        initialValue: _tsubasaCamouflage,
                        decoration: InputDecoration(
                          labelText: tr('Camouflage'),
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: 'quic',
                            child: Text('QUIC'),
                          ),
                          DropdownMenuItem(
                            value: 'obfs',
                            child: Text(tr('Obfs')),
                          ),
                          DropdownMenuItem(
                            value: 'none',
                            child: Text(tr('None')),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setState(() => _tsubasaCamouflage = v);
                          }
                        },
                      ),
                      if (_tsubasaCamouflage == 'quic') ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _tsubasaLookNameCtrl,
                          decoration: InputDecoration(
                            labelText: tr('Camouflage Domain'),
                            hintText: 'www.cloudflare.com',
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _tsubasaPathsCtrl,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: tr('Multi-Path'),
                                hintText: '4',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: _hopIntervalCtrl,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: tr('Hop Interval'),
                                hintText: '600',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ]),
                    const SizedBox(height: 10),
                    SettingsSection(
                      children: [
                        SettingsSwitchRow(
                          icon: Icons.healing_outlined,
                          title: tr('FEC Repair'),
                          value: _tsubasaFec,
                          onChanged: (v) => setState(() => _tsubasaFec = v),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                  _formCard(context, tr('Chain Proxy'), [
                    DropdownButtonFormField<String>(
                      initialValue:
                          candidateRelays.any((n) => n.id == _detourNodeId)
                              ? _detourNodeId
                              : '',
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tr('Front Proxy')),
                      items: [
                        DropdownMenuItem(value: '', child: Text(tr('None'))),
                        for (final relay in candidateRelays)
                          DropdownMenuItem(
                            value: relay.id,
                            child: Text(
                              '[${relay.protocol.displayName}] ${relay.name}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(
                        () =>
                            _detourNodeId = (v == null || v.isEmpty) ? null : v,
                      ),
                    ),
                  ]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final ui = ref.read(appStateProvider);
    final nodeId = widget.initialNode?.id ?? generateId('n');

    final detourErr = ChainProxyValidator.validateDetour(
      nodeId: nodeId,
      newDetourId: _detourNodeId,
      allNodes: ui.data.nodes,
    );
    if (detourErr != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(detourErr)));
      return;
    }

    final server = _serverCtrl.text.trim();
    final port = int.parse(_portCtrl.text.trim());
    final name = _nameCtrl.text.trim().isEmpty
        ? '$server:$port'
        : _nameCtrl.text.trim();

    final node = (widget.initialNode ??
            ProxyNode(
              id: nodeId,
              groupId: _groupId,
              name: name,
              protocol: _protocol,
              server: server,
              port: port,
            ))
        .copyWith(
      groupId: _groupId,
      name: name,
      protocol: _protocol,
      server: server,
      port: port,
      uuid: _uuidCtrl.text.trim(),
      password: _passwordCtrl.text.trim(),
      username: _usernameCtrl.text.trim(),
      method: _methodCtrl.text.trim(),
      flow: _flowCtrl.text.trim(),
      transport: _transport,
      path: _pathCtrl.text.trim(),
      host: _hostCtrl.text.trim(),
      serviceName: _serviceNameCtrl.text.trim(),
      tls: _tls,
      sni: _sniCtrl.text.trim(),
      alpn: _alpnCtrl.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      fingerprint: _fpCtrl.text.trim(),
      allowInsecure: _allowInsecure,
      realityPublicKey: _pbkCtrl.text.trim(),
      realityShortId: _sidCtrl.text.trim(),
      obfsType: _obfsTypeCtrl.text.trim(),
      obfsPassword: _obfsPassCtrl.text.trim(),
      serverPorts: _mportCtrl.text.trim(),
      hopIntervalSec: int.tryParse(_hopIntervalCtrl.text.trim()),
      clearHopInterval: _hopIntervalCtrl.text.trim().isEmpty,
      upMbps: int.tryParse(_upMbpsCtrl.text.trim()),
      clearUpMbps: _upMbpsCtrl.text.trim().isEmpty,
      downMbps: int.tryParse(_downMbpsCtrl.text.trim()),
      clearDownMbps: _downMbpsCtrl.text.trim().isEmpty,
      wgPrivateKey: _wgPrivKeyCtrl.text.trim(),
      wgPublicKey: _wgPubKeyCtrl.text.trim(),
      wgPreSharedKey: _wgPskCtrl.text.trim(),
      wgLocalAddresses: _wgAddrCtrl.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      wgReserved: ProxyNode.parseWireGuardReserved(_wgReservedCtrl.text),
      wgMtu: int.tryParse(_wgMtuCtrl.text.trim()),
      clearWgMtu: _wgMtuCtrl.text.trim().isEmpty,
      tsubasaFec: _tsubasaFec,
      tsubasaObfs: _tsubasaCamouflage == 'obfs',
      tsubasaLook: _tsubasaCamouflage == 'quic' ? 'quic' : '',
      tsubasaLookName: _tsubasaLookNameCtrl.text.trim(),
      tsubasaPaths:
          (int.tryParse(_tsubasaPathsCtrl.text.trim()) ?? 4).clamp(1, 16),
      tlsFragment: _tlsFragment,
      tlsRecordFragment: _tlsRecordFragment,
      echEnabled: _echEnabled,
      echConfig: _echConfigCtrl.text.trim(),
      detourNodeId: _detourNodeId,
      clearDetour: _detourNodeId == null,
    );

    await ref.read(appStateProvider.notifier).saveNode(node);
    if (mounted) Navigator.of(context).pop();
  }
}
