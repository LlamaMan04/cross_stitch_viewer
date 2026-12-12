part of '../viewport_pattern_painter.dart';

/// Paints the document background and visible grid rules.
extension _ViewportPatternPainterGrid on ViewportPatternPainter {
  /// Paints the document rectangle without iterating through empty cells.
  void _paintDocumentBackground(Canvas canvas) {
    // One rectangle represents both populated and empty document cells.
    final dimensions = document.grid.dimensions;
    final documentRect = Rect.fromLTWH(
      camera.origin.dx,
      camera.origin.dy,
      dimensions.columns * camera.cellSize,
      dimensions.rows * camera.cellSize,
    );
    canvas.drawRect(documentRect, Paint()..color = surfaceColor);
  }

  /// Paints only visible minor, ten-cell, and document-edge rules.
  void _paintGrid(Canvas canvas) {
    if (visibleBounds.isEmpty) return;
    final dimensions = document.grid.dimensions;
    final alignedBounds = _tileAlignedGridBounds(visibleBounds, dimensions);
    final cellSizeBucket = PatternScaleBucket.quantize(camera.cellSize);
    final cacheKey = PatternGridGeometryKey(
      bounds: alignedBounds,
      dimensions: dimensions,
      cellSizeBucket: cellSizeBucket,
      gridColor: _gridColor,
      renderLod: renderLod,
    );
    final cache = gridGeometryCache;
    final cachedGeometry = cache?.acquire(cacheKey);
    final geometry =
        cachedGeometry ??
        _recordGridGeometry(
          bounds: alignedBounds,
          dimensions: dimensions,
          recordedCellSize: PatternScaleBucket.representativeSize(
            cellSizeBucket,
          ),
        );
    if (cachedGeometry == null) cache?.put(cacheKey, geometry);
    final scale = camera.cellSize / geometry.recordedCellSize;
    _configureGridPaints(scale);
    canvas.save();
    canvas.translate(camera.origin.dx, camera.origin.dy);
    final retained = cache?.pictureFor(cacheKey, camera.cellSize);
    if (retained != null) {
      canvas.drawPicture(retained);
    } else if (cache != null) {
      // Record document-local rules so camera translation can reuse them.
      final recorder = ui.PictureRecorder();
      final recordingCanvas = Canvas(recorder)..scale(scale, scale);
      _drawGridGeometry(recordingCanvas, geometry);
      final picture = recorder.endRecording();
      cache.retainPicture(cacheKey, camera.cellSize, picture);
      canvas.drawPicture(picture);
    } else {
      canvas.scale(scale, scale);
      _drawGridGeometry(canvas, geometry);
    }
    canvas.restore();
  }

  /// Draws each rule class with its corresponding screen-space width.
  void _drawGridGeometry(Canvas canvas, PatternGridGeometry geometry) {
    if (geometry.minorRuleCount > 0) {
      canvas.drawPath(geometry.minorPath, _minorGridPaint);
    }
    if (geometry.majorRuleCount > 0) {
      canvas.drawPath(geometry.majorPath, _majorGridPaint);
    }
    if (geometry.outsideRuleCount > 0) {
      canvas.drawPath(geometry.outsidePath, _outsideGridPaint);
    }
  }

  /// Configures unscaled path stroke widths for the current canvas transform.
  void _configureGridPaints(double geometryScale) {
    _minorGridPaint.strokeWidth =
        math.min(1.0, camera.cellSize * 0.18) / geometryScale;
    _majorGridPaint.strokeWidth =
        math.min(2.0, camera.cellSize * 0.3) / geometryScale;
    _outsideGridPaint.strokeWidth =
        math.min(2.25, camera.cellSize * 0.38) / geometryScale;
  }

