import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/camera_channel.dart';
import '../models/device.dart';
import '../models/grid_layout.dart';
import '../services/api_client.dart';
import '../services/backend_process_manager.dart';

final backendManagerProvider = Provider<BackendProcessManager>((ref) {
  return BackendProcessManager();
});

final apiClientProvider = Provider<CmsApiClient>((ref) {
  final manager = ref.watch(backendManagerProvider);
  return CmsApiClient(baseUrl: manager.baseUrl);
});

class BackendStatus {
  final bool checking;
  final bool ready;
  final String? error;

  const BackendStatus({
    this.checking = true,
    this.ready = false,
    this.error,
  });

  BackendStatus copyWith({
    bool? checking,
    bool? ready,
    String? error,
  }) {
    return BackendStatus(
      checking: checking ?? this.checking,
      ready: ready ?? this.ready,
      error: error,
    );
  }
}

class BackendStatusNotifier extends StateNotifier<BackendStatus> {
  final BackendProcessManager _manager;

  BackendStatusNotifier(this._manager) : super(const BackendStatus());

  Future<bool> initialize() async {
    state = const BackendStatus(checking: true, ready: false);
    final ok = await _manager.ensureStarted();
    state = BackendStatus(
      checking: false,
      ready: ok,
      error: ok ? null : _manager.lastError,
    );
    return ok;
  }

  Future<void> refreshHealth() async {
    final ok = await _manager.checkHealth();
    if (ok != state.ready) {
      state = state.copyWith(checking: false, ready: ok, error: _manager.lastError);
    }
  }
}

final backendStatusProvider =
    StateNotifierProvider<BackendStatusNotifier, BackendStatus>((ref) {
  final manager = ref.watch(backendManagerProvider);
  return BackendStatusNotifier(manager);
});

class DevicesNotifier extends StateNotifier<AsyncValue<List<DeviceModel>>> {
  final CmsApiClient _api;

  DevicesNotifier(this._api) : super(const AsyncValue.loading());

