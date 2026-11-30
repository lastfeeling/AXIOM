import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/compiler/singbox_config_compiler.dart';
import '../../core/utils/formatters.dart';
import '../../models/proxy_node.dart';
import '../../models/proxy_protocol.dart';
import '../../ui/liquid_glass/liquid_glass_widgets.dart';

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

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(uiCoreStateProvider);
    final candidateRelays = ui.data.nodes
        .where((n) => n.id != widget.initialNode?.id)
        .toList();

    final liquidGlass = ui.data.settings.liquidGlassEnabled;

    return LiquidGlassBackdrop(
      enabled: liquidGlass,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
        title: Text(widget.initialNode == null ? '新建代理节点' : '编辑代理节点'),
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
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _sectionTitle('基础信息'),
                DropdownButtonFormField<ProxyProtocol>(
                  initialValue: _protocol,
                  decoration: const InputDecoration(labelText: '协议类型'),
                  items: [
                    for (final p in ProxyProtocol.values)
                      DropdownMenuItem(value: p, child: Text(p.displayName)),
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
                    labelText: '节点备注名',
                    hintText: '如: 日本东京-01 / 住宅落地',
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
                          labelText: '服务器地址 *',
                          hintText: '域名或 IP',
                        ),
                        validator: (v) =>
                            (v == null || v.trim().isEmpty) ? '请填写服务器地址' : null,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        controller: _portCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: '端口 *'),
                        validator: (v) {
                          final p = int.tryParse(v ?? '');
                          if (p == null || p < 1 || p > 65535) {
                            return '无效端口';
                          }
                          return null;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _sectionTitle('认证参数'),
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
                    decoration: const InputDecoration(labelText: '密码 / Password'),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_protocol == ProxyProtocol.socks ||
                    _protocol == ProxyProtocol.http) ...[
                  TextFormField(
                    controller: _usernameCtrl,
                    decoration:
                        const InputDecoration(labelText: '用户名（可选）'),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_protocol == ProxyProtocol.shadowsocks ||
                    _protocol == ProxyProtocol.vmess) ...[
                  TextFormField(
                    controller: _methodCtrl,
                    decoration: InputDecoration(
                      labelText: _protocol == ProxyProtocol.shadowsocks
                          ? '加密方式（如 aes-256-gcm / 2022-blake3-aes-128-gcm）'
                          : '加密方式（默认 auto）',
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_protocol == ProxyProtocol.vless) ...[
                  TextFormField(
                    controller: _flowCtrl,
                    decoration: const InputDecoration(
                      labelText: '流控 Flow（如 xtls-rprx-vision）',
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_protocol == ProxyProtocol.vless ||
                    _protocol == ProxyProtocol.vmess ||
                    _protocol == ProxyProtocol.trojan) ...[
                  _sectionTitle('传输层 Transport'),
                  DropdownButtonFormField<TransportType>(
                    initialValue: _transport,
                    decoration: const InputDecoration(labelText: '传输协议'),
                    items: [
                      for (final t in TransportType.values)
                        DropdownMenuItem(value: t, child: Text(t.displayName)),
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
                        labelText: 'Path 路径（如 /ws）',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _hostCtrl,
                      decoration: const InputDecoration(
                        labelText: '伪装域名 Host',
                      ),
                    ),
                  ],
                  if (_transport == TransportType.grpc) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _serviceNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'gRPC Service Name',
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                ],
                _sectionTitle('TLS / REALITY 安全配置'),
                DropdownButtonFormField<TlsSecurityType>(
                  initialValue: _tls,
                  decoration: const InputDecoration(labelText: '安全传输'),
                  items: [
                    for (final s in TlsSecurityType.values)
                      DropdownMenuItem(value: s, child: Text(s.displayName)),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _tls = v);
                  },
                ),
                if (_tls != TlsSecurityType.none) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _sniCtrl,
                    decoration: const InputDecoration(labelText: 'SNI / ServerName'),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _fpCtrl,
                          decoration: const InputDecoration(
                            labelText: 'uTLS 指纹 (chrome/safari)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          controller: _alpnCtrl,
                          decoration: const InputDecoration(
                            labelText: 'ALPN (逗号分隔)',
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_tls == TlsSecurityType.reality) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _pbkCtrl,
                      decoration: const InputDecoration(
                        labelText: 'REALITY Public Key (pbk)',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _sidCtrl,
                      decoration: const InputDecoration(
                        labelText: 'REALITY Short ID (sid)',
                      ),
                    ),
                  ],
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('跳过证书验证 (allowInsecure)'),
                    value: _allowInsecure,
                    onChanged: (v) => setState(() => _allowInsecure = v),
                  ),
                ],
                if (_protocol == ProxyProtocol.hysteria2) ...[
                  const SizedBox(height: 12),
                  _sectionTitle('Hysteria2 专属参数'),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _upMbpsCtrl,
                          keyboardType: TextInputType.number,
                          decoration:
                              const InputDecoration(labelText: '上行 Mbps'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          controller: _downMbpsCtrl,
                          keyboardType: TextInputType.number,
                          decoration:
                              const InputDecoration(labelText: '下行 Mbps'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _obfsTypeCtrl,
                    decoration: const InputDecoration(
                      labelText: '混淆类型（如 salamander）',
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
                      labelText: '端口跳跃范围（如 20000-50000）',
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                _sectionTitle('链式代理（前置中转节点）'),
                DropdownButtonFormField<String>(
                  initialValue: candidateRelays.any((n) => n.id == _detourNodeId)
                      ? _detourNodeId
                      : '',
                  decoration: const InputDecoration(
                    labelText: '前置代理 Detour（留空则直连该节点）',
                    helperText: '设置后流量将先经过前置中转节点，再到达当前落地节点',
                  ),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('无（直接连接）')),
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
                    () => _detourNodeId = (v == null || v.isEmpty) ? null : v,
                  ),
                ),
                const SizedBox(height: 28),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }

  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w700,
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
