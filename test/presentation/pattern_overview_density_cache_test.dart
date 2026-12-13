import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/app/test_patterns/sample_pattern_fixture.dart';
import 'package:stitch_scope/presentation/pattern_renderer/cache/pattern_overview_density_cache.dart';
import 'package:stitch_scope/presentation/pattern_renderer/cache/pattern_symbol_render_cache.dart';

/// Checks reuse and styling of overview image tiles.
void main() {
  test('reuses raster tiles and invalidates them for style changes', () {
    final document = SamplePatternFixture.create();
    final symbols = PatternSymbolRenderCache(document);
    final cache = PatternOverviewDensityCache();
    addTearDown(cache.dispose);
    OverviewTile tile(double opacity) => cache.tileFor(
      grid: document.grid,
      symbols: symbols,
      blockSize: 2,
      chunkRow: 0,
      chunkColumn: 0,
      showCellColor: true,
      cellColorOpacity: opacity,
      gridColor: Colors.black,
    );
    final first = tile(1);
    expect(first.summaries, isNotEmpty);
    expect(tile(1), same(first));
    expect(tile(0.5), isNot(same(first)));
  });
}
