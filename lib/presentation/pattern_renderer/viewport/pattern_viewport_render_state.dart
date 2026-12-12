part of 'pattern_viewport.dart';

/// Maintains completion indexes and renderer settings comparisons.
class _PatternViewportRenderState {
  /// Supplies the latest widget configuration.
  _PatternViewportRenderState(this._widget);

  /// Reads current widget inputs after updates.
  final PatternViewport Function() _widget;

  /// Current viewport configuration.
  PatternViewport get widget => _widget();

  /// Glyph layouts shared by every painter created for this viewport.
  final PatternGlyphLayoutCache _glyphLayoutCache = PatternGlyphLayoutCache();

  /// Rasterized glyph atlases shared by viewport painters.
  final PatternGlyphAtlasCache _glyphAtlasCache = PatternGlyphAtlasCache();

  /// Grid paths shared across short-lived painters during same-scale panning.
  final PatternGridGeometryCache _gridGeometryCache =
      PatternGridGeometryCache();

  /// Overview meshes and average colors retained during camera movement.
  final PatternOverviewDensityCache _overviewDensityCache =
      PatternOverviewDensityCache();

  /// Increments whenever inherited font or renderer inputs invalidate glyphs.
  int _glyphRendererGeneration = 0;

  /// Static tile display lists shared by every painter for this viewport.
  final PatternTilePictureCache _tilePictureCache = PatternTilePictureCache();

  /// Compact color tiles reused at every grid-mode zoom level.
  final PatternCellImageCache _cellImageCache = PatternCellImageCache();

  /// Retained settled pictures that may be translated during an active pan.
  final PatternStaticFrameReuse _staticFrameReuse = PatternStaticFrameReuse();

  /// Cooperative warmer for source tiles just beyond the visible viewport.
  final PatternTilePrefetchCoordinator _tilePrefetchCoordinator =
      PatternTilePrefetchCoordinator();

  /// Parsed symbol colors and fill paints shared across viewport painters.
  late PatternSymbolRenderCache _symbolRenderCache;

  /// Whether dependency-driven cache invalidation passed its initial call.
  bool _dependenciesInitialized = false;

  /// Summary blocks containing completion at every overview resolution.
  late Map<int, Set<PatternTileCoordinate>> _completedOverviewCoordinates;

  /// Immutable source-tile index rebuilt only after completed coordinates change.
  late CompletedCellTileIndex _completedCellTileIndex;

  /// Immutable document index queried by transient selected-symbol overlays.
  late SelectedSymbolTileIndex _selectedSymbolTileIndex;

  /// Defensive completed-coordinate snapshot used to detect in-place mutation.
  late Set<GridCoordinate> _indexedCompletedCells;

  /// Summary blocks containing pending completion selections by resolution.
  late Map<int, Set<PatternTileCoordinate>> _pendingOverviewCoordinates;

  /// Coordinates renderer initialize lifecycle work.
  void initialize() {
    _symbolRenderCache = PatternSymbolRenderCache(widget.document);
    _selectedSymbolTileIndex = SelectedSymbolTileIndex(widget.document);
    _replaceCompletedCellIndexes(widget.completedCells);
    _pendingOverviewCoordinates = _indexOverviewCoordinates(
      widget.completionSelection.coordinates,
    );
  }

  /// Coordinates renderer dispose lifecycle work.
  void dispose() {
    _staticFrameReuse.clear();
    _tilePictureCache.dispose();
    _cellImageCache.dispose();
    _tilePrefetchCoordinator.dispose();
    _glyphLayoutCache.dispose();
    _glyphAtlasCache.dispose();
    _gridGeometryCache.dispose();
    _overviewDensityCache.dispose();
  }

  /// Coordinates renderer dependenciesChanged lifecycle work.
  void dependenciesChanged() {
    if (_dependenciesInitialized) {
      _tilePictureCache.clear();
      _staticFrameReuse.clear();
      _glyphLayoutCache.clear();
      _glyphAtlasCache.clear();
      _gridGeometryCache.clear();
      _glyphRendererGeneration++;
      _tilePrefetchCoordinator.invalidate();
    }
    _dependenciesInitialized = true;
  }

