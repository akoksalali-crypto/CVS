import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/camera_channel.dart';
import '../models/device.dart';
import '../providers/cms_providers.dart';

/// Modal dialog for automatic LAN/Tailscale discovery and bulk NVR/Camera addition.
class DiscoveryDialog extends ConsumerStatefulWidget {
  final int initialTab;

  const DiscoveryDialog({super.key, this.initialTab = 0});

  @override
  ConsumerState<DiscoveryDialog> createState() => _DiscoveryDialogState();
}

class _DiscoveryDialogState extends ConsumerState<DiscoveryDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  // Discovery tab state
  List<NetworkInterfaceInfo> _interfaces = const [];
  final TextEditingController _subnetCtrl = TextEditingController();
  bool _enableOnvif = true;
  bool _enablePortScan = true;
  bool _scanning = false;
  String? _scanError;
  List<DiscoveredDevice> _discovered = const [];
  DiscoveredDevice? _selectedDiscovered;

  // Probe & credentials state (shared for selected discovered or manual IP)
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _ipCtrl = TextEditingController();
  final TextEditingController _portCtrl = TextEditingController(text: '80');
  final TextEditingController _rtspPortCtrl =
      TextEditingController(text: '554');
  final TextEditingController _onvifUrlCtrl = TextEditingController();
  final TextEditingController _userCtrl = TextEditingController(text: 'admin');
  final TextEditingController _passCtrl = TextEditingController();
  bool _probing = false;
  String? _probeError;
  ProbeChannelsResult? _probeResult;
  bool _saving = false;

  // Direct RTSP manual controllers
  bool _manualDirectRtsp = false;
  String _manualDeviceType = 'camera';
  final TextEditingController _manualMainRtspCtrl = TextEditingController();
  final TextEditingController _manualSubRtspCtrl = TextEditingController();
  bool _manualPtz = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab,
    );
    _loadInterfaces();
  }

  Future<void> _loadInterfaces() async {
    try {
      final list = await ref.read(apiClientProvider).getNetworkInterfaces();
      if (!mounted) return;
      setState(() {
        _interfaces = list;
        if (_subnetCtrl.text.isEmpty && list.isNotEmpty) {
          final lan = list.firstWhere(
            (i) => !i.isTailscale,
            orElse: () => list.first,
          );
          _subnetCtrl.text = lan.subnet;
        }
      });
    } catch (_) {}
  }

  Future<void> _runScan() async {
    setState(() {
      _scanning = true;
      _scanError = null;
      _discovered = const [];
      _selectedDiscovered = null;
      _probeResult = null;
      _probeError = null;
    });
    try {
      final results = await ref.read(apiClientProvider).discoverDevices(
            subnet: _subnetCtrl.text.trim(),
            enableOnvif: _enableOnvif,
            enablePortScan: _enablePortScan,
          );
      if (!mounted) return;
      setState(() {
        _discovered = results;
        _scanning = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _scanning = false;
        _scanError = e.toString();
      });
    }
  }

  void _selectDiscoveredDevice(DiscoveredDevice dev) {
    setState(() {
      _selectedDiscovered = dev;
      _nameCtrl.text = dev.name;
      _ipCtrl.text = dev.ip;
      _portCtrl.text = '${dev.port}';
      _rtspPortCtrl.text = '554';
      _onvifUrlCtrl.text = dev.onvifUrl;
      _probeResult = null;
      _probeError = null;
    });
  }

  Future<void> _probeChannels() async {
    final ip = _ipCtrl.text.trim();
    if (ip.isEmpty) {
      setState(() => _probeError = 'Lütfen geçerli bir IP adresi girin.');
      return;
    }
    setState(() {
      _probing = true;
      _probeError = null;
      _probeResult = null;
    });
    try {
      final res = await ref.read(apiClientProvider).probeChannels(
            ip: ip,
            port: int.tryParse(_portCtrl.text.trim()) ?? 80,
            onvifUrl: _onvifUrlCtrl.text.trim(),
            username: _userCtrl.text.trim(),
            password: _passCtrl.text,
            rtspPort: int.tryParse(_rtspPortCtrl.text.trim()) ?? 554,
          );
      if (!mounted) return;
      setState(() {
        _probing = false;
        _probeResult = res;
        if (_nameCtrl.text.trim().isEmpty ||
            _nameCtrl.text.startsWith('RTSP / Genel') ||
            _nameCtrl.text.startsWith('ONVIF Cihaz')) {
          final prefix = res.manufacturer.isNotEmpty
              ? '${res.manufacturer} ${res.model}'.trim()
              : (res.deviceType == 'nvr' ? 'NVR' : 'IP Kamera');
          _nameCtrl.text = '$prefix ($ip)';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _probing = false;
        _probeError = e.toString();
      });
    }
  }

  Future<void> _saveProbedDevice() async {
    final probe = _probeResult;
    if (probe == null || probe.channels.isEmpty) return;

    setState(() => _saving = true);
    try {
      final ip = _ipCtrl.text.trim();
      final name =
          _nameCtrl.text.trim().isEmpty ? 'Cihaz ($ip)' : _nameCtrl.text.trim();
      await ref.read(devicesProvider.notifier).addDevice(
            name: name,
            ip: ip,
            port: int.tryParse(_portCtrl.text.trim()) ?? 80,
            onvifUrl: _onvifUrlCtrl.text.trim(),
            username: _userCtrl.text.trim(),
            password: _passCtrl.text,
            deviceType: probe.deviceType,
            manufacturer: probe.manufacturer.isNotEmpty
                ? probe.manufacturer
                : (_selectedDiscovered?.manufacturer ?? ''),
            model: probe.model.isNotEmpty
                ? probe.model
                : (_selectedDiscovered?.model ?? ''),
            channels: probe.channels,
          );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _probeError = 'Kaydetme hatası: $e';
      });
    }
  }

  Future<void> _saveDirectRtspDevice() async {
    final mainUrl = _manualMainRtspCtrl.text.trim();
    if (mainUrl.isEmpty) {
      setState(() => _probeError = 'Main Stream RTSP URL zorunludur.');
      return;
    }
    final subUrl = _manualSubRtspCtrl.text.trim().isNotEmpty
        ? _manualSubRtspCtrl.text.trim()
        : mainUrl;
    final parsedUri = Uri.tryParse(mainUrl);
    final ip = _ipCtrl.text.trim().isNotEmpty
        ? _ipCtrl.text.trim()
        : (parsedUri?.host ?? '0.0.0.0');
    final name = _nameCtrl.text.trim().isNotEmpty
        ? _nameCtrl.text.trim()
        : 'RTSP Kamera ($ip)';

    setState(() => _saving = true);
    try {
      await ref.read(devicesProvider.notifier).addDevice(
        name: name,
        ip: ip,
        port: int.tryParse(_portCtrl.text.trim()) ?? 80,
        username: _userCtrl.text.trim(),
        password: _passCtrl.text,
        deviceType: _manualDeviceType,
        channels: [
          CameraChannel(
            id: 0,
            deviceId: 0,
            channelIndex: 1,
            name: name,
            mainStreamUrl: mainUrl,
            subStreamUrl: subUrl,
            ptzSupported: _manualPtz,
            enabled: true,
          ),
        ],
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _probeError = 'Kaydetme hatası: $e';
      });
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _subnetCtrl.dispose();
    _nameCtrl.dispose();
    _ipCtrl.dispose();
    _portCtrl.dispose();
    _rtspPortCtrl.dispose();
    _onvifUrlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _manualMainRtspCtrl.dispose();
    _manualSubRtspCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF161920),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xFF2B3140)),
      ),
      child: SizedBox(
        width: 960,
        height: 640,
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(18, 14, 12, 0),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Color(0xFF262B36))),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.radar, color: Color(0xFF3B82F6), size: 20),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Cihaz Keşfi & NVR / IP Kamera Ekleme',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close, color: Colors.white70),
                      ),
                    ],
                  ),
                  TabBar(
                    controller: _tabController,
                    indicatorColor: const Color(0xFF3B82F6),
                    labelColor: Colors.white,
                    unselectedLabelColor: const Color(0xFF9CA3AF),
                    tabs: const [
                      Tab(text: 'Otomatik Ağ Keşfi (ONVIF + Port/RTSP)'),
                      Tab(text: 'Manuel Cihaz / Tailscale / RTSP Ekle'),
                    ],
                  ),
                ],
              ),
            ),

            // Body
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildAutoDiscoveryTab(),
                  _buildManualAddTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAutoDiscoveryTab() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          // Scan controls bar
          Row(
            children: [
              if (_interfaces.isNotEmpty) ...[
                SizedBox(
                  width: 240,
                  child: DropdownButtonFormField<String>(
                    initialValue: _interfaces
                            .any((i) => i.subnet == _subnetCtrl.text.trim())
                        ? _subnetCtrl.text.trim()
                        : null,
                    dropdownColor: const Color(0xFF1F2430),
                    decoration: _inputDeco('Ağ Arayüzü (LAN / Tailscale)'),
                    items: _interfaces
                        .map(
                          (iface) => DropdownMenuItem(
                            value: iface.subnet,
                            child: Text(
                              '${iface.isTailscale ? "[Tailscale] " : ""}${iface.subnet}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _subnetCtrl.text = val);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: TextField(
                  controller: _subnetCtrl,
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                  decoration: _inputDeco(
                    'Alt Ağ / IP Aralığı (örn. 192.168.1.1-254 veya 100.x.y.z)',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilterChip(
                label: const Text('ONVIF', style: TextStyle(fontSize: 11)),
                selected: _enableOnvif,
                onSelected: (v) => setState(() => _enableOnvif = v),
              ),
              const SizedBox(width: 6),
              FilterChip(
                label: const Text('Port/RTSP', style: TextStyle(fontSize: 11)),
                selected: _enablePortScan,
                onSelected: (v) => setState(() => _enablePortScan = v),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: _scanning ? null : _runScan,
                icon: _scanning
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.search, size: 17),
                label: Text(_scanning ? 'Taranıyor...' : 'Ağı Tara'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                ),
              ),
            ],
          ),

          if (_scanError != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _scanError!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
            ),

          const SizedBox(height: 12),

          // Split view: Discovered devices (left) + Credential & channel probe (right)
          Expanded(
            child: Row(
              children: [
                // Discovered devices list
                Expanded(
                  flex: 5,
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F1115),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFF262B36)),
                    ),
                    child: _discovered.isEmpty
                        ? Center(
                            child: Text(
                              _scanning
                                  ? 'ONVIF WS-Discovery ve port taraması yapılıyor...'
                                  : 'Cihazları bulmak için "Ağı Tara" butonuna basın.',
                              style: const TextStyle(
                                color: Color(0xFF9CA3AF),
                                fontSize: 12,
                              ),
                            ),
                          )
                        : ListView.separated(
                            itemCount: _discovered.length,
                            separatorBuilder: (_, _) => const Divider(
                              height: 1,
                              color: Color(0xFF1F2430),
                            ),
                            itemBuilder: (ctx, idx) {
                              final dev = _discovered[idx];
                              final selected =
                                  _selectedDiscovered?.ip == dev.ip;
                              return ListTile(
                                selected: selected,
                                selectedTileColor: const Color(0xFF1E3A8A)
                                    .withValues(alpha: 0.35),
                                onTap: () => _selectDiscoveredDevice(dev),
                                leading: Icon(
                                  dev.deviceType == 'nvr'
                                      ? Icons.dns
                                      : Icons.videocam,
                                  color: dev.discoveryMethod == 'onvif'
                                      ? const Color(0xFF22C55E)
                                      : const Color(0xFFF59E0B),
                                ),
                                title: Text(
                                  dev.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  '${dev.ip}:${dev.port} • ${dev.manufacturer.isNotEmpty ? dev.manufacturer : dev.discoveryMethod.toUpperCase()} • Portlar: ${dev.openPorts.join(", ")}',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFF9CA3AF),
                                    fontSize: 11,
                                  ),
                                ),
                                trailing: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: dev.discoveryMethod == 'onvif'
                                        ? const Color(0xFF14532D)
                                        : const Color(0xFF78350F),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    dev.discoveryMethod == 'onvif'
                                        ? 'ONVIF'
                                        : 'RTSP/PORT',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ),
                const SizedBox(width: 12),

                // Right panel: Probe & channel list
                Expanded(
                  flex: 6,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F1115),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFF262B36)),
                    ),
                    child: _selectedDiscovered == null
                        ? const Center(
                            child: Text(
                              'Kimlik bilgilerini girmek ve NVR/Kamera kanallarını çekmek için soldan bir cihaz seçin.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Color(0xFF9CA3AF),
                                fontSize: 12,
                              ),
                            ),
                          )
                        : _buildProbeAndPreviewSection(),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildManualAddTab() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ChoiceChip(
                label: const Text('IP + Şifre ile Otomatik Kanal Çek (ONVIF/NVR)'),
                selected: !_manualDirectRtsp,
                onSelected: (_) => setState(() {
                  _manualDirectRtsp = false;
                  _probeError = null;
                }),
              ),
              const SizedBox(width: 10),
              ChoiceChip(
                label: const Text('Doğrudan RTSP URL Ekle'),
                selected: _manualDirectRtsp,
                onSelected: (_) => setState(() {
                  _manualDirectRtsp = true;
                  _probeError = null;
                }),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: _manualDirectRtsp
                ? _buildDirectRtspForm()
                : Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F1115),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFF262B36)),
                    ),
                    child: _buildProbeAndPreviewSection(),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildProbeAndPreviewSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                controller: _nameCtrl,
                style: const TextStyle(fontSize: 12, color: Colors.white),
                decoration: _inputDeco('Cihaz Adı'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 3,
              child: TextField(
                controller: _ipCtrl,
                style: const TextStyle(fontSize: 12, color: Colors.white),
                decoration: _inputDeco('IP Adresi (LAN / Tailscale)'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 1,
              child: TextField(
                controller: _portCtrl,
                style: const TextStyle(fontSize: 12, color: Colors.white),
                decoration: _inputDeco('ONVIF Port'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 1,
              child: TextField(
                controller: _rtspPortCtrl,
                style: const TextStyle(fontSize: 12, color: Colors.white),
                decoration: _inputDeco('RTSP Port'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _userCtrl,
                style: const TextStyle(fontSize: 12, color: Colors.white),
                decoration: _inputDeco('Kullanıcı Adı'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _passCtrl,
                obscureText: true,
                style: const TextStyle(fontSize: 12, color: Colors.white),
                decoration: _inputDeco('Şifre'),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: _probing ? null : _probeChannels,
              icon: _probing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.playlist_add_check, size: 18),
              label: Text(
                _probing ? 'Bağlanıyor...' : 'Kanalları Çek & Doğrula',
              ),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              ),
            ),
          ],
        ),
        if (_probeError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _probeError!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          ),
        if (_probeResult != null && _probeResult!.warning.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _probeResult!.warning,
              style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 11),
            ),
          ),
        const SizedBox(height: 10),
        Expanded(
          child: _probeResult == null
              ? const Center(
                  child: Text(
                    'Kullanıcı adı ve şifreyi girip "Kanalları Çek & Doğrula" butonuna basın.',
                    style: TextStyle(color: Color(0xFF6B7280), fontSize: 12),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Bulunan Kanallar (${_probeResult!.channels.length}) • Tür: ${_probeResult!.deviceType.toUpperCase()} • Yöntem: ${_probeResult!.method}',
                          style: const TextStyle(
                            color: Color(0xFF93C5FD),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: ListView.separated(
                        itemCount: _probeResult!.channels.length,
                        separatorBuilder: (_, _) => const Divider(
                          height: 1,
                          color: Color(0xFF1F2430),
                        ),
                        itemBuilder: (ctx, i) {
                          final ch = _probeResult!.channels[i];
                          return ListTile(
                            dense: true,
                            leading: CircleAvatar(
                              radius: 12,
                              backgroundColor: const Color(0xFF1F2430),
                              child: Text(
                                '${ch.channelIndex}',
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            title: Text(
                              '${ch.name} ${ch.ptzSupported ? "[PTZ]" : ""}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                            ),
                            subtitle: Text(
                              'Main: ${ch.resolutionMain.isNotEmpty ? ch.resolutionMain : "RTSP"} | Sub: ${ch.resolutionSub.isNotEmpty ? ch.resolutionSub : "RTSP"}',
                              style: const TextStyle(
                                color: Color(0xFF9CA3AF),
                                fontSize: 10,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.icon(
                        onPressed: _saving ? null : _saveProbedDevice,
                        icon: const Icon(Icons.save, size: 17),
                        label: Text(
                          _saving
                              ? 'Kaydediliyor...'
                              : 'Cihazı ve ${_probeResult!.channels.length} Kanalı Kaydet',
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF16A34A),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildDirectRtspForm() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0F1115),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF262B36)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _nameCtrl,
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                  decoration: _inputDeco('Kamera Adı'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _ipCtrl,
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                  decoration: _inputDeco('IP Adresi (Opsiyonel)'),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 140,
                child: DropdownButtonFormField<String>(
                  initialValue: _manualDeviceType,
                  dropdownColor: const Color(0xFF1F2430),
                  decoration: _inputDeco('Tür'),
                  items: const [
                    DropdownMenuItem(value: 'camera', child: Text('IP Kamera')),
                    DropdownMenuItem(value: 'nvr', child: Text('NVR')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _manualDeviceType = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _manualMainRtspCtrl,
            style: const TextStyle(fontSize: 12, color: Colors.white),
            decoration: _inputDeco(
              'Main Stream RTSP URL (örn. rtsp://admin:pass@192.168.1.50:554/Streaming/Channels/101)',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _manualSubRtspCtrl,
            style: const TextStyle(fontSize: 12, color: Colors.white),
            decoration: _inputDeco(
              'Sub Stream RTSP URL (Boş bırakılırsa Main kullanılır)',
            ),
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            value: _manualPtz,
            onChanged: (v) => setState(() => _manualPtz = v ?? false),
            title: const Text(
              'ONVIF PTZ Desteği Etkin',
              style: TextStyle(color: Colors.white, fontSize: 12),
            ),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
          ),
          if (_probeError != null)
            Text(
              _probeError!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          const Spacer(),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _saving ? null : _saveDirectRtspDevice,
              icon: const Icon(Icons.save, size: 17),
              label: Text(_saving ? 'Kaydediliyor...' : 'RTSP Cihazını Kaydet'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF16A34A),
              ),
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _inputDeco(String label) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(fontSize: 11, color: Color(0xFF9CA3AF)),
      isDense: true,
      filled: true,
      fillColor: const Color(0xFF161920),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: const BorderSide(color: Color(0xFF2B3140)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: const BorderSide(color: Color(0xFF2B3140)),
      ),
    );
  }
}
