part of '../viewport_pattern_painter.dart';

/// Paints dynamic selections, progress, regions, and backstitches.
extension _ViewportPatternPainterOverlays on ViewportPatternPainter {
  /// Creates the shared stroke configuration for backstitch lines.
  Paint _backstitchPaint() => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = backstitchStrokeWidth
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  /// Paints beneath selected lines so their normal thread color stays visible.
  Paint _backstitchSelectionPaint() => Paint()
    ..color = colorFromCanonicalRgb(settings.selectionHighlightColor.colorHex)
    ..style = PaintingStyle.stroke
    ..strokeWidth = backstitchStrokeWidth + 4
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  /// Paints viewport-relevant lines above grid and region outlines.
  void _paintBackstitches(Canvas canvas) {
    final lines = visibleBackstitches;
    if (lines.isEmpty) return;
    final selectedThreadId = selection.hasBackstitchSelection
        ? selection.threadId
        : null;
    if (selectedThreadId != null) {
      final highlightPaint = _backstitchSelectionPaint();
      for (final line in lines) {
        if (line.threadId != selectedThreadId) continue;
        final segment = line.segment;
        canvas.drawLine(
          camera.gridToScreen(
            row: segment.start.row,
            column: segment.start.column,
          ),
          camera.gridToScreen(row: segment.end.row, column: segment.end.column),
          highlightPaint,
        );
      }
    }
    final paint = _backstitchPaint();
    for (final line in lines) {
      final segment = line.segment;
      paint.color = settings.showCellColor ? line.threadColor : Colors.black;
      canvas.drawLine(
        camera.gridToScreen(
          row: segment.start.row,
          column: segment.start.column,
        ),
        camera.gridToScreen(row: segment.end.row, column: segment.end.column),
        paint,
      );
    }
  }

  /// Paints a high-contrast theme-color overlay on selected exact cells.
  void _paintCompletionSelection(Canvas canvas) {
    if (completionSelection.isEmpty || renderLod == RenderLod.overview) {
      return;
    }
    // One path keeps an additive completion drag from issuing one call per cell.
    final overlayPaint = Paint()..color = completionSelectionOverlayColor;
    final selectionPath = Path();
    var count = 0;
    for (final coordinate in completionSelection) {
      if (!visibleBounds.contains(coordinate)) continue;
      final cell = document.grid.cellAt(coordinate);
      if (cell == null) continue;
      selectionPath.addRect(_cellRect(cell));
      count++;
    }
    if (count == 0) return;
    canvas.drawPath(selectionPath, overlayPaint);
  }

  /// Paints a translucent accent and outline across selected visible cells.
  void _paintSelectedSymbol(Canvas canvas) {
    if (!selection.hasSelection || renderLod == RenderLod.overview) {
      return;
    }
    final highlightColor = colorFromCanonicalRgb(
      settings.selectionHighlightColor.colorHex,
    );
    final fillPaint = Paint()..color = highlightColor.withValues(alpha: 0.22);
    final outlinePaint = Paint()
      ..color = highlightColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.min(2, camera.cellSize * 0.16);
    // Fill and outline remain separate to preserve their distinct paint state.
    final fillPath = Path();
    final outlinePath = Path();
    var count = 0;
    for (final cell in selectedVisibleCells) {
      final cellRect = _cellRect(cell);
      fillPath.addRect(cellRect);
      outlinePath.addRect(cellRect.deflate(outlinePaint.strokeWidth / 2));
      count++;
    }
    if (count == 0) return;
    canvas.drawPath(fillPath, fillPaint);
    canvas.drawPath(outlinePath, outlinePaint);
  }

  /// Paints the configured neutral overlay on completed visible cells.
  void _paintCompletedCells(Canvas canvas) {
    if (completedCellTileIndex.isEmpty || renderLod == RenderLod.overview) {
      return;
    }
    final completedPath = Path();
    var count = 0;
    for (final cell in completedVisibleCells) {
      completedPath.addRect(_cellRect(cell));
      count++;
    }
    if (count > 0) {
      canvas.drawPath(completedPath, _completedOverlayPaint);
    }
  }

  /// Paints outlines for source regions intersecting the visible grid range.
  void _paintRegions(Canvas canvas) {
    final paint = Paint()
      ..color = regionColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final region in document.regionsIntersecting(visibleBounds)) {
      final regionRect = Rect.fromLTWH(
        camera.origin.dx + region.origin.column * camera.cellSize,
        camera.origin.dy + region.origin.row * camera.cellSize,
        region.columns * camera.cellSize,
        region.rows * camera.cellSize,
      );
      canvas.drawRect(regionRect, paint);
    }
  }
}
