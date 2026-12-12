part of '../viewport_pattern_painter.dart';

/// Prepares, records, and replays cached static source tiles.
extension _ViewportPatternPainterTiles on ViewportPatternPainter {
  /// Resolves cached or direct static content for every visible source tile.
  _StaticTileFrame _prepareStaticTileFrame({
    required PatternStaticTileRecorder? recorder,
    Set<PatternTileCoordinate> excludedCoordinates =
        const <PatternTileCoordinate>{},
  }) {
    if (recorder == null || visibleBounds.isEmpty) {
      return const _StaticTileFrame();
    }
    final query = visibleBounds.clampTo(document.grid.dimensions);
    if (query.isEmpty) return const _StaticTileFrame();

    final contents = <_StaticTileContent>[];
    var recordingsStarted = 0;
    final isPanning =
        cameraController?.interactionState ==
        PatternViewportInteractionState.panning;
    final firstTileRow = query.startRow ~/ PatternGrid.tileSize;
    final lastTileRow = (query.endRow - 1) ~/ PatternGrid.tileSize;
    final firstTileColumn = query.startColumn ~/ PatternGrid.tileSize;
    final lastTileColumn = (query.endColumn - 1) ~/ PatternGrid.tileSize;
    for (var tileRow = firstTileRow; tileRow <= lastTileRow; tileRow++) {
      for (
        var tileColumn = firstTileColumn;
        tileColumn <= lastTileColumn;
        tileColumn++
      ) {
        final coordinate = PatternTileCoordinate(tileRow, tileColumn);
        if (excludedCoordinates.contains(coordinate)) continue;
        // Cache hits remain available during panning; only new recordings are
        // limited so a tile boundary cannot monopolize the paint callback.
        final mayRecordSynchronously =
            !isPanning ||
            recordingsStarted < maximumSynchronousTileRecordingsDuringPan;
        final resolution = recorder.resolve(
          coordinate,
          allowRecording: mayRecordSynchronously,
        );
        if (resolution.recordingStarted) recordingsStarted++;
        contents.add(
          _StaticTileContent.resolved(
            coordinate: coordinate,
            recordedCellSize: recorder.recordedCellSize,
            resolution: resolution,
          ),
        );
      }
    }
    return _StaticTileFrame(contents: contents);
  }

  /// Creates the shared normal-paint and prefetch recorder for this painter.
  PatternStaticTileRecorder? createStaticTileRecorder() {
    final cache = tilePictureCache;
    final hasFillLayer =
        settings.showCellColor &&
        renderLod != RenderLod.overview &&
        !(renderLod == RenderLod.grid &&
            cellImageCache != null &&
            cameraController != null);
    final hasGlyphLayer = settings.showSymbols && renderLod == RenderLod.detail;
    if (cache == null || (!hasFillLayer && !hasGlyphLayer)) return null;
    return PatternStaticTileRecorder(
      document: document,
      cache: cache,
      renderLod: renderLod,
      cellSizeBucket: PatternTilePictureCache.quantizeCellSize(camera.cellSize),
      style: PatternTilePictureStyle(
        showCellColor: settings.showCellColor,
        cellColorOpacity: settings.cellColorOpacity,
        showSymbols: settings.showSymbols,
        surfaceColor: surfaceColor,
      ),
      recordPictures: _recordStaticTilePictures,
    );
  }

  /// Records tile-local base and foreground pictures at one scale bucket.
  PatternTilePictures _recordStaticTilePictures({
    required PatternTileCoordinate coordinate,
    required double recordedCellSize,
    required List<StitchCell> cells,
  }) {
    ui.Picture? fillPicture;
    var hasFills = false;
    if (settings.showCellColor) {
      final recorder = ui.PictureRecorder();
      final recordingCanvas = Canvas(recorder);
      hasFills = _paintCellFillsForCells(
        recordingCanvas,
        cells,
        (cell) => _tileLocalCellRect(cell, coordinate, recordedCellSize),
      );
      final recordedPicture = recorder.endRecording();
      if (!hasFills) {
        recordedPicture.dispose();
      } else {
        fillPicture = recordedPicture;
      }
    }

    ui.Picture? glyphPicture;
    var glyphCount = 0;
    if (settings.showSymbols && renderLod == RenderLod.detail) {
      final recorder = ui.PictureRecorder();
      final recordingCanvas = Canvas(recorder);
      glyphCount = _paintGlyphsForCells(
        recordingCanvas,
        cells,
        (cell) => _tileLocalCellRect(cell, coordinate, recordedCellSize),
        recordedCellSize,
      );
      final recordedPicture = recorder.endRecording();
      if (glyphCount == 0) {
        recordedPicture.dispose();
      } else {
        glyphPicture = recordedPicture;
      }
    }

    final estimatedByteSize =
        128 +
        (fillPicture?.approximateBytesUsed ?? 0) +
        (glyphPicture?.approximateBytesUsed ?? 0);
    return PatternTilePictures(
      fillPicture: fillPicture,
      glyphPicture: glyphPicture,
      estimatedByteSize: estimatedByteSize,
    );
  }

