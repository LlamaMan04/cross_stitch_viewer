import 'dart:math' as math;

import '../../../domain/pattern_grid.dart';

/// Automatic detail level selected from the current on-screen cell size.
enum RenderLod {
  /// Tile summaries, major rules, and borders replace microscopic cell detail.
  overview,

  /// Individual cells and rules remain visible while glyphs are suppressed.
  grid,

  /// Every configured cell layer and legible glyph is rendered.
  detail,
}

/// Selects the closest overview block size in projected screen space.
int resolveOverviewBlockSize({required double cellSize}) {
  assert(cellSize.isFinite && cellSize > 0);
  final sizes = PatternGrid.overviewBlockSizes;
  final desired = 6 / cellSize;
  for (var index = 0; index < sizes.length - 1; index++) {
    if (desired < math.sqrt(sizes[index] * sizes[index + 1])) {
      return sizes[index];
    }
  }
  return sizes.last;
}

/// Resolves renderer detail with hysteresis around 5.5 and twelve pixels.
RenderLod resolveRenderLod({required double cellSize, RenderLod? previous}) {
  assert(cellSize.isFinite && cellSize > 0);
  if (previous == null) {
    if (cellSize < 5.5) return RenderLod.overview;
    if (cellSize < 12) return RenderLod.grid;
    return RenderLod.detail;
  }
  if (cellSize < 5.25) return RenderLod.overview;
  if (cellSize >= 12.25) return RenderLod.detail;
  return switch (previous) {
    RenderLod.overview when cellSize < 5.75 => RenderLod.overview,
    RenderLod.detail when cellSize >= 11.75 => RenderLod.detail,
    RenderLod.overview || RenderLod.grid || RenderLod.detail => RenderLod.grid,
  };
}
