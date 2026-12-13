import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/presentation/pattern_renderer/cache/pattern_glyph_atlas_cache.dart';
import 'package:stitch_scope/presentation/pattern_renderer/cache/pattern_glyph_layout_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reuses atlases by scale and clears image entries', () {
    final layouts = PatternGlyphLayoutCache();
    final cache = PatternGlyphAtlasCache(maximumEntries: 1);
    addTearDown(layouts.dispose);
    addTearDown(cache.dispose);
    const appearances = [(glyph: 'A', foreground: Colors.black)];
    final first = cache.atlasFor(
      fontBucket: 64,
      pixelRatio: 2,
      appearances: appearances,
      layouts: layouts,
    );
    expect(first, isNotNull);
    expect(
      cache.atlasFor(
        fontBucket: 64,
        pixelRatio: 2,
        appearances: appearances,
        layouts: layouts,
      ),
      same(first),
    );
    expect(first!.glyphs[appearances.single], isNotNull);
    expect(
      cache.atlasFor(
        fontBucket: 80,
        pixelRatio: 2,
        appearances: appearances,
        layouts: layouts,
      ),
      isNotNull,
    );
    expect(cache.entryCount, 1);
    cache.clear();
    expect(cache.entryCount, 0);
  });

  test('drawAtlas renders the rasterized glyph', () async {
    final layouts = PatternGlyphLayoutCache();
    final cache = PatternGlyphAtlasCache();
    addTearDown(layouts.dispose);
    addTearDown(cache.dispose);
    const appearance = (glyph: 'A', foreground: Colors.black);
    final atlas = cache.atlasFor(
      fontBucket: 64,
      pixelRatio: 2,
      appearances: [appearance],
      layouts: layouts,
    )!;
    final glyph = atlas.glyphs[appearance]!;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawAtlas(
      atlas.image,
      [RSTransform(0.5, 0, 0, 0)],
      [glyph.source],
      null,
      null,
      null,
      Paint(),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(40, 40);
    final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(pixels, isNotNull);
    expect(pixels!.buffer.asUint8List().where((byte) => byte != 0), isNotEmpty);
    image.dispose();
    picture.dispose();
  });

  test('distinguishes appearance sets at the same scale', () {
    final layouts = PatternGlyphLayoutCache();
    final cache = PatternGlyphAtlasCache();
    addTearDown(layouts.dispose);
    addTearDown(cache.dispose);
    const a = (glyph: 'A', foreground: Colors.black);
    const b = (glyph: 'B', foreground: Colors.red);
    final first = cache.atlasFor(
      fontBucket: 64,
      pixelRatio: 2,
      appearances: [a],
      layouts: layouts,
    );
    final second = cache.atlasFor(
      fontBucket: 64,
      pixelRatio: 2,
      appearances: [a, b],
      layouts: layouts,
    );
    expect(second, isNotNull);
    expect(second, isNot(same(first)));
    expect(second!.glyphs[b], isNotNull);
    expect(
      cache.atlasFor(
        fontBucket: 64,
        pixelRatio: 2,
        appearances: [b, a],
        layouts: layouts,
      ),
      same(second),
    );
  });

  test('caches an empty atlas request until cleared', () {
    final layouts = PatternGlyphLayoutCache();
    final cache = PatternGlyphAtlasCache(maximumEntries: 1);
    addTearDown(layouts.dispose);
    addTearDown(cache.dispose);
    expect(
      cache.atlasFor(
        fontBucket: 64,
        pixelRatio: 1,
        appearances: const [],
        layouts: layouts,
      ),
      isNull,
    );
    expect(
      cache.atlasFor(
        fontBucket: 64,
        pixelRatio: 1,
        appearances: const [],
        layouts: layouts,
      ),
      isNull,
    );
    cache.clear();
    expect(
      cache.atlasFor(
        fontBucket: 64,
        pixelRatio: 1,
        appearances: const [(glyph: 'A', foreground: Colors.black)],
        layouts: layouts,
      ),
      isNotNull,
    );
  });
}
