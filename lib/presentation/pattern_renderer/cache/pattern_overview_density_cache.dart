import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../domain/pattern_grid.dart';
import 'pattern_symbol_render_cache.dart';

/// A raster tile and its populated summaries shared by density and accents.
class OverviewTile {
  /// Creates a cached tile.
  OverviewTile(this.image, this.summaries);

  /// Rasterized summary colors.
  final ui.Image image;

  /// Populated blocks in this tile.
  final List<PatternTileSummary> summaries;
}

/// Owns a bounded cache of overview images.
class PatternOverviewDensityCache {
  /// Number of summary blocks along a tile edge.
  static const int chunkSize = 16;

  /// Cached images ordered by use.
  final _tiles = <(int, int, int, bool, double, int), OverviewTile>{};

  /// Identity of the source grid.
  PatternGrid? _grid;

  /// Identity of the palette.
  PatternSymbolRenderCache? _symbols;

  /// Returns the cached raster tile, creating it from summaries on a miss.
  OverviewTile tileFor({
    required PatternGrid grid,
    required PatternSymbolRenderCache symbols,
    required int blockSize,
    required int chunkRow,
    required int chunkColumn,
    required bool showCellColor,
    required double cellColorOpacity,
    required Color gridColor,
  }) {
    if (!identical(_grid, grid) || !identical(_symbols, symbols)) {
      clear();
      _grid = grid;
      _symbols = symbols;
    }
    final key = (
      blockSize,
      chunkRow,
      chunkColumn,
      showCellColor,
      cellColorOpacity,
      gridColor.toARGB32(),
    );
    final cached = _tiles.remove(key);
    if (cached != null) {
      _tiles[key] = cached;
      return cached;
    }
    final startRow = chunkRow * chunkSize * blockSize;
    final startColumn = chunkColumn * chunkSize * blockSize;
    final bounds = GridBounds(
      startRow: startRow,
      endRow: math.min(startRow + chunkSize * blockSize, grid.dimensions.rows),
      startColumn: startColumn,
      endColumn: math.min(
        startColumn + chunkSize * blockSize,
        grid.dimensions.columns,
      ),
    );
    final summaries = List<PatternTileSummary>.unmodifiable(
      grid.overviewSummariesIntersecting(bounds, blockSize),
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    for (final summary in summaries) {
      final row = summary.coordinate.row * blockSize;
      final column = summary.coordinate.column * blockSize;
      final rows = math.min(blockSize, grid.dimensions.rows - row);
      final columns = math.min(blockSize, grid.dimensions.columns - column);
      final density = summary.populatedCellCount / (rows * columns);
      final average = showCellColor
          ? symbols.weightedAverageColorFor(summary.symbolCounts)
          : null;
      final color = average != null
          ? average.withValues(alpha: cellColorOpacity * density)
          : gridColor.withValues(alpha: 0.18 * density);
      canvas.drawRect(
        Rect.fromLTWH(
          (column - startColumn) / blockSize,
          (row - startRow) / blockSize,
          columns / blockSize,
          rows / blockSize,
        ),
        Paint()..color = color,
      );
    }
    final picture = recorder.endRecording();
    final image = picture.toImageSync(chunkSize, chunkSize);
    picture.dispose();
    final tile = OverviewTile(image, summaries);
    _tiles[key] = tile;
    if (_tiles.length > 512) {
      _tiles.remove(_tiles.keys.first)!.image.dispose();
    }
    return tile;
  }

  /// Releases cached images.
  void clear() {
    for (final tile in _tiles.values) {
      tile.image.dispose();
    }
    _tiles.clear();
    _grid = null;
    _symbols = null;
  }

  /// Releases resources.
  void dispose() => clear();
}
