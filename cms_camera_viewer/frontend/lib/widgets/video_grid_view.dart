import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/camera_channel.dart';
import '../providers/cms_providers.dart';
import 'camera_tile.dart';

/// Dynamic NxN video grid supporting 1x1..8x8, pagination, drag-and-drop,
/// and automatic Sub/Main dual-stream switching.
class VideoGridView extends ConsumerWidget {
  const VideoGridView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hiddenToTray = ref.watch(windowHiddenToTrayProvider);
    if (hiddenToTray) {
      return const ColoredBox(color: Color(0xFF0F1115));
    }

    final grid = ref.watch(gridStateProvider);
    final notifier = ref.read(gridStateProvider.notifier);

    if (grid.fullscreenSlot != null &&
        grid.slots.containsKey(grid.fullscreenSlot)) {
      final slot = grid.fullscreenSlot!;
      final channel = grid.slots[slot]!;
      return Container(
        color: const Color(0xFF0A0C10),
        padding: const EdgeInsets.all(4),
        child: CameraTile(
          key: ValueKey('tile-$slot-${channel.id}'),
          slotIndex: slot,
          channel: channel,
          useMainStream: true,
          isSelected: true,
          isFullscreen: true,
          onSelect: () => notifier.selectSlot(slot),
          onToggleFullscreen: () => notifier.toggleFullscreen(slot),
          onClose: () => notifier.clearSlot(slot),
        ),
      );
    }

    final n = grid.gridSize;
    final pageStart = grid.currentPage * grid.slotsPerPage;
    final useMain = n == 1;

    return Container(
      color: const Color(0xFF0F1115),
      padding: const EdgeInsets.all(4),
      child: Column(
        children: List.generate(n, (row) {
          return Expanded(
            child: Row(
              children: List.generate(n, (col) {
                final slotIndex = pageStart + row * n + col;
                final channel = grid.slots[slotIndex];
                final isSelected = grid.selectedSlot == slotIndex;

                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: DragTarget<Object>(
                      onWillAcceptWithDetails: (details) {
                        return details.data is CameraChannel ||
                            (details.data is int && details.data != slotIndex);
                      },
                      onAcceptWithDetails: (details) {
                        final data = details.data;
                        if (data is CameraChannel) {
                          notifier.assignChannelToSlot(slotIndex, data);
                        } else if (data is int) {
                          notifier.swapOrMoveSlot(data, slotIndex);
                        }
                      },
                      builder: (context, candidateData, rejectedData) {
                        final isDropHover = candidateData.isNotEmpty;
                        if (channel == null) {
                          return _EmptyGridCell(
                            slotNumber: slotIndex + 1,
                            isSelected: isSelected,
                            isDropHover: isDropHover,
                            onTap: () => notifier.selectSlot(slotIndex),
                          );
                        }

                        final tile = CameraTile(
                          key: ValueKey('tile-$slotIndex-${channel.id}'),
                          slotIndex: slotIndex,
                          channel: channel,
                          useMainStream: useMain,
                          isSelected: isSelected,
                          isFullscreen: false,
                          onSelect: () => notifier.selectSlot(slotIndex),
                          onToggleFullscreen: () =>
                              notifier.toggleFullscreen(slotIndex),
                          onClose: () => notifier.clearSlot(slotIndex),
                        );

                        return Draggable<int>(
                          data: slotIndex,
                          feedback: Material(
                            color: Colors.transparent,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1D4ED8),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.videocam,
                                      size: 16, color: Colors.white),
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
                          child: Container(
                            decoration: isDropHover
                                ? BoxDecoration(
                                    border: Border.all(
                                      color: const Color(0xFF38BDF8),
                                      width: 2,
                                    ),
                                  )
                                : null,
                            child: tile,
                          ),
                        );
                      },
                    ),
                  ),
                );
              }),
            ),
          );
        }),
      ),
    );
  }
}

class _EmptyGridCell extends StatelessWidget {
  final int slotNumber;
  final bool isSelected;
  final bool isDropHover;
  final VoidCallback onTap;

  const _EmptyGridCell({
    required this.slotNumber,
    required this.isSelected,
    required this.isDropHover,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = isDropHover
        ? const Color(0xFF38BDF8)
        : (isSelected ? const Color(0xFF3B82F6) : const Color(0xFF232834));

    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: isDropHover
              ? const Color(0xFF172030)
              : const Color(0xFF12151B),
          border: Border.all(
            color: borderColor,
            width: isDropHover || isSelected ? 1.6 : 1.0,
          ),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isDropHover ? Icons.add_to_queue : Icons.videocam_off_outlined,
                size: 22,
                color: isDropHover
                    ? const Color(0xFF38BDF8)
                    : const Color(0xFF3F4756),
              ),
              const SizedBox(height: 4),
              Text(
                isDropHover ? 'Buraya Bırak' : 'Hücre $slotNumber',
                style: TextStyle(
                  color: isDropHover
                      ? const Color(0xFF7DD3FC)
                      : const Color(0xFF4B5565),
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