  Future<void> load() async {
    try {
      final devices = await _api.listDevices();
      state = AsyncValue.data(devices);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<DeviceModel> addDevice({
    required String name,
    required String ip,
    int port = 80,
    String onvifUrl = '',
    String username = '',
    String password = '',
    String deviceType = 'camera',
    String manufacturer = '',
    String model = '',
    required List<CameraChannel> channels,
  }) async {
    final created = await _api.createDevice(
      name: name,
      ip: ip,
      port: port,
      onvifUrl: onvifUrl,
      username: username,
      password: password,
      deviceType: deviceType,
      manufacturer: manufacturer,
      model: model,
      channels: channels,
    );
    await load();
    return created;
  }

  Future<void> removeDevice(int deviceId) async {
    await _api.deleteDevice(deviceId);
    await load();
  }
}

final devicesProvider =
    StateNotifierProvider<DevicesNotifier, AsyncValue<List<DeviceModel>>>((ref) {
  final api = ref.watch(apiClientProvider);
  return DevicesNotifier(api);
});

class LayoutsNotifier extends StateNotifier<AsyncValue<List<GridLayoutPreset>>> {
  final CmsApiClient _api;

  LayoutsNotifier(this._api) : super(const AsyncValue.loading());

  Future<void> load() async {
    try {
      final items = await _api.listLayouts();
      state = AsyncValue.data(items);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<GridLayoutPreset> savePreset({
    required String name,
    required int gridSize,
    required Map<int, CameraChannel> slots,
  }) async {
    final cells = slots.entries
        .map((e) => GridSlotItem(slot: e.key, channelId: e.value.id))
        .toList()
      ..sort((a, b) => a.slot.compareTo(b.slot));

    final saved = await _api.saveLayout(
      name: name,
      gridSize: gridSize,
      cells: cells,
    );
    await load();
    return saved;
  }

  Future<void> deletePreset(int layoutId) async {
    await _api.deleteLayout(layoutId);
    await load();
  }
}

final layoutsProvider =
    StateNotifierProvider<LayoutsNotifier, AsyncValue<List<GridLayoutPreset>>>(
        (ref) {
  final api = ref.watch(apiClientProvider);
  return LayoutsNotifier(api);
});

class GridState {
  final int gridSize; // 1, 2, 3, 4, 6, 8
  final int currentPage;
  final Map<int, CameraChannel> slots;
  final int? selectedSlot;
  final int? fullscreenSlot;

  const GridState({
    this.gridSize = 2,
    this.currentPage = 0,
    this.slots = const {},
    this.selectedSlot,
    this.fullscreenSlot,
  });

  int get slotsPerPage => gridSize * gridSize;

  int get totalPages {
    if (slots.isEmpty) return 1;
    final maxSlot = slots.keys.fold<int>(0, (prev, k) => k > prev ? k : prev);
    final pages = (maxSlot ~/ slotsPerPage) + 1;
    return pages < 1 ? 1 : pages;
  }

  CameraChannel? get selectedChannel {
    final target = fullscreenSlot ?? selectedSlot;
    if (target == null) return null;
    return slots[target];
  }

  GridState copyWith({
    int? gridSize,
    int? currentPage,
    Map<int, CameraChannel>? slots,
    int? selectedSlot,
    bool clearSelectedSlot = false,
    int? fullscreenSlot,
    bool clearFullscreenSlot = false,
  }) {
    return GridState(
      gridSize: gridSize ?? this.gridSize,
      currentPage: currentPage ?? this.currentPage,
      slots: slots ?? this.slots,
      selectedSlot:
          clearSelectedSlot ? null : (selectedSlot ?? this.selectedSlot),
      fullscreenSlot:
          clearFullscreenSlot ? null : (fullscreenSlot ?? this.fullscreenSlot),
    );
  }
}

class GridStateNotifier extends StateNotifier<GridState> {
  final Future<void> Function(GridSessionState session)? onPersist;
  Timer? _saveTimer;
  bool _dirty = false;

  GridStateNotifier({this.onPersist}) : super(const GridState());

  GridSessionState _toSessionState() {
    final cells = state.slots.entries
        .map((e) => GridSlotItem(slot: e.key, channelId: e.value.id))
        .toList()
      ..sort((a, b) => a.slot.compareTo(b.slot));
    return GridSessionState(
      gridSize: state.gridSize,
      currentPage: state.currentPage,
      cells: cells,
    );
  }

  void _schedulePersist() {
    if (onPersist == null) return;
    _dirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 250), () {
      flushPendingSave();
    });
  }

  /// Flush any pending debounced grid state immediately to the local backend.
  Future<void> flushPendingSave() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (!_dirty || onPersist == null) return;
    _dirty = false;
    try {
      await onPersist!(_toSessionState());
    } catch (_) {}
  }

  /// Restore previously persisted grid slots on startup without triggering save.
  void restoreSession(
    GridSessionState session,
    List<CameraChannel> allChannels,
  ) {
    final byId = {for (final ch in allChannels) ch.id: ch};
    final nextSlots = <int, CameraChannel>{};
    for (final cell in session.cells) {
      final found = byId[cell.channelId];
      if (found != null && found.enabled) {
        nextSlots[cell.slot] = found;
      }
    }

    final restoredGridSize = kSupportedGridSizes.contains(session.gridSize)
        ? session.gridSize
        : 2;
    final slotsPerPage = restoredGridSize * restoredGridSize;
    int maxPages = 1;
    if (nextSlots.isNotEmpty) {
      final maxSlot = nextSlots.keys.fold<int>(0, (p, k) => k > p ? k : p);
      maxPages = (maxSlot ~/ slotsPerPage) + 1;
    }
    final clampedPage = session.currentPage.clamp(0, maxPages - 1);

    state = GridState(
      gridSize: restoredGridSize,
      currentPage: clampedPage,
      slots: nextSlots,
      selectedSlot: nextSlots.isNotEmpty ? nextSlots.keys.first : null,
      fullscreenSlot: null,
    );
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }

  void assignChannelToSlot(int slot, CameraChannel channel) {
    final next = Map<int, CameraChannel>.from(state.slots);
    next[slot] = channel;
    state = state.copyWith(slots: next, selectedSlot: slot);
    _schedulePersist();
  }

  void assignChannelToNextFreeSlot(CameraChannel channel) {
    // If the channel is already on screen, jump to & select it.
    for (final entry in state.slots.entries) {
      if (entry.value.id == channel.id) {
        final targetPage = entry.key ~/ state.slotsPerPage;
        final pageChanged = targetPage != state.currentPage;
        state = state.copyWith(
          currentPage: targetPage,
          selectedSlot: entry.key,
        );
        if (pageChanged) _schedulePersist();
        return;
      }
    }

    final pageStart = state.currentPage * state.slotsPerPage;
    int targetSlot = pageStart;
    while (state.slots.containsKey(targetSlot)) {
      targetSlot++;
    }

    final next = Map<int, CameraChannel>.from(state.slots);
    next[targetSlot] = channel;
    final targetPage = targetSlot ~/ state.slotsPerPage;
    state = state.copyWith(
      slots: next,
      selectedSlot: targetSlot,
      currentPage: targetPage,
      clearFullscreenSlot: true,
    );
    _schedulePersist();
  }

  void assignAllDeviceChannels(DeviceModel device) {
    final enabledChannels =
        device.channels.where((c) => c.enabled).toList(growable: false);
    if (enabledChannels.isEmpty) return;

    var nextGridSize = state.gridSize;
    final currentCap = nextGridSize * nextGridSize;
    if (currentCap < enabledChannels.length) {
      for (final candidate in kSupportedGridSizes) {
        if (candidate * candidate >= enabledChannels.length) {
          nextGridSize = candidate;
          break;
        }
      }
      if (nextGridSize * nextGridSize < enabledChannels.length) {
        nextGridSize = kSupportedGridSizes.last;
      }
    }

    final nextSlots = Map<int, CameraChannel>.from(state.slots);
    var cursor = 0;
    for (final ch in enabledChannels) {
      while (nextSlots.containsKey(cursor)) {
        cursor++;
      }
      nextSlots[cursor] = ch;
      cursor++;
    }

    state = state.copyWith(
      gridSize: nextGridSize,
      currentPage: 0,
      slots: nextSlots,
      selectedSlot: nextSlots.isNotEmpty ? nextSlots.keys.first : null,
      clearFullscreenSlot: true,
    );
    _schedulePersist();
  }

  void swapOrMoveSlot(int fromSlot, int toSlot) {
    if (fromSlot == toSlot) return;
    final next = Map<int, CameraChannel>.from(state.slots);
    final source = next[fromSlot];
    if (source == null) return;
    final target = next[toSlot];
    next[toSlot] = source;
    if (target != null) {
      next[fromSlot] = target;
    } else {
      next.remove(fromSlot);
    }
    state = state.copyWith(slots: next, selectedSlot: toSlot);
    _schedulePersist();
  }

  void clearSlot(int slot) {
    if (!state.slots.containsKey(slot)) return;
    final next = Map<int, CameraChannel>.from(state.slots)..remove(slot);
    state = state.copyWith(
      slots: next,
      clearSelectedSlot: state.selectedSlot == slot,
      clearFullscreenSlot: state.fullscreenSlot == slot,
    );
    _schedulePersist();
  }

  void clearAll() {
    state = state.copyWith(
      slots: const {},
      currentPage: 0,
      clearSelectedSlot: true,
      clearFullscreenSlot: true,
    );
    _schedulePersist();
  }

  void removeChannelsForDevice(int deviceId) {
    final hadAny = state.slots.values.any((ch) => ch.deviceId == deviceId);
    if (!hadAny) return;
    final next = Map<int, CameraChannel>.from(state.slots)
      ..removeWhere((_, ch) => ch.deviceId == deviceId);
    final clearFull = state.fullscreenSlot != null &&
        !next.containsKey(state.fullscreenSlot);
    final clearSel =
        state.selectedSlot != null && !next.containsKey(state.selectedSlot);
    state = state.copyWith(
      slots: next,
      clearFullscreenSlot: clearFull,
      clearSelectedSlot: clearSel,
    );
    _schedulePersist();
  }

  void selectSlot(int slot) {
    state = state.copyWith(selectedSlot: slot);
  }

  void toggleFullscreen(int slot) {
    if (!state.slots.containsKey(slot)) return;
    if (state.fullscreenSlot == slot) {
      state = state.copyWith(clearFullscreenSlot: true, selectedSlot: slot);
    } else {
      state = state.copyWith(fullscreenSlot: slot, selectedSlot: slot);
    }
  }

  void setGridSize(int size) {
    if (!kSupportedGridSizes.contains(size)) return;
    state = state.copyWith(
      gridSize: size,
      currentPage: 0,
      clearFullscreenSlot: true,
    );
    _schedulePersist();
  }

  void nextPage() {
    final next = state.currentPage + 1;
    state = state.copyWith(currentPage: next, clearFullscreenSlot: true);
    _schedulePersist();
  }

  void prevPage() {
    if (state.currentPage <= 0) return;
    state = state.copyWith(
      currentPage: state.currentPage - 1,
      clearFullscreenSlot: true,
    );
    _schedulePersist();
  }

  void applyLayout(GridLayoutPreset preset, List<CameraChannel> allChannels) {
    final byId = {for (final ch in allChannels) ch.id: ch};
    final nextSlots = <int, CameraChannel>{};
    for (final cell in preset.cells) {
      final found = byId[cell.channelId];
      if (found != null) {
        nextSlots[cell.slot] = found;
      }
    }
    state = GridState(
      gridSize: kSupportedGridSizes.contains(preset.gridSize)
          ? preset.gridSize
          : 2,
      currentPage: 0,
      slots: nextSlots,
      selectedSlot: nextSlots.isNotEmpty ? nextSlots.keys.first : null,
      fullscreenSlot: null,
    );
    _schedulePersist();
  }
}

final gridStateProvider =
    StateNotifierProvider<GridStateNotifier, GridState>((ref) {
  final api = ref.watch(apiClientProvider);
  return GridStateNotifier(onPersist: api.saveGridSession);
});

final ptzPanelVisibleProvider = StateProvider<bool>((ref) => true);

/// True while the Windows desktop window is hidden to the system tray (sleep mode).
final windowHiddenToTrayProvider = StateProvider<bool>((ref) => false);
