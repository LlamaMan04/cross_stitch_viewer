import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'pattern_glyph_layout_cache.dart';

/// A glyph and its already resolved foreground color.
typedef PatternAtlasAppearance = ({String glyph, Color foreground});

/// Identifies every input that determines an atlas, including omitted glyphs.
class _AtlasKey {
  /// Creates an immutable signature for one atlas request.
  _AtlasKey(
    this.fontBucket,
    this.pixelRatio,
    Iterable<PatternAtlasAppearance> appearances,
  ) : appearances = Set.unmodifiable(appearances);

  /// Quantized font size.
  final int fontBucket;

  /// Rasterization scale.
  final double pixelRatio;

  /// Complete requested appearances, including entries that could not fit.
  final Set<PatternAtlasAppearance> appearances;

  /// Compares requests independently of appearance iteration order.
  @override
  bool operator ==(Object other) =>
      other is _AtlasKey &&
      fontBucket == other.fontBucket &&
      pixelRatio == other.pixelRatio &&
      setEquals(appearances, other.appearances);

  /// Hash consistent with order-independent appearance equality.
  @override
  int get hashCode =>
      Object.hash(fontBucket, pixelRatio, Object.hashAllUnordered(appearances));
}

/// Location and layout measurements for a glyph in an atlas image.
class PatternAtlasGlyph {
  /// Creates an atlas entry with its source rectangle and text measurements.
  const PatternAtlasGlyph(this.source, this.width, this.height, this.padding);

  /// Pixel rectangle in the atlas image.
  final Rect source;

  /// Logical width of the laid-out text.
  final double width;

  /// Logical height of the laid-out text.
  final double height;

  /// Logical padding between the source rectangle and text origin.
  final double padding;
}

/// Owns a rasterized collection of glyph appearances at one resolution.
class PatternGlyphAtlas {
  /// Creates an atlas and its appearance lookup.
  PatternGlyphAtlas(this.image, this.glyphs, this.pixelRatio);

  /// Raster image referenced by atlas drawing commands.
  final ui.Image image;

  /// Positions and text measurements indexed by visual appearance.
  final Map<PatternAtlasAppearance, PatternAtlasGlyph> glyphs;

  /// Atlas pixels per logical pixel.
  final double pixelRatio;

  /// Releases this cache's image handle.
  void dispose() => image.dispose();
}

/// Maintains a small LRU of raster glyph atlases for a viewport.
class PatternGlyphAtlasCache {
  /// Creates a cache limited to a small number of scale variants.
  PatternGlyphAtlasCache({this.maximumEntries = 4})
    : assert(maximumEntries > 0);

  /// Maximum number of retained atlas images.
  final int maximumEntries;

  /// Scale variants ordered from least to most recently used.
  final LinkedHashMap<_AtlasKey, PatternGlyphAtlas?> _entries = LinkedHashMap();

  /// Number of retained images, exposed for diagnostics and tests.
  int get entryCount => _entries.values.whereType<PatternGlyphAtlas>().length;

  /// Returns or builds an atlas; oversized or failed builds use text fallback.
  PatternGlyphAtlas? atlasFor({
    required int fontBucket,
    required double pixelRatio,
    required Iterable<PatternAtlasAppearance> appearances,
    required PatternGlyphLayoutCache layouts,
  }) {
    final ratio = pixelRatio.clamp(1.0, 4.0).toDouble();
    final key = _AtlasKey(fontBucket, ratio, appearances);
    if (_entries.containsKey(key)) {
      final cached = _entries.remove(key);
      _entries[key] = cached;
      return cached;
    }
    final atlas = _build(fontBucket / 4, ratio, key.appearances, layouts);
    _entries[key] = atlas;
    while (_entries.length > maximumEntries) {
      _entries.remove(_entries.keys.first)?.dispose();
    }
    return atlas;
  }

  /// Packs padded text layouts into a bounded texture and rasterizes it.
  PatternGlyphAtlas? _build(
    double fontSize,
    double ratio,
    Iterable<PatternAtlasAppearance> appearances,
    PatternGlyphLayoutCache layouts,
  ) {
    const maxSide = 2048;
    const padding = 4.0;
    final entries = <PatternAtlasAppearance, PatternAtlasGlyph>{};
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    var x = 0;
    var y = 0;
    var rowHeight = 0;
    var usedWidth = 0;
    for (final appearance in appearances.toSet()) {
      final layout = layouts.layoutFor(
        glyph: appearance.glyph,
        foreground: appearance.foreground,
        fontSize: fontSize,
      );
      final width = ((layout.width + padding * 2) * ratio).ceil();
      final height = ((layout.height + padding * 2) * ratio).ceil();
      if (width <= 0 || height <= 0 || width > maxSide || height > maxSide) {
        continue;
      }
      if (x + width > maxSide) {
        x = 0;
        y += rowHeight;
        rowHeight = 0;
      }
      if (y + height > maxSide) continue;
      canvas.save();
      canvas.translate(x.toDouble(), y.toDouble());
      canvas.scale(ratio);
      layout.paint(canvas, const Offset(padding, padding));
      canvas.restore();
      entries[appearance] = PatternAtlasGlyph(
        Rect.fromLTWH(
          x.toDouble(),
          y.toDouble(),
          width.toDouble(),
          height.toDouble(),
        ),
        layout.width,
        layout.height,
        padding,
      );
      x += width;
      if (x > usedWidth) usedWidth = x;
      if (height > rowHeight) rowHeight = height;
    }
    final picture = recorder.endRecording();
    if (entries.isEmpty) {
      picture.dispose();
      return null;
    }
    try {
      final image = picture.toImageSync(usedWidth, y + rowHeight);
      return PatternGlyphAtlas(image, Map.unmodifiable(entries), ratio);
    } catch (_) {
      return null;
    } finally {
      picture.dispose();
    }
  }

  /// Releases all cached image handles after visual inputs change.
  void clear() {
    for (final atlas in _entries.values) {
      atlas?.dispose();
    }
    _entries.clear();
  }

  /// Releases atlas images when the viewport is disposed.
  void dispose() => clear();
}
