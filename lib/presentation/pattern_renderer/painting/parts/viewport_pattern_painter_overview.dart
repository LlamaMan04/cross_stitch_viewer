part of '../viewport_pattern_painter.dart';

/// Paints summary-density layers used at overview zoom levels.
extension _ViewportPatternPainterOverview on ViewportPatternPainter {
  /// Paints density plus dynamic tile accents without enumerating tile cells.
  void _paintOverviewTiles(Canvas canvas) {
    final levels = resolveOverviewRenderLevels(cellSize: camera.cellSize);
    final fineSummaries = List<PatternTileSummary>.unmodifiable(
      document.grid.overviewSummariesIntersecting(
        visibleBounds,
        levels.fineBlockSize,
      ),
    );
    final coarseSummaries = levels.blendsLevels
        ? List<PatternTileSummary>.unmodifiable(
            document.grid.overviewSummariesIntersecting(
              visibleBounds,
              levels.coarseBlockSize,
            ),
          )
        : fineSummaries;
    _paintOverviewDensityLayer(
      canvas,
      levels.fineBlockSize,
      1 - levels.coarseWeight,
    );
    if (levels.blendsLevels) {
      _paintOverviewDensityLayer(
        canvas,
        levels.coarseBlockSize,
        levels.coarseWeight,
      );
    }
    _paintOverviewAccents(
      canvas,
      fineSummaries,
      levels.fineBlockSize,
      1 - levels.coarseWeight,
    );
    if (levels.blendsLevels) {
      _paintOverviewAccents(
        canvas,
        coarseSummaries,
        levels.coarseBlockSize,
        levels.coarseWeight,
      );
    }
  }

  /// Paints one summary resolution with the supplied cross-fade [opacity].
  void _paintOverviewDensityLayer(
    Canvas canvas,
    int blockSize,
    double opacity,
  ) {
    if (opacity <= 0) return;
    final bounds = visibleBounds;
    if (bounds.isEmpty) return;
    final chunkExtent = blockSize * PatternOverviewDensityCache.chunkSize;
    canvas.save();
    canvas.translate(camera.origin.dx, camera.origin.dy);
    canvas.scale(camera.cellSize);
    // Match the complete summary blocks selected by the visible-bounds query.
    canvas.clipRect(
      Rect.fromLTRB(
        (bounds.startColumn ~/ blockSize * blockSize).toDouble(),
        (bounds.startRow ~/ blockSize * blockSize).toDouble(),
        (((bounds.endColumn - 1) ~/ blockSize + 1) * blockSize).toDouble(),
        (((bounds.endRow - 1) ~/ blockSize + 1) * blockSize).toDouble(),
      ),
    );
    for (
      var row = bounds.startRow ~/ chunkExtent;
      row <= (bounds.endRow - 1) ~/ chunkExtent;
      row++
    ) {
      for (
        var column = bounds.startColumn ~/ chunkExtent;
        column <= (bounds.endColumn - 1) ~/ chunkExtent;
        column++
      ) {
        final mesh = overviewDensityCache.meshFor(
          grid: document.grid,
          symbols: symbolRenderCache,
          blockSize: blockSize,
          chunkRow: row,
          chunkColumn: column,
          showCellColor: settings.showCellColor,
          opacity: opacity,
          cellColorOpacity: settings.cellColorOpacity,
          gridColor: _gridColor,
        );
        if (mesh != null) {
          canvas.drawVertices(
            mesh,
            ui.BlendMode.srcOver,
            _overviewDensityPaint,
          );
        }
      }
    }
    canvas.restore();
  }

  /// Paints dynamic completion and pending-selection accents at one summary level.
  void _paintOverviewAccents(
    Canvas canvas,
    Iterable<PatternTileSummary> summaries,
    int blockSize,
    double opacity,
  ) {
    if (opacity <= 0) return;
    final pendingPaint = Paint()
      ..color = completionSelectionColor.withValues(alpha: 0.4 * opacity);
    final completedPaint = Paint()
      ..color = _completedOverlayColor.withValues(
        alpha: settings.completedCellOpacity * 0.45 * opacity,
      );
    final completedCoordinates =
        completedOverviewCoordinates[blockSize] ??
        const <PatternTileCoordinate>{};
    final pendingCoordinates =
        pendingOverviewCoordinates?[blockSize] ??
        completionSelection
            .map(
              (coordinate) => PatternTileCoordinate(
                coordinate.row ~/ blockSize,
                coordinate.column ~/ blockSize,
              ),
            )
            .toSet();
    final completedPath = Path();
    final pendingPath = Path();
    var hasCompletedTiles = false;
    var hasPendingTiles = false;
    for (final summary in summaries) {
      final tileRect = _tileRect(summary);
      if (settings.showCompletedCellOverlay &&
          completedCoordinates.contains(summary.coordinate)) {
        completedPath.addRect(tileRect);
        hasCompletedTiles = true;
      }
      if (pendingCoordinates.contains(summary.coordinate)) {
        pendingPath.addRect(tileRect);
        hasPendingTiles = true;
      }
    }
    if (hasCompletedTiles) {
      canvas.drawPath(completedPath, completedPaint);
    }
    if (hasPendingTiles) {
      canvas.drawPath(pendingPath, pendingPaint);
    }
  }

  /// Calculates the full screen-space rectangle occupied by one summary.
  Rect _tileRect(PatternTileSummary summary) {
    final blockSize = summary.blockSize;
    final coordinate = summary.coordinate;
    final startRow = coordinate.row * blockSize;
    final startColumn = coordinate.column * blockSize;
    final endRow = math.min(
      startRow + blockSize,
      document.grid.dimensions.rows,
    );
    final endColumn = math.min(
      startColumn + blockSize,
      document.grid.dimensions.columns,
    );
    return Rect.fromLTWH(
      camera.origin.dx + startColumn * camera.cellSize,
      camera.origin.dy + startRow * camera.cellSize,
      (endColumn - startColumn) * camera.cellSize,
      (endRow - startRow) * camera.cellSize,
    );
  }
}
