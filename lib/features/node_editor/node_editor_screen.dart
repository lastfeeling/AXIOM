import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/compiler/singbox_config_compiler.dart';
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
  late final TextEditingController _obfsTypeCtrl;
  late final TextEditingController _obfsPassCtrl;
  late final TextEditingController _mportCtrl;
  late final TextEditingController _upMbpsCtrl;
  late final TextEditingController _downMbpsCtrl;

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
    _obfsTypeCtrl = TextEditingController(text: n?.obfsType ?? '');
    _obfsPassCtrl = TextEditingController(text: n?.obfsPassword ?? '');
    _mportCtrl = TextEditingController(text: n?.serverPorts ?? '');
    _upMbpsCtrl = TextEditingController(text: n?.upMbps?.toString() ?? '');
    _downMbpsCtrl = TextEditingController(text: n?.downMbps?.toString() ?? '');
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
      _obfsTypeCtrl,
      _obfsPassCtrl,
      _mportCtrl,
      _upMbpsCtrl,
      _downMbpsCtrl,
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
          title: Text(widget.initialNode == null ? '新建节点' : '编辑节点'),
          actions: [
            FilledButton(
              onPressed: _save,
              child: const Text('保存'),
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
                  _formCard(context, '基础信息', [
                    DropdownButtonFormField<ProxyProtocol>(
                      initialValue: _protocol,
                      decoration: const InputDecoration(labelText: '协议'),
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
                            _protocol = v;
                            if (_portCtrl.text.isEmpty) {
                              _portCtrl.text = v.defaultPort.toString();
                            }
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _nameCtrl,
                      decoration: const InputDecoration(
                        labelText: '节点名称',
                        hintText: '香港 01',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextFormField(
                            controller: _serverCtrl,
                            decoration: const InputDecoration(
                              labelText: '服务器',
                              hintText: '域名或 IP',
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? '请填写服务器'
                                : null,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextFormField(
                            controller: _portCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: '端口'),
                            validator: (v) {
                              final p = int.tryParse(v ?? '');
                              if (p == null || p < 1 || p > 65535) {
                                return '端口无效';
                              }
                              return null;
                            },
                          ),
                        ),
                      ],
                    ),
                  ]),
                  const SizedBox(height: 16),
                  _formCard(context, '认证参数', [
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
                        _protocol == ProxyProtocol.socks ||
                        _protocol == ProxyProtocol.http) ...[
                      TextFormField(
                        controller: _passwordCtrl,
                        decoration: const InputDecoration(labelText: '密码'),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_protocol == ProxyProtocol.socks ||
                        _protocol == ProxyProtocol.http) ...[
                      TextFormField(
                        controller: _usernameCtrl,
                        decoration: const InputDecoration(labelText: '用户名'),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_protocol == ProxyProtocol.shadowsocks ||
                        _protocol == ProxyProtocol.vmess) ...[
                      TextFormField(
                        controller: _methodCtrl,
                        decoration: InputDecoration(
                          labelText: '加密方式',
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
                        decoration: const InputDecoration(
                          labelText: '流控',
                          hintText: 'xtls-rprx-vision',
                        ),
                      ),
                  ]),
                  if (_protocol == ProxyProtocol.vless ||
                      _protocol == ProxyProtocol.vmess ||
                      _protocol == ProxyProtocol.trojan) ...[
                    const SizedBox(height: 16),
                    _formCard(context, '传输层', [
                      DropdownButtonFormField<TransportType>(
                        initialValue: _transport,
                        decoration: const InputDecoration(labelText: '传输协议'),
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
                          decoration: const InputDecoration(
                            labelText: '路径',
                            hintText: '/ws',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _hostCtrl,
                          decoration: const InputDecoration(labelText: '伪装域名'),
                        ),
                      ],
                      if (_transport == TransportType.grpc) ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _serviceNameCtrl,
                          decoration: const InputDecoration(labelText: '服务名'),
                        ),
                      ],
                    ]),
                  ],
                  const SizedBox(height: 16),
                  _formCard(context, '安全传输', [
                    DropdownButtonFormField<TlsSecurityType>(
                      initialValue: _tls,
                      decoration: const InputDecoration(labelText: '安全类型'),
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
                              decoration: const InputDecoration(
                                labelText: '指纹',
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
                          decoration: const InputDecoration(labelText: '公钥'),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _sidCtrl,
                          decoration: const InputDecoration(labelText: '短 ID'),
                        ),
                      ],
                    ],
                  ]),
                  if (_tls != TlsSecurityType.none) ...[
                    const SizedBox(height: 10),
                    SettingsSection(
                      children: [
                        SettingsSwitchRow(
                          icon: Icons.gpp_maybe_outlined,
                          title: '跳过证书验证',
                          value: _allowInsecure,
                          onChanged: (v) => setState(() => _allowInsecure = v),
                        ),
                      ],
                    ),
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
                              decoration: const InputDecoration(
                                labelText: '上行 Mbps',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: _downMbpsCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: '下行 Mbps',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _obfsTypeCtrl,
                        decoration: const InputDecoration(
                          labelText: '混淆类型',
                          hintText: 'salamander',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _obfsPassCtrl,
                        decoration: const InputDecoration(labelText: '混淆密码'),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _mportCtrl,
                        decoration: const InputDecoration(
                          labelText: '端口跳跃',
                          hintText: '20000-50000',
                        ),
                      ),
                    ]),
                  ],
                  const SizedBox(height: 16),
                  _formCard(context, '链式代理', [
                    DropdownButtonFormField<String>(
                      initialValue:
                          candidateRelays.any((n) => n.id == _detourNodeId)
                              ? _detourNodeId
                              : '',
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: '前置节点'),
                      items: [
                        const DropdownMenuItem(value: '', child: Text('无')),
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
      upMbps: int.tryParse(_upMbpsCtrl.text.trim()),
      clearUpMbps: _upMbpsCtrl.text.trim().isEmpty,
      downMbps: int.tryParse(_downMbpsCtrl.text.trim()),
      clearDownMbps: _downMbpsCtrl.text.trim().isEmpty,
      detourNodeId: _detourNodeId,
      clearDetour: _detourNodeId == null,
    );

    await ref.read(appStateProvider.notifier).saveNode(node);
    if (mounted) Navigator.of(context).pop();
  }
}
