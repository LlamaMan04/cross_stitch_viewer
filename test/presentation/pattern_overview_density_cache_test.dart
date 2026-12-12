import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/app/test_patterns/sample_pattern_fixture.dart';
import 'package:stitch_scope/presentation/pattern_renderer/cache/pattern_overview_density_cache.dart';
import 'package:stitch_scope/presentation/pattern_renderer/cache/pattern_symbol_render_cache.dart';

/// Counts weighted calculations while retaining the real palette behavior.
class _CountingSymbols extends PatternSymbolRenderCache {
  /// Creates a palette for the test document.
  _CountingSymbols(super.document);

  /// Number of weighted color calculations requested by the mesh cache.
  int calculations = 0;

  @override
  Color? weightedAverageColorFor(Map<String, int> counts) {
    calculations++;
    return super.weightedAverageColorFor(counts);
  }
}

/// Checks reuse and invalidation of overview density resources.
void main() {
  test('reuses meshes and colors, and skips colors when hidden', () {
    final document = SamplePatternFixture.create();
    final symbols = _CountingSymbols(document);
    final cache = PatternOverviewDensityCache();
    addTearDown(cache.dispose);

    // Vary mesh styling while keeping the document and spatial chunk fixed.
    ui.Vertices? mesh({bool showColor = true, double opacity = 1}) =>
        cache.meshFor(
          grid: document.grid,
          symbols: symbols,
          blockSize: 2,
          chunkRow: 0,
          chunkColumn: 0,
          showCellColor: showColor,
          opacity: opacity,
          cellColorOpacity: 1,
          gridColor: Colors.black,
        );

    final hidden = mesh(showColor: false);
    expect(hidden, isNotNull);
    expect(symbols.calculations, 0);
    final first = mesh();
    final count = symbols.calculations;
    expect(count, greaterThan(0));
    expect(identical(mesh(), first), isTrue);
    expect(symbols.calculations, count);
    expect(identical(mesh(opacity: 0.5), first), isFalse);
    expect(symbols.calculations, count);
    cache.clear();
    mesh();
    expect(symbols.calculations, greaterThan(count));
  });
}
