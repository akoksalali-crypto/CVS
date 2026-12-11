import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/grid_layout.dart';
import '../providers/cms_providers.dart';
import '../services/window_tray_bridge.dart';
import '../widgets/ptz_control_panel.dart';
import '../widgets/sidebar_device_tree.dart';
import '../widgets/video_grid_view.dart';
import 'discovery_dialog.dart';

/// Main CMS Command Center screen combining device tree, GPU video grid,
/// matrix/pagination toolbar, and PTZ panel.
class MainCmsScreen extends ConsumerStatefulWidget {
  const MainCmsScreen({super.key});

  @override
  ConsumerState<MainCmsScreen> createState() => _MainCmsScreenState();
}

class _MainCmsScreenState extends ConsumerState<MainCmsScreen> {
  Timer? _clockTimer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _now = DateTime.now());
      }
    });
    Future.microtask(_bootstrap);
  }

  Future<GridSessionState?> _fetchGridSessionSafely() async {
    try {
      return await ref.read(apiClientProvider).getGridSession();
    } catch (_) {
      return null;
    }
  }

  Future<void> _bootstrap() async {
    final ok = await ref.read(backendStatusProvider.notifier).initialize();
    if (!ok || !mounted) return;

    final results = await Future.wait([
      ref.read(devicesProvider.notifier).load(),
      ref.read(layoutsProvider.notifier).load(),
      _fetchGridSessionSafely(),
    ]);

    if (!mounted) return;
    final savedSession = results[2] as GridSessionState?;
    if (savedSession == null) return;
    final devices = ref.read(devicesProvider).valueOrNull;
    if (devices == null) return;
    final allChannels =
        devices.expand((d) => d.channels).toList(growable: false);
    ref
        .read(gridStateProvider.notifier)
        .restoreSession(savedSession, allChannels);
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  Future<void> _openDiscovery({int initialTab = 0}) async {
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DiscoveryDialog(initialTab: initialTab),
    );
  }

  Future<void> _promptSaveLayout() async {
    final grid = ref.read(gridStateProvider);
    if (grid.slots.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Kaydetmek için önce matrise en az bir kamera ekleyin.'),
        ),
      );
      return;
    }

    final ctrl = TextEditingController();
    final savedName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161920),
        title: const Text('Görünüm Düzenini Kaydet'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Örn: Mağaza Genel veya Depo & Kasa',
            hintStyle: TextStyle(color: Color(0xFF6B7280)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('İptal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );

    if (savedName != null && savedName.isNotEmpty) {
      await ref.read(layoutsProvider.notifier).savePreset(
            name: savedName,
            gridSize: grid.gridSize,
            slots: grid.slots,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('"$savedName" görünümü kaydedildi.')),
        );
      }
    }
  }

  String _formatClock(DateTime dt) {
    final d = '${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')}.${dt.year}';
    final t = '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';
    return '$d  $t';
  }

  @override
  Widget build(BuildContext context) {
    final backend = ref.watch(backendStatusProvider);
    final grid = ref.watch(gridStateProvider);
    final gridNotifier = ref.read(gridStateProvider.notifier);
    final showPtz = ref.watch(ptzPanelVisibleProvider);

    return Scaffold(
      backgroundColor: const Color(0xFF0F1115),
      body: Column(
        children: [
          // Top command bar
          Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: const BoxDecoration(
              color: Color(0xFF161920),
              border: Border(bottom: BorderSide(color: Color(0xFF262B36))),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.security,
                  size: 19,
                  color: Color(0xFF3B82F6),
                ),
                const SizedBox(width: 8),
                const Text(
                  'CMS Komuta Merkezi',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.3,
                  ),
                ),
                const SizedBox(width: 14),
                _BackendBadge(
                  status: backend,
                  onRetry: _bootstrap,
                ),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F1115),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: const Color(0xFF262B36)),
                  ),
                  child: Text(
                    'Aktif Akış: ${grid.slots.length}',
                    style: const TextStyle(
                      color: Color(0xFF93C5FD),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  _formatClock(_now),
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 12),
                Tooltip(
                  message: showPtz ? 'PTZ Panelini Gizle' : 'PTZ Panelini Göster',
                  child: IconButton(
                    onPressed: () => ref
                        .read(ptzPanelVisibleProvider.notifier)
                        .state = !showPtz,
                    icon: Icon(
                      Icons.control_camera,
                      size: 19,
                      color: showPtz
                          ? const Color(0xFF3B82F6)
                          : const Color(0xFF9CA3AF),
                    ),
                  ),
                ),
                Tooltip(
                  message: 'Tepsiye Küçült (Arka Planda Çalıştır)',
                  child: IconButton(
                    onPressed: () => WindowTrayBridge().hideToTray(),
                    icon: const Icon(
                      Icons.vertical_align_bottom,
                      size: 19,
                      color: Color(0xFF9CA3AF),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Main workspace
          Expanded(
            child: Row(
              children: [
                SidebarDeviceTree(
                  onOpenDiscovery: () => _openDiscovery(initialTab: 0),
                  onOpenManualAdd: () => _openDiscovery(initialTab: 1),
                  onSaveLayoutPressed: _promptSaveLayout,
                ),
                const Expanded(
                  child: VideoGridView(),
                ),
                if (showPtz) const PtzControlPanel(),
              ],
            ),
          ),

          // Bottom matrix & pagination toolbar
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: const BoxDecoration(
              color: Color(0xFF161920),
              border: Border(top: BorderSide(color: Color(0xFF262B36))),
            ),
            child: Row(
              children: [
                const Text(
                  'Matris:',
                  style: TextStyle(color: Color(0xFF9CA3AF), fontSize: 12),
                ),
                const SizedBox(width: 8),
                ...kSupportedGridSizes.map((size) {
                  final active =
                      grid.fullscreenSlot == null && grid.gridSize == size;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InkWell(
                      onTap: () => gridNotifier.setGridSize(size),
                      borderRadius: BorderRadius.circular(5),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: active
                              ? const Color(0xFF2563EB)
                              : const Color(0xFF1F2430),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: active
                                ? const Color(0xFF60A5FA)
                                : const Color(0xFF2E3442),
                          ),
                        ),
                        child: Text(
                          '${size}x$size',
                          style: TextStyle(
                            color: active ? Colors.white : Colors.white70,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
                const SizedBox(width: 14),
                const VerticalDivider(width: 1, indent: 10, endIndent: 10),
                const SizedBox(width: 14),

                // Pagination
                IconButton(
                  onPressed:
                      grid.currentPage > 0 ? gridNotifier.prevPage : null,
                  icon: const Icon(Icons.chevron_left, size: 19),
                  tooltip: 'Önceki Sayfa',
                ),
                Text(
                  'Sayfa ${grid.currentPage + 1} / ${grid.totalPages}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                IconButton(
                  onPressed: gridNotifier.nextPage,
                  icon: const Icon(Icons.chevron_right, size: 19),
                  tooltip: 'Sonraki Sayfa',
                ),

                const Spacer(),
                Text(
                  grid.fullscreenSlot != null || grid.gridSize == 1
                      ? 'Akış Modu: MAIN (HD/4K)'
                      : 'Akış Modu: SUB (Çoklu Performans)',
                  style: const TextStyle(
                    color: Color(0xFF9CA3AF),
                    fontSize: 11,
                  ),
                ),
                const SizedBox(width: 16),
                OutlinedButton.icon(
                  onPressed: _promptSaveLayout,
                  icon: const Icon(Icons.bookmark_add_outlined, size: 15),
                  label: const Text('Düzeni Kaydet',
                      style: TextStyle(fontSize: 11)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white70,
                    side: const BorderSide(color: Color(0xFF2E3442)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: grid.slots.isEmpty ? null : gridNotifier.clearAll,
                  icon: const Icon(Icons.clear_all, size: 15),
                  label: const Text('Tümünü Temizle',
                      style: TextStyle(fontSize: 11)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFFCA5A5),
                    side: const BorderSide(color: Color(0xFF3F2328)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BackendBadge extends StatelessWidget {
  final BackendStatus status;
  final VoidCallback onRetry;

  const _BackendBadge({
    required this.status,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final Color dotColor;
    final String label;
    if (status.checking) {
      dotColor = const Color(0xFFF59E0B);
      label = 'Servis Başlatılıyor...';
    } else if (status.ready) {
      dotColor = const Color(0xFF22C55E);
      label = 'Yerel Servis Aktif (127.0.0.1:8765)';
    } else {
      dotColor = const Color(0xFFEF4444);
      label = 'Servis Kapalı';
    }

    return Tooltip(
      message: status.error ?? label,
      child: InkWell(
        onTap: status.ready ? null : onRetry,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xFF0F1115),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF262B36)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(color: Colors.white70, fontSize: 11),
              ),
              if (!status.ready && !status.checking) ...[
                const SizedBox(width: 6),
                const Icon(Icons.refresh, size: 13, color: Color(0xFF93C5FD)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
