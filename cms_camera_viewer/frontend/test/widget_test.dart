import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cms_camera_viewer/models/camera_channel.dart';
import 'package:cms_camera_viewer/models/device.dart';
import 'package:cms_camera_viewer/models/grid_layout.dart';
import 'package:cms_camera_viewer/providers/cms_providers.dart';

void main() {
  test('GridStateNotifier assigns NVR channels and switches dual-stream', () {
    final notifier = GridStateNotifier();
    final nvr = DeviceModel(
      id: 1,
      name: 'Depo NVR',
      ip: '192.168.1.200',
      port: 80,
      deviceType: 'nvr',
      channels: List.generate(
        5,
        (i) => CameraChannel(
          id: i + 1,
          deviceId: 1,
          channelIndex: i + 1,
          name: 'Kanal ${i + 1}',
          mainStreamUrl: 'rtsp://admin:pass@192.168.1.200:554/ch${i + 1}/main',
          subStreamUrl: 'rtsp://admin:pass@192.168.1.200:554/ch${i + 1}/sub',
        ),
      ),
    );

    notifier.assignAllDeviceChannels(nvr);
    expect(notifier.state.gridSize, 3);
    expect(notifier.state.slots.length, 5);

    notifier.toggleFullscreen(0);
    expect(notifier.state.fullscreenSlot, 0);
    expect(
      notifier.state.slots[0]!.streamUrl(main: true),
      contains('/main'),
    );
    expect(
      notifier.state.slots[0]!.streamUrl(main: false),
      contains('/sub'),
    );
  });

  test('GridStateNotifier persists mutations and restores session without re-saving', () async {
    final savedSessions = <GridSessionState>[];
    final notifier = GridStateNotifier(
      onPersist: (session) async {
        savedSessions.add(session);
      },
    );

    const ch1 = CameraChannel(
      id: 10,
      deviceId: 2,
      channelIndex: 1,
      name: 'Kamera 10',
      mainStreamUrl: 'rtsp://192.168.1.10/main',
      subStreamUrl: 'rtsp://192.168.1.10/sub',
    );
    const ch2 = CameraChannel(
      id: 20,
      deviceId: 2,
      channelIndex: 2,
      name: 'Kamera 20',
      mainStreamUrl: 'rtsp://192.168.1.11/main',
      subStreamUrl: 'rtsp://192.168.1.11/sub',
    );

    notifier.setGridSize(3);
    notifier.assignChannelToSlot(2, ch1);
    notifier.assignChannelToSlot(5, ch2);
    await notifier.flushPendingSave();

    expect(savedSessions.length, 1);
    expect(savedSessions.last.gridSize, 3);
    expect(savedSessions.last.cells.length, 2);
    expect(savedSessions.last.cells[0].slot, 2);
    expect(savedSessions.last.cells[0].channelId, 10);

    // Simulate restart with a fresh notifier and one deleted channel (id 999)
    int persistCallsOnRestore = 0;
    final restoredNotifier = GridStateNotifier(
      onPersist: (_) async {
        persistCallsOnRestore++;
      },
    );

    const sessionWithDeletedChannel = GridSessionState(
      gridSize: 3,
      currentPage: 0,
      cells: [
        GridSlotItem(slot: 2, channelId: 10),
        GridSlotItem(slot: 4, channelId: 999),
        GridSlotItem(slot: 5, channelId: 20),
      ],
    );

    restoredNotifier.restoreSession(sessionWithDeletedChannel, [ch1, ch2]);
    await restoredNotifier.flushPendingSave();

    expect(persistCallsOnRestore, 0);
    expect(restoredNotifier.state.gridSize, 3);
    expect(restoredNotifier.state.slots.length, 2);
    expect(restoredNotifier.state.slots[2]?.id, 10);
    expect(restoredNotifier.state.slots[5]?.id, 20);
    expect(restoredNotifier.state.slots.containsKey(4), isFalse);
  });

  test('windowHiddenToTrayProvider toggles sleep mode state', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(windowHiddenToTrayProvider), isFalse);
    container.read(windowHiddenToTrayProvider.notifier).state = true;
    expect(container.read(windowHiddenToTrayProvider), isTrue);
    container.read(windowHiddenToTrayProvider.notifier).state = false;
    expect(container.read(windowHiddenToTrayProvider), isFalse);
  });
}