  /// Calculates a cell rectangle relative to its recorded tile origin.
  Rect _tileLocalCellRect(
    StitchCell cell,
    PatternTileCoordinate coordinate,
    double cellSize,
  ) => Rect.fromLTWH(
    (cell.coordinate.column - coordinate.column * PatternGrid.tileSize) *
        cellSize,
    (cell.coordinate.row - coordinate.row * PatternGrid.tileSize) * cellSize,
    cellSize,
    cellSize,
  );

  /// Replays one tile-local picture at the camera's exact scale and origin.
  void _drawTilePicture(
    Canvas canvas,
    ui.Picture picture,
    PatternTileCoordinate coordinate,
    double recordedCellSize,
  ) {
    canvas.save();
    canvas.translate(
      camera.origin.dx +
          coordinate.column * PatternGrid.tileSize * camera.cellSize,
      camera.origin.dy +
          coordinate.row * PatternGrid.tileSize * camera.cellSize,
    );
    final scale = camera.cellSize / recordedCellSize;
    canvas.scale(scale, scale);
    canvas.drawPicture(picture);
    canvas.restore();
  }
}

/// Static tile content resolved for one painter invocation.
class _StaticTileFrame {
  /// Creates a frame from cached, ephemeral, or direct tile content.
  const _StaticTileFrame({this.contents = const <_StaticTileContent>[]});

  /// Visible tile content retained for the duration of this paint frame.
  final List<_StaticTileContent> contents;

  /// Coordinates represented by this frame's ordinary static-tile content.
  Iterable<PatternTileCoordinate> get coordinates =>
      contents.map((content) => content.coordinate);

  /// Paints cached or direct thread-color fills below dynamic overlays.
  void paintFills(Canvas canvas, ViewportPatternPainter painter) {
    if (!painter.settings.showCellColor ||
        painter.renderLod == RenderLod.overview) {
      return;
    }
    for (final content in contents) {
      final pictures = content.pictures;
      if (pictures != null) {
        final picture = pictures.fillPicture;
        if (picture != null) {
          painter._drawTilePicture(
            canvas,
            picture,
            content.coordinate,
            content.recordedCellSize,
          );
        }
        continue;
      }
      painter._paintCellFillsForCells(
        canvas,
        content.cells!,
        painter._cellRect,
      );
    }
  }

  /// Paints cached or direct glyphs above dynamic overlays.
  void paintGlyphs(Canvas canvas, ViewportPatternPainter painter) {
    if (!painter.settings.showSymbols ||
        painter.renderLod != RenderLod.detail) {
      return;
    }
    for (final content in contents) {
      final pictures = content.pictures;
      if (pictures != null) {
        final picture = pictures.glyphPicture;
        if (picture != null) {
          painter._drawTilePicture(
            canvas,
            picture,
            content.coordinate,
            content.recordedCellSize,
          );
        }
        continue;
      }
      painter._paintGlyphsForCells(
        canvas,
        content.cells!,
        painter._cellRect,
        painter.camera.cellSize,
      );
    }
  }

  /// Releases frame leases and ephemeral pictures after both layers paint.
  void release() {
    for (final content in contents) {
      content.release();
    }
  }
}

/// One visible tile represented by a lease, ephemeral pictures, or cells.
class _StaticTileContent {
  /// Creates tile content whose resolution owns every native resource.
  const _StaticTileContent.resolved({
    required this.coordinate,
    required this.recordedCellSize,
    required this.resolution,
  });

  /// Source tile coordinate used to place tile-local pictures.
  final PatternTileCoordinate coordinate;

  /// Quantized logical cell size used while recording tile-local pictures.
  final double recordedCellSize;

  /// Result supplying cached pictures, temporary pictures, or source cells.
  final PatternStaticTileResolution resolution;

  /// Source cells used when cache writes are suspended during interaction.
  List<StitchCell>? get cells => resolution.cells;

  /// Recorded pictures represented by this content, if any.
  PatternTilePictures? get pictures => resolution.pictures;

  /// Releases retained or ephemeral native resources after painting.
  void release() {
    resolution.release();
  }
}
