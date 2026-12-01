/// Supported grid dimensions (NxN).
const List<int> kSupportedGridSizes = [1, 2, 3, 4, 6, 8];

/// Mapping of a grid slot index to a persisted camera channel ID.
class GridSlotItem {
  final int slot;
  final int channelId;

  const GridSlotItem({
    required this.slot,
    required this.channelId,
  });

  factory GridSlotItem.fromJson(Map<String, dynamic> json) {
    return GridSlotItem(
      slot: (json['slot'] as num).toInt(),
      channelId: (json['channel_id'] as num).toInt(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'slot': slot,
      'channel_id': channelId,
    };
  }
}

/// Saved CMS layout preset stored in SQLite.
class GridLayoutPreset {
  final int id;
  final String name;
  final int gridSize;
  final List<GridSlotItem> cells;
  final String createdAt;
  final String updatedAt;

  const GridLayoutPreset({
    required this.id,
    required this.name,
    required this.gridSize,
    required this.cells,
    this.createdAt = '',
    this.updatedAt = '',
  });

  factory GridLayoutPreset.fromJson(Map<String, dynamic> json) {
    final rawCells = (json['cells'] as List<dynamic>?) ?? const [];
    return GridLayoutPreset(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: (json['name'] as String?) ?? '',
      gridSize: (json['grid_size'] as num?)?.toInt() ?? 2,
      cells: rawCells
          .whereType<Map<String, dynamic>>()
          .map(GridSlotItem.fromJson)
          .toList(),
      createdAt: (json['created_at'] as String?) ?? '',
      updatedAt: (json['updated_at'] as String?) ?? '',
    );
  }
}

/// Active workspace grid session persisted automatically across restarts.
class GridSessionState {
  final int gridSize;
  final int currentPage;
  final List<GridSlotItem> cells;

  const GridSessionState({
    this.gridSize = 2,
    this.currentPage = 0,
    this.cells = const [],
  });

  factory GridSessionState.fromJson(Map<String, dynamic> json) {
    final rawCells = (json['cells'] as List<dynamic>?) ?? const [];
    return GridSessionState(
      gridSize: (json['grid_size'] as num?)?.toInt() ?? 2,
      currentPage: (json['current_page'] as num?)?.toInt() ?? 0,
      cells: rawCells
          .whereType<Map<String, dynamic>>()
          .map(GridSlotItem.fromJson)
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'grid_size': gridSize,
      'current_page': currentPage,
      'cells': cells.map((c) => c.toJson()).toList(),
    };
  }
}
