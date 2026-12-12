import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../domain/pattern_grid.dart';
import 'pattern_symbol_render_cache.dart';

/// Retains bounded, pattern-space density meshes and immutable summary colors.
class PatternOverviewDensityCache {
  /// Number of summary blocks per side of a reusable mesh.
  static const int chunkSize = 16;

  /// Maximum number of retained meshes and summary colors, respectively.
  static const int _meshLimit = 512;
  static const int _colorLimit = 32768;

  /// Recently used meshes, including empty chunks.
  final _meshes = <(int, int, int, bool, double, double, int), ui.Vertices?>{};

  /// Recently used weighted colors, including summaries without known colors.
  final _colors = <PatternTileSummary, Color?>{};

  /// Inputs that define the identity of cached summaries and their palette.
  PatternGrid? _grid;
  PatternSymbolRenderCache? _symbols;

  /// Gets or builds a chunk in grid coordinates, independent of camera origin.
  ui.Vertices? meshFor({
    required PatternGrid grid,
    required PatternSymbolRenderCache symbols,
    required int blockSize,
    required int chunkRow,
    required int chunkColumn,
    required bool showCellColor,
    required double opacity,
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
      opacity,
      cellColorOpacity,
      gridColor.toARGB32(),
    );
    if (_meshes.containsKey(key)) {
      final mesh = _meshes.remove(key);
      _meshes[key] = mesh;
      return mesh;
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
    final positions = <Offset>[];
    final colors = <Color>[];
    for (final summary in grid.overviewSummariesIntersecting(
      bounds,
      blockSize,
    )) {
      final row = summary.coordinate.row * blockSize;
      final column = summary.coordinate.column * blockSize;
      final rows = math.min(blockSize, grid.dimensions.rows - row);
      final columns = math.min(blockSize, grid.dimensions.columns - column);
      final density = summary.populatedCellCount / (rows * columns);
      final average = showCellColor ? _averageFor(summary, symbols) : null;
      final color = average != null
          ? average.withValues(alpha: opacity * cellColorOpacity * density)
          : gridColor.withValues(alpha: 0.18 * opacity * density);
      final rect = Rect.fromLTWH(
        column.toDouble(),
        row.toDouble(),
        columns.toDouble(),
        rows.toDouble(),
      );
      positions.addAll([
        rect.topLeft,
        rect.topRight,
        rect.bottomRight,
        rect.topLeft,
        rect.bottomRight,
        rect.bottomLeft,
      ]);
      colors.addAll(List<Color>.filled(6, color));
    }
    final mesh = positions.isEmpty
        ? null
        : ui.Vertices(ui.VertexMode.triangles, positions, colors: colors);
    _meshes[key] = mesh;
    if (_meshes.length > _meshLimit) {
      _meshes.remove(_meshes.keys.first)?.dispose();
    }
    return mesh;
  }

  /// Resolves each immutable summary color at most once while it is retained.
  Color? _averageFor(
    PatternTileSummary summary,
    PatternSymbolRenderCache symbols,
  ) {
    if (_colors.containsKey(summary)) {
      final color = _colors.remove(summary);
      _colors[summary] = color;
      return color;
    }
    final color = symbols.weightedAverageColorFor(summary.symbolCounts);
    _colors[summary] = color;
    if (_colors.length > _colorLimit) _colors.remove(_colors.keys.first);
    return color;
  }

  /// Releases native meshes and drops document-specific cached data.
  void clear() {
    for (final mesh in _meshes.values) {
      mesh?.dispose();
    }
    _meshes.clear();
    _colors.clear();
    _grid = null;
    _symbols = null;
  }

  /// Releases resources when the owning viewport is removed.
  void dispose() => clear();
}
