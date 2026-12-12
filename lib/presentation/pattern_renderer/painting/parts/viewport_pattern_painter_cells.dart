part of '../viewport_pattern_painter.dart';

/// Paints populated cell fills and symbol glyphs for the viewport painter.
extension _ViewportPatternPainterCells on ViewportPatternPainter {
  /// Paints configured thread-color fills for visible populated cells.
  bool _paintCellFills(Canvas canvas) {
    if (!settings.showCellColor || renderLod == RenderLod.overview) {
      return false;
    }
    return _paintCellFillsForCells(canvas, _visibleCells, _cellRect);
  }

  /// Batches thread-color fills for [cells] using caller-supplied rectangles.
  bool _paintCellFillsForCells(
    Canvas canvas,
    Iterable<StitchCell> cells,
    Rect Function(StitchCell cell) rectForCell,
  ) {
    final batches = <int, _CellFillBatch>{};
    for (final cell in cells) {
      final fillPaint = symbolRenderCache.fillPaintFor(
        cell.symbolId,
        settings.cellColorOpacity,
      );
      if (fillPaint == null) continue;
      final colorKey = fillPaint.color.toARGB32();
      final batch = batches.putIfAbsent(
        colorKey,
        () => _CellFillBatch(fillPaint),
      );
      batch.path.addRect(rectForCell(cell));
    }
    for (final batch in batches.values) {
      canvas.drawPath(batch.path, batch.paint);
    }
    return batches.isNotEmpty;
  }

  /// Paints glyphs after dynamic overlays so symbols remain legible.
  int _paintGlyphs(Canvas canvas) {
    if (!settings.showSymbols || renderLod != RenderLod.detail) return 0;
    return _paintGlyphsForCells(
      canvas,
      _visibleCells,
      _cellRect,
      camera.cellSize,
    );
  }

  /// Paints immutable glyphs for [cells] at the supplied recording scale.
  int _paintGlyphsForCells(
    Canvas canvas,
    Iterable<StitchCell> cells,
    Rect Function(StitchCell cell) rectForCell,
    double cellSize,
  ) {
    final appearances = <String, ({String glyph, Color foreground})?>{};
    final fontSize = (cellSize * 0.58).clamp(12.0, 32.0);
    final bucket = PatternScaleBucket.quantize(fontSize);
    // Build one image from the document appearances so tiles share a texture.
    final atlas = glyphAtlasCache?.atlasFor(
      fontBucket: bucket,
      pixelRatio: devicePixelRatio,
      appearances: document.symbols.map((symbol) {
        final metadata = symbolRenderCache.metadataFor(symbol.id)!;
        return (
          glyph: symbol.displayGlyph,
          foreground: _staticCellBackground(metadata).computeLuminance() > 0.45
              ? Colors.black87
              : Colors.white,
        );
      }),
      layouts: glyphLayoutCache,
    );
    final transforms = <RSTransform>[];
    final sources = <Rect>[];
    var count = 0;
    for (final cell in cells) {
      final appearance = appearances.putIfAbsent(cell.symbolId, () {
        final metadata = symbolRenderCache.metadataFor(cell.symbolId);
        if (metadata == null) return null;
        final background = _staticCellBackground(metadata);
        return (
          glyph: metadata.symbol.displayGlyph,
          foreground: background.computeLuminance() > 0.45
              ? Colors.black87
              : Colors.white,
        );
      });
      if (appearance == null) continue;
      final rect = rectForCell(cell);
      final atlasGlyph = atlas?.glyphs[appearance];
      if (atlas != null && atlasGlyph != null) {
        final scale = 1 / atlas.pixelRatio;
        transforms.add(
          RSTransform.fromComponents(
            rotation: 0,
            scale: scale,
            anchorX: 0,
            anchorY: 0,
            translateX:
                rect.center.dx - atlasGlyph.width / 2 - atlasGlyph.padding,
            translateY:
                rect.center.dy - atlasGlyph.height / 2 - atlasGlyph.padding,
          ),
        );
        sources.add(atlasGlyph.source);
        count++;
        continue;
      }
      _paintGlyphLayout(
        canvas,
        rect,
        appearance.glyph,
        appearance.foreground,
        fontSize,
      );
      count++;
    }
    if (atlas != null && sources.isNotEmpty) {
      canvas.drawAtlas(
        atlas.image,
        transforms,
        sources,
        null,
        null,
        null,
        Paint()..filterQuality = FilterQuality.low,
      );
    }
    return count;
  }

  /// Resolves the immutable background used for cached glyph contrast.
  Color _staticCellBackground(PatternSymbolRenderMetadata metadata) {
    var background = surfaceColor;
    if (settings.showCellColor) {
      background = Color.alphaBlend(
        metadata.threadColor.withValues(alpha: settings.cellColorOpacity),
        background,
      );
    }
    return background;
  }

  /// Calculates one cell's screen-space rectangle.
  Rect _cellRect(StitchCell cell) => Rect.fromLTWH(
    camera.origin.dx + cell.coordinate.column * camera.cellSize,
    camera.origin.dy + cell.coordinate.row * camera.cellSize,
    camera.cellSize,
    camera.cellSize,
  );

  /// Paints an uncached layout when recording is unavailable or rejected.
  void _paintGlyphLayout(
    Canvas canvas,
    Rect rect,
    String glyph,
    Color foreground,
    double fontSize,
  ) {
    // Text metrics remain cached for direct fallback and cache recording.
    final textPainter = glyphLayoutCache.layoutFor(
      glyph: glyph,
      foreground: foreground,
      fontSize: fontSize,
    );
    textPainter.paint(
      canvas,
      rect.center - Offset(textPainter.width / 2, textPainter.height / 2),
    );
  }
}

/// Accumulates same-color cell rectangles into one canvas path.
class _CellFillBatch {
  /// Creates a fill batch with its shared paint.
  _CellFillBatch(this.paint);

  /// Shared paint for the rectangles.
  final Paint paint;

  /// Rectangles sharing the paint.
  final Path path = Path();
}
