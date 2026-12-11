import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/camera_channel.dart';
import '../models/device.dart';
import '../models/grid_layout.dart';
import '../providers/cms_providers.dart';

/// Left-hand CMS sidebar: scan/add buttons, NVR/camera tree view, and layout presets.
class SidebarDeviceTree extends ConsumerStatefulWidget {
  final VoidCallback onOpenDiscovery;
  final VoidCallback onOpenManualAdd;
  final VoidCallback onSaveLayoutPressed;

  const SidebarDeviceTree({
    super.key,
    required this.onOpenDiscovery,
    required this.onOpenManualAdd,
    required this.onSaveLayoutPressed,
  });

  @override
  ConsumerState<SidebarDeviceTree> createState() => _SidebarDeviceTreeState();
}

class _SidebarDeviceTreeState extends ConsumerState<SidebarDeviceTree> {
  String _searchQuery = '';
  final Set<int> _collapsedDevices = {};

  Color _deviceStatusColor(String status) {
    switch (status) {
      case 'online':
        return const Color(0xFF22C55E);
      case 'offline':
        return const Color(0xFFEF4444);
      default:
        return const Color(0xFFF59E0B);
    }
  }

  Future<void> _confirmDeleteDevice(DeviceModel device) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161920),
        title: const Text('Cihazı Sil'),
        content: Text(
          '"${device.name}" (${device.ip}) cihazını ve tüm kanallarını kaldırmak istiyor musunuz?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('İptal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      ref.read(gridStateProvider.notifier).removeChannelsForDevice(device.id);
      await ref.read(devicesProvider.notifier).removeDevice(device.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final devicesAsync = ref.watch(devicesProvider);
    final layoutsAsync = ref.watch(layoutsProvider);
    final grid = ref.watch(gridStateProvider);
    final gridNotifier = ref.read(gridStateProvider.notifier);

    final activeChannelIds = grid.slots.values.map((c) => c.id).toSet();

    return Container(
      width: 292,
      decoration: const BoxDecoration(
        color: Color(0xFF161920),
        border: Border(
          right: BorderSide(color: Color(0xFF262B36)),
        ),
      ),
      child: Column(
        children: [
          // Top action buttons
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: widget.onOpenDiscovery,
                    icon: const Icon(Icons.radar, size: 17),
                    label: const Text(
                      'Ağda Cihaz Tara',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: 'Manuel IP / RTSP Cihaz Ekle',
                  child: IconButton(
                    onPressed: widget.onOpenManualAdd,
                    icon: const Icon(Icons.add_circle_outline, size: 20),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFF1F2430),
                      foregroundColor: Colors.white70,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                        side: const BorderSide(color: Color(0xFF2E3442)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Search box
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: SizedBox(
              height: 34,
              child: TextField(
                onChanged: (val) =>
                    setState(() => _searchQuery = val.trim().toLowerCase()),
                style: const TextStyle(fontSize: 12, color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Cihaz veya kanal ara...',
                  hintStyle:
                      const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                  prefixIcon: const Icon(
                    Icons.search,
                    size: 16,
                    color: Color(0xFF6B7280),
                  ),
                  contentPadding: const EdgeInsets.symmetric(vertical: 0),
                  filled: true,
                  fillColor: const Color(0xFF0F1115),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(6),
                    borderSide: const BorderSide(color: Color(0xFF262B36)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(6),
                    borderSide: const BorderSide(color: Color(0xFF262B36)),
                  ),
                ),
              ),
            ),
          ),

          // Device & channel tree
          Expanded(
            child: devicesAsync.when(
              loading: () => const Center(
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              error: (err, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Cihaz listesi yüklenemedi:\n$err',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                  ),
                ),
              ),
              data: (devices) {
                final filtered = _filterDevices(devices, _searchQuery);
                if (filtered.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.router_outlined,
                            size: 36,
                            color: Color(0xFF4B5565),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            devices.isEmpty
                                ? 'Kayıtlı cihaz yok.\n"Ağda Cihaz Tara" ile NVR veya IP kamera ekleyin.'
                                : 'Aramayla eşleşen cihaz bulunamadı.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Color(0xFF9CA3AF),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final nvrs = filtered.where((d) => d.isNvr).toList();
                final cameras = filtered.where((d) => !d.isNvr).toList();

                return ListView(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  children: [
                    if (nvrs.isNotEmpty) ...[
                      const _SectionHeader(title: 'NVR CİHAZLARI'),
                      ...nvrs.map(
                        (nvr) => _buildNvrNode(
                          nvr,
                          activeChannelIds,
                          gridNotifier,
                        ),
                      ),
                    ],
                    if (cameras.isNotEmpty) ...[
                      const _SectionHeader(title: 'TEKİL IP KAMERALAR'),
                      ...cameras.map(
                        (cam) => _buildStandaloneCameraNode(
                          cam,
                          activeChannelIds,
                          gridNotifier,
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),

          // Saved Layouts section
          Container(
            decoration: const BoxDecoration(
              color: Color(0xFF12151B),
              border: Border(top: BorderSide(color: Color(0xFF262B36))),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.grid_view_rounded,
                        size: 15,
                        color: Color(0xFF9CA3AF),
                      ),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Text(
                          'KAYITLI GÖRÜNÜMLER',
                          style: TextStyle(
                            color: Color(0xFF9CA3AF),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: widget.onSaveLayoutPressed,
                        icon: const Icon(Icons.bookmark_add_outlined, size: 14),
                        label: const Text('Kaydet', style: TextStyle(fontSize: 11)),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 128,
                  child: layoutsAsync.when(
                    loading: () => const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                    error: (e, _) => Center(
                      child: Text(
                        'Görünümler yüklenemedi: $e',
                        style: const TextStyle(color: Colors.redAccent, fontSize: 11),
                      ),
                    ),
                    data: (layouts) {
                      if (layouts.isEmpty) {
                        return const Center(
                          child: Text(
                            'Henüz kayıtlı görünüm yok',
                            style: TextStyle(
                              color: Color(0xFF6B7280),
                              fontSize: 11,
                            ),
                          ),
                        );
                      }
                      final allChannels = devicesAsync.valueOrNull
                              ?.expand((d) => d.channels)
                              .toList() ??
                          const <CameraChannel>[];
                      return ListView.builder(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        itemCount: layouts.length,
                        itemBuilder: (ctx, idx) {
                          final preset = layouts[idx];
                          return _LayoutRow(
                            preset: preset,
                            onApply: () =>
                                gridNotifier.applyLayout(preset, allChannels),
                            onDelete: () => ref
                                .read(layoutsProvider.notifier)
                                .deletePreset(preset.id),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<DeviceModel> _filterDevices(List<DeviceModel> devices, String q) {
    if (q.isEmpty) return devices;
    final out = <DeviceModel>[];
    for (final dev in devices) {
      final devMatches = dev.name.toLowerCase().contains(q) ||
          dev.ip.toLowerCase().contains(q) ||
          dev.manufacturer.toLowerCase().contains(q);
      final matchingChannels = dev.channels
          .where((c) => c.name.toLowerCase().contains(q))
          .toList();
      if (devMatches) {
        out.add(dev);
      } else if (matchingChannels.isNotEmpty) {
        out.add(
          DeviceModel(
            id: dev.id,
            name: dev.name,
            ip: dev.ip,
            port: dev.port,
            onvifUrl: dev.onvifUrl,
            username: dev.username,
            password: dev.password,
            deviceType: dev.deviceType,
            manufacturer: dev.manufacturer,
            model: dev.model,
            status: dev.status,
            createdAt: dev.createdAt,
            channels: matchingChannels,
          ),
        );
      }
    }
    return out;
  }

  Widget _buildNvrNode(
    DeviceModel nvr,
    Set<int> activeChannelIds,
    GridStateNotifier gridNotifier,
  ) {
    final isCollapsed = _collapsedDevices.contains(nvr.id);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () {
            setState(() {
              if (isCollapsed) {
                _collapsedDevices.remove(nvr.id);
              } else {
                _collapsedDevices.add(nvr.id);
              }
            });
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            color: const Color(0xFF1B1F28),
            child: Row(
              children: [
                Icon(
                  isCollapsed
                      ? Icons.keyboard_arrow_right
                      : Icons.keyboard_arrow_down,
                  size: 16,
                  color: Colors.white70,
                ),
                const SizedBox(width: 4),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: _deviceStatusColor(nvr.status),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.dns_outlined,
                    size: 15, color: Color(0xFF60A5FA)),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        nvr.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${nvr.ip} • ${nvr.channels.length} Kanal',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF9CA3AF),
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
                Tooltip(
                  message: 'Tüm Kanalları Ekle',
                  child: InkWell(
                    onTap: () => gridNotifier.assignAllDeviceChannels(nvr),
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E3A8A),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        'Tümünü Ekle',
                        style: TextStyle(
                          color: Color(0xFFBFDBFE),
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  onTap: () => _confirmDeleteDevice(nvr),
                  child: const Padding(
                    padding: EdgeInsets.all(3),
                    child: Icon(
                      Icons.delete_outline,
                      size: 15,
                      color: Color(0xFF9CA3AF),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!isCollapsed)
          ...nvr.channels.map(
            (ch) => _ChannelTreeTile(
              channel: ch,
              isActive: activeChannelIds.contains(ch.id),
              indented: true,
              onDoubleTap: () => gridNotifier.assignChannelToNextFreeSlot(ch),
            ),
          ),
      ],
    );
  }

  Widget _buildStandaloneCameraNode(
    DeviceModel cam,
    Set<int> activeChannelIds,
    GridStateNotifier gridNotifier,
  ) {
    final channels = cam.channels;
    if (channels.length == 1) {
      final ch = channels.first;
      return Row(
        children: [
          Expanded(
            child: _ChannelTreeTile(
              channel: ch,
              subtitle: cam.ip,
              isActive: activeChannelIds.contains(ch.id),
              indented: false,
              onDoubleTap: () => gridNotifier.assignChannelToNextFreeSlot(ch),
            ),
          ),
          IconButton(
            onPressed: () => _confirmDeleteDevice(cam),
            icon: const Icon(Icons.delete_outline, size: 15),
            color: const Color(0xFF9CA3AF),
            padding: const EdgeInsets.all(4),
            constraints: const BoxConstraints(),
          ),
          const SizedBox(width: 6),
        ],
      );
    }

    return _buildNvrNode(cam, activeChannelIds, gridNotifier);
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Text(
        title,
        style: const TextStyle(
          color: Color(0xFF6B7280),
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
        ),
      ),
    );
  }
}

class _ChannelTreeTile extends StatelessWidget {
  final CameraChannel channel;
  final String? subtitle;
  final bool isActive;
  final bool indented;
  final VoidCallback onDoubleTap;

  const _ChannelTreeTile({
    required this.channel,
    this.subtitle,
    required this.isActive,
    required this.indented,
    required this.onDoubleTap,
  });

  @override
  Widget build(BuildContext context) {
    final row = InkWell(
      onDoubleTap: onDoubleTap,
      child: Container(
        padding: EdgeInsets.fromLTRB(indented ? 28 : 12, 6, 8, 6),
        color: isActive
            ? const Color(0xFF1E293B).withValues(alpha: 0.65)
            : Colors.transparent,
        child: Row(
          children: [
            Icon(
              Icons.videocam_outlined,
              size: 15,
              color: isActive ? const Color(0xFF22C55E) : Colors.white60,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    channel.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isActive ? Colors.white : Colors.white70,
                      fontSize: 12,
                      fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Text(
                      subtitle!,
                      style: const TextStyle(
                        color: Color(0xFF6B7280),
                        fontSize: 10,
                      ),
                    ),
                ],
              ),
            ),
            if (channel.ptzSupported)
              Container(
                margin: const EdgeInsets.only(right: 4),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                  color: const Color(0xFF312E81),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: const Text(
                  'PTZ',
                  style: TextStyle(
                    color: Color(0xFFC7D2FE),
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            if (isActive)
              const Icon(
                Icons.play_circle_fill,
                size: 13,
                color: Color(0xFF22C55E),
              ),
          ],
        ),
      ),
    );

    return Draggable<CameraChannel>(
      data: channel,
      feedback: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF2563EB),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.videocam, size: 15, color: Colors.white),
              const SizedBox(width: 6),
              Text(
                channel.name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
      child: row,
    );
  }
}

class _LayoutRow extends StatelessWidget {
  final GridLayoutPreset preset;
  final VoidCallback onApply;
  final VoidCallback onDelete;

  const _LayoutRow({
    required this.preset,
    required this.onApply,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onApply,
      borderRadius: BorderRadius.circular(5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFF1F2430),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: const Color(0xFF2E3442)),
              ),
              child: Text(
                '${preset.gridSize}x${preset.gridSize}',
                style: const TextStyle(
                  color: Color(0xFF93C5FD),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                preset.name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
            InkWell(
              onTap: onDelete,
              child: const Icon(
                Icons.close,
                size: 14,
                color: Color(0xFF6B7280),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