  /// Expands [bounds] to source-tile boundaries without exceeding [dimensions].
  GridBounds _tileAlignedGridBounds(
    GridBounds bounds,
    PatternDimensions dimensions,
  ) {
    final tileSize = PatternGrid.tileSize;
    final startRow = (bounds.startRow ~/ tileSize) * tileSize;
    final startColumn = (bounds.startColumn ~/ tileSize) * tileSize;
    final endRow = math.min(
      dimensions.rows,
      ((bounds.endRow + tileSize - 1) ~/ tileSize) * tileSize,
    );
    final endColumn = math.min(
      dimensions.columns,
      ((bounds.endColumn + tileSize - 1) ~/ tileSize) * tileSize,
    );
    return GridBounds(
      startRow: startRow,
      endRow: endRow,
      startColumn: startColumn,
      endColumn: endColumn,
    );
  }

  /// Records tile-aligned grid paths in document-local coordinates.
  PatternGridGeometry _recordGridGeometry({
    required GridBounds bounds,
    required PatternDimensions dimensions,
    required double recordedCellSize,
  }) {
    // Tile-aligned endpoints allow camera translation without path rebuilding.
    final left = bounds.startColumn * recordedCellSize;
    final right = bounds.endColumn * recordedCellSize;
    final top = bounds.startRow * recordedCellSize;
    final bottom = bounds.endRow * recordedCellSize;
    final minorPath = Path();
    final majorPath = Path();
    final outsidePath = Path();
    var minorCount = 0;
    var majorCount = 0;
    var outsideCount = 0;

    final overview = renderLod == RenderLod.overview;
    for (final row in _ruleCoordinates(
      bounds.startRow,
      bounds.endRow,
      overview,
      dimensions.rows,
    )) {
      final y = row * recordedCellSize;
      final path = _rulePath(
        coordinate: row,
        documentExtent: dimensions.rows,
        minorPath: minorPath,
        majorPath: majorPath,
        outsidePath: outsidePath,
      );
      path
        ..moveTo(left, y)
        ..lineTo(right, y);
      if (identical(path, outsidePath)) {
        outsideCount++;
      } else if (identical(path, majorPath)) {
        majorCount++;
      } else {
        minorCount++;
      }
    }
    for (final column in _ruleCoordinates(
      bounds.startColumn,
      bounds.endColumn,
      overview,
      dimensions.columns,
    )) {
      final x = column * recordedCellSize;
      final path = _rulePath(
        coordinate: column,
        documentExtent: dimensions.columns,
        minorPath: minorPath,
        majorPath: majorPath,
        outsidePath: outsidePath,
      );
      path
        ..moveTo(x, top)
        ..lineTo(x, bottom);
      if (identical(path, outsidePath)) {
        outsideCount++;
      } else if (identical(path, majorPath)) {
        majorCount++;
      } else {
        minorCount++;
      }
    }
    return PatternGridGeometry(
      minorPath: minorPath,
      majorPath: majorPath,
      outsidePath: outsidePath,
      minorRuleCount: minorCount,
      majorRuleCount: majorCount,
      outsideRuleCount: outsideCount,
      recordedCellSize: recordedCellSize,
    );
  }

  /// Yields every visible rule or only ten-cell rules in overview mode.
  Iterable<int> _ruleCoordinates(
    int start,
    int end,
    bool majorOnly,
    int documentExtent,
  ) sync* {
    if (!majorOnly) {
      for (var coordinate = start; coordinate <= end; coordinate++) {
        yield coordinate;
      }
      return;
    }
    final firstMajor = ((start + 9) ~/ 10) * 10;
    for (var coordinate = firstMajor; coordinate <= end; coordinate += 10) {
      yield coordinate;
    }
    if (documentExtent >= start &&
        documentExtent <= end &&
        documentExtent % 10 != 0) {
      yield documentExtent;
    }
  }

  /// Selects the batched path for a rule at [coordinate].
  Path _rulePath({
    required int coordinate,
    required int documentExtent,
    required Path minorPath,
    required Path majorPath,
    required Path outsidePath,
  }) {
    final isOutside = coordinate == 0 || coordinate == documentExtent;
    final isMajor = coordinate % 10 == 0;
    if (isOutside) return outsidePath;
    if (isMajor) return majorPath;
    return minorPath;
  }
}
