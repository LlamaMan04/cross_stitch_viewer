import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/app/test_patterns/sample_pattern_fixture.dart';
import 'package:stitch_scope/domain/pattern_grid.dart';
import 'package:stitch_scope/presentation/pattern_renderer/cache/pattern_cell_image_cache.dart';
import 'package:stitch_scope/presentation/pattern_renderer/cache/pattern_symbol_render_cache.dart';

/// Checks decoded tile colors, transparent cells, and cache invalidation.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('decodes and reuses a transparent one-pixel-per-cell tile', () async {
    final document = SamplePatternFixture.create();
    final symbols = PatternSymbolRenderCache(document);
    final cache = PatternCellImageCache();
    addTearDown(cache.dispose);
    final ready = Completer<void>();
    const coordinate = PatternTileCoordinate(0, 0);
    expect(
      cache.imageFor(
        coordinate: coordinate,
        document: document,
        symbols: symbols,
        onReady: ready.complete,
      ),
      isNull,
    );
    await ready.future;
    final image = cache.imageFor(
      coordinate: coordinate,
      document: document,
      symbols: symbols,
      onReady: () {},
    )!;
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
    expect(bytes.sublist(0, 4), [0xc7, 0x2c, 0x41, 255]);
    expect(bytes.sublist(4, 8), [0, 0, 0, 0]);
    expect(bytes.sublist((16 + 2) * 4, (16 + 3) * 4), [0x5b, 0x8c, 0x3a, 255]);
    expect(
      cache.imageFor(
        coordinate: coordinate,
        document: document,
        symbols: symbols,
        onReady: () {},
      ),
      same(image),
    );
    cache.clear();
    final next = Completer<void>();
    expect(
      cache.imageFor(
        coordinate: coordinate,
        document: document,
        symbols: symbols,
        onReady: next.complete,
      ),
      isNull,
    );
    await next.future;
  });

  test('discards an image completed after invalidation', () async {
    final document = SamplePatternFixture.create();
    final cache = PatternCellImageCache();
    addTearDown(cache.dispose);
    var called = false;
    cache.imageFor(
      coordinate: const PatternTileCoordinate(0, 0),
      document: document,
      symbols: PatternSymbolRenderCache(document),
      onReady: () => called = true,
    );
    cache.clear();
    final ready = Completer<void>();
    cache.imageFor(
      coordinate: const PatternTileCoordinate(0, 0),
      document: document,
      symbols: PatternSymbolRenderCache(document),
      onReady: ready.complete,
    );
    await ready.future;
    expect(called, isFalse);
  });
}