  /// Coordinates renderer update lifecycle work.
  void update(PatternViewport oldWidget) {
    if (oldWidget.document != widget.document) {
      _cellImageCache.clear();
      _symbolRenderCache = PatternSymbolRenderCache(widget.document);
      _overviewDensityCache.clear();
      _selectedSymbolTileIndex = SelectedSymbolTileIndex(widget.document);
      _staticFrameReuse.clear();
      _tilePictureCache.clear();
      _glyphAtlasCache.clear();
      _gridGeometryCache.clear();
      _tilePrefetchCoordinator.invalidate();
    } else if (_staticTilePictureSettingsChanged(oldWidget.settings)) {
      // Only static fills and glyph contrast require picture invalidation.
      _staticFrameReuse.clear();
      _tilePictureCache.clear();
      _glyphAtlasCache.clear();
      _tilePrefetchCoordinator.invalidate();
    }
    if (_gridGeometrySettingsChanged(oldWidget.settings)) {
      _gridGeometryCache.clear();
    }
    if (oldWidget.document != widget.document ||
        !_completedCellsMatch(widget.completedCells)) {
      _replaceCompletedCellIndexes(widget.completedCells);
    }
    if (oldWidget.completionSelection != widget.completionSelection) {
      _pendingOverviewCoordinates = _indexOverviewCoordinates(
        widget.completionSelection.coordinates,
      );
    }
  }

  /// Replaces completion-derived indexes from a defensive progress snapshot.
  void _replaceCompletedCellIndexes(Set<GridCoordinate> completedCells) {
    _indexedCompletedCells = Set<GridCoordinate>.unmodifiable(completedCells);
    _completedCellTileIndex = CompletedCellTileIndex(_indexedCompletedCells);
    _completedOverviewCoordinates = _indexOverviewCoordinates(
      _indexedCompletedCells,
    );
  }

  /// Whether [completedCells] matches the snapshot backing completion indexes.
  bool _completedCellsMatch(Set<GridCoordinate> completedCells) =>
      _indexedCompletedCells.length == completedCells.length &&
      _indexedCompletedCells.containsAll(completedCells);

  /// Indexes coordinates into every supported overview resolution in one pass.
  Map<int, Set<PatternTileCoordinate>> _indexOverviewCoordinates(
    Set<GridCoordinate> coordinates,
  ) {
    // Each coordinate contributes to each summary level; retain no caller data.
    final blocks = <int, Set<PatternTileCoordinate>>{
      for (final blockSize in PatternGrid.overviewBlockSizes)
        blockSize: <PatternTileCoordinate>{},
    };
    for (final coordinate in coordinates) {
      for (final blockSize in PatternGrid.overviewBlockSizes) {
        blocks[blockSize]!.add(
          PatternTileCoordinate(
            coordinate.row ~/ blockSize,
            coordinate.column ~/ blockSize,
          ),
        );
      }
    }
    return Map<int, Set<PatternTileCoordinate>>.unmodifiable({
      for (final entry in blocks.entries)
        entry.key: Set<PatternTileCoordinate>.unmodifiable(entry.value),
    });
  }

  /// Whether changed settings alter recorded tile picture output.
  bool _staticTilePictureSettingsChanged(PatternRenderSettings oldSettings) =>
      oldSettings.showCellColor != widget.settings.showCellColor ||
      oldSettings.cellColorOpacity != widget.settings.cellColorOpacity ||
      oldSettings.showSymbols != widget.settings.showSymbols;

  /// Whether changed settings alter cached grid geometry or paint styling.
  bool _gridGeometrySettingsChanged(PatternRenderSettings oldSettings) =>
      oldSettings.showGrid != widget.settings.showGrid ||
      oldSettings.gridColor != widget.settings.gridColor;
}
