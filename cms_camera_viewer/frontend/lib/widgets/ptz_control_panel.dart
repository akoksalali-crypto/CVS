import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/cms_providers.dart';

/// Right-side collapsible ONVIF PTZ control panel for the selected camera tile.
class PtzControlPanel extends ConsumerStatefulWidget {
  const PtzControlPanel({super.key});

  @override
  ConsumerState<PtzControlPanel> createState() => _PtzControlPanelState();
}

class _PtzControlPanelState extends ConsumerState<PtzControlPanel> {
  double _speed = 0.5;
  String? _statusMessage;

  Future<void> _startMove(int channelId, String direction) async {
    setState(() => _statusMessage = null);
    try {
      await ref.read(apiClientProvider).ptzMove(
            channelId: channelId,
            direction: direction,
            speed: _speed,
          );
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = e.toString());
      }
    }
  }

  Future<void> _stopMove(int channelId) async {
    try {
      await ref.read(apiClientProvider).ptzStop(channelId: channelId);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final grid = ref.watch(gridStateProvider);
    final selected = grid.selectedChannel;
    final canPtz = selected != null && selected.ptzSupported;

    return Container(
      width: 224,
      decoration: const BoxDecoration(
        color: Color(0xFF161920),
        border: Border(left: BorderSide(color: Color(0xFF262B36))),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.control_camera, size: 16, color: Color(0xFF60A5FA)),
              SizedBox(width: 6),
              Text(
                'PTZ KONTROLÜ',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF0F1115),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFF262B36)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  selected?.name ?? 'Kamera Seçilmedi',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  selected == null
                      ? 'Kontrol etmek için bir hücre seçin.'
                      : (canPtz
                          ? 'ONVIF PTZ hazır'
                          : 'Bu kanal PTZ desteklemiyor'),
                  style: TextStyle(
                    color: canPtz
                        ? const Color(0xFF22C55E)
                        : const Color(0xFF9CA3AF),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 8-way PTZ D-pad + center Stop
          Center(
            child: Opacity(
              opacity: canPtz ? 1.0 : 0.4,
              child: AbsorbPointer(
                absorbing: !canPtz,
                child: Column(
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _PtzHoldButton(
                          icon: Icons.north_west,
                          onStart: () => _startMove(selected!.id, 'up_left'),
                          onStop: () => _stopMove(selected!.id),
                        ),
                        const SizedBox(width: 6),
                        _PtzHoldButton(
                          icon: Icons.keyboard_arrow_up,
                          onStart: () => _startMove(selected!.id, 'up'),
                          onStop: () => _stopMove(selected!.id),
                        ),
                        const SizedBox(width: 6),
                        _PtzHoldButton(
                          icon: Icons.north_east,
                          onStart: () => _startMove(selected!.id, 'up_right'),
                          onStop: () => _stopMove(selected!.id),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _PtzHoldButton(
                          icon: Icons.keyboard_arrow_left,
                          onStart: () => _startMove(selected!.id, 'left'),
                          onStop: () => _stopMove(selected!.id),
                        ),
                        const SizedBox(width: 6),
                        Tooltip(
                          message: 'PTZ Durdur',
                          child: InkWell(
                            onTap: selected == null
                                ? null
                                : () => _stopMove(selected.id),
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                color: const Color(0xFF1F2430),
                                borderRadius: BorderRadius.circular(8),
                                border:
                                    Border.all(color: const Color(0xFF334155)),
                              ),
                              child: const Icon(
                                Icons.stop,
                                size: 20,
                                color: Color(0xFFEF4444),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _PtzHoldButton(
                          icon: Icons.keyboard_arrow_right,
                          onStart: () => _startMove(selected!.id, 'right'),
                          onStop: () => _stopMove(selected!.id),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _PtzHoldButton(
                          icon: Icons.south_west,
                          onStart: () => _startMove(selected!.id, 'down_left'),
                          onStop: () => _stopMove(selected!.id),
                        ),
                        const SizedBox(width: 6),
                        _PtzHoldButton(
                          icon: Icons.keyboard_arrow_down,
                          onStart: () => _startMove(selected!.id, 'down'),
                          onStop: () => _stopMove(selected!.id),
                        ),
                        const SizedBox(width: 6),
                        _PtzHoldButton(
                          icon: Icons.south_east,
                          onStart: () => _startMove(selected!.id, 'down_right'),
                          onStop: () => _stopMove(selected!.id),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Zoom In / Zoom Out
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Expanded(
                          child: _PtzHoldLabelButton(
                            icon: Icons.zoom_in,
                            label: 'Yakınlaş',
                            onStart: () => _startMove(selected!.id, 'zoom_in'),
                            onStop: () => _stopMove(selected!.id),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _PtzHoldLabelButton(
                            icon: Icons.zoom_out,
                            label: 'Uzaklaş',
                            onStart: () =>
                                _startMove(selected!.id, 'zoom_out'),
                            onStop: () => _stopMove(selected!.id),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Hareket Hızı',
                style: TextStyle(color: Color(0xFF9CA3AF), fontSize: 11),
              ),
              Text(
                '${(_speed * 100).round()}%',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          Slider(
            value: _speed,
            min: 0.1,
            max: 1.0,
            divisions: 9,
            onChanged: (v) => setState(() => _speed = v),
          ),
          if (_statusMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _statusMessage!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 11),
              ),
            ),
          const Spacer(),
          const Text(
            'İpucu: Fare tekerleği ile tüm kameralarda dijital zoom, basılı tutarak pan yapabilirsiniz.',
            style: TextStyle(color: Color(0xFF6B7280), fontSize: 10),
          ),
        ],
      ),
    );
  }
}

class _PtzHoldButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onStart;
  final VoidCallback onStop;

  const _PtzHoldButton({
    required this.icon,
    required this.onStart,
    required this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => onStart(),
      onPointerUp: (_) => onStop(),
      onPointerCancel: (_) => onStop(),
      child: Material(
        color: const Color(0xFF1F2430),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: () {},
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF2E3442)),
            ),
            child: Icon(icon, size: 22, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _PtzHoldLabelButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onStart;
  final VoidCallback onStop;

  const _PtzHoldLabelButton({
    required this.icon,
    required this.label,
    required this.onStart,
    required this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => onStart(),
      onPointerUp: (_) => onStop(),
      onPointerCancel: (_) => onStop(),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF1F2430),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFF2E3442)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: Colors.white),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}
