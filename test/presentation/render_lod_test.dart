import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/presentation/pattern_renderer/viewport/render_lod.dart';

/// Verifies renderer detail thresholds and transition hysteresis.
void main() {
  test('selects initial detail levels at the documented thresholds', () {
    expect(resolveRenderLod(cellSize: 5.4), RenderLod.overview);
    expect(resolveRenderLod(cellSize: 5.5), RenderLod.grid);
    expect(resolveRenderLod(cellSize: 11.9), RenderLod.grid);
    expect(resolveRenderLod(cellSize: 12), RenderLod.detail);
  });

  test('retains prior detail near thresholds until hysteresis is crossed', () {
    expect(
      resolveRenderLod(cellSize: 5.6, previous: RenderLod.overview),
      RenderLod.overview,
    );
    expect(
      resolveRenderLod(cellSize: 5.75, previous: RenderLod.overview),
      RenderLod.grid,
    );
    expect(
      resolveRenderLod(cellSize: 5.3, previous: RenderLod.grid),
      RenderLod.grid,
    );
    expect(
      resolveRenderLod(cellSize: 5.24, previous: RenderLod.grid),
      RenderLod.overview,
    );
    expect(
      resolveRenderLod(cellSize: 11.8, previous: RenderLod.detail),
      RenderLod.detail,
    );
    expect(
      resolveRenderLod(cellSize: 11.74, previous: RenderLod.detail),
      RenderLod.grid,
    );
  });

  test('supports direct jumps across multiple detail levels', () {
    expect(
      resolveRenderLod(cellSize: 20, previous: RenderLod.overview),
      RenderLod.detail,
    );
    expect(
      resolveRenderLod(cellSize: 1, previous: RenderLod.detail),
      RenderLod.overview,
    );
  });

  test('selects one closest overview block size', () {
    expect(resolveOverviewBlockSize(cellSize: 2.5), 2);
    expect(resolveOverviewBlockSize(cellSize: 1), 8);
    expect(resolveOverviewBlockSize(cellSize: 0.1), 32);
  });
}
