import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/app/test_patterns/large_sample_pattern_fixture.dart';
import 'package:stitch_scope/app/test_patterns/sample_pattern_fixture.dart';
import 'package:stitch_scope/domain/pattern_document.dart';
import 'package:stitch_scope/domain/pattern_grid.dart';
import 'package:stitch_scope/domain/progress_models.dart';
import 'package:stitch_scope/domain/value_objects.dart';
import 'package:stitch_scope/presentation/pattern_renderer/cache/pattern_glyph_layout_cache.dart';
import 'package:stitch_scope/presentation/pattern_renderer/cache/pattern_grid_geometry_cache.dart';
import 'package:stitch_scope/presentation/pattern_renderer/cache/pattern_symbol_render_cache.dart';
import 'package:stitch_scope/presentation/pattern_renderer/painting/viewport_pattern_painter.dart';
import 'package:stitch_scope/presentation/pattern_renderer/viewport/pattern_camera.dart';
import 'package:stitch_scope/presentation/pattern_renderer/viewport/pattern_render_selection.dart';
import 'package:stitch_scope/presentation/pattern_renderer/viewport/render_lod.dart';

/// Verifies bounded cache ownership and painter-level grid-path reuse.
void main() {
  test('separates geometry entries by every visual and spatial key input', () {
    final cache = PatternGridGeometryCache(maximumEntries: 2);
    addTearDown(cache.dispose);
    final key = _key();
    final geometry = _geometry();

    cache.put(key, geometry);

    expect(cache.acquire(key), same(geometry));
    expect(cache.acquire(_key(gridColor: Colors.blue)), isNull);
    expect(cache.acquire(_key(cellSizeBucket: 161)), isNull);
    expect(cache.acquire(_key(renderLod: RenderLod.overview)), isNull);
    expect(
      cache.acquire(_key(dimensions: const PatternDimensions(33, 32))),
      isNull,
    );
    expect(
      cache.acquire(
        _key(
          bounds: const GridBounds(
            startRow: 16,
            endRow: 32,
            startColumn: 0,
            endColumn: 16,
          ),
        ),
      ),
      isNull,
    );
  });

  test('evicts least-recent geometry after reaching its entry budget', () {
    final cache = PatternGridGeometryCache(maximumEntries: 2);
    addTearDown(cache.dispose);
    final first = _key();
    final second = _key(cellSizeBucket: 161);
    final third = _key(cellSizeBucket: 162);

    cache.put(first, _geometry());
    cache.put(second, _geometry());
    expect(cache.acquire(first), isNotNull);
    cache.put(third, _geometry());

    expect(cache.acquire(second), isNull);
    expect(cache.acquire(first), isNotNull);
    expect(cache.acquire(third), isNotNull);
    expect(cache.evictionCount, 1);
  });

  test('clears retained paths when grid renderer inputs are invalidated', () {
    final cache = PatternGridGeometryCache();
    addTearDown(cache.dispose);
    final key = _key();

    cache.put(key, _geometry());
    cache.clear();

    expect(cache.entryCount, 0);
    expect(cache.acquire(key), isNull);
  });

  test('replays tile-aligned grid paths after a camera translation', () {
    final document = SamplePatternFixture.create();
    final layouts = PatternGlyphLayoutCache();
    final cache = PatternGridGeometryCache();
    addTearDown(layouts.dispose);
    addTearDown(cache.dispose);
    PatternRenderBatchMetrics? initialMetrics;
    PatternRenderBatchMetrics? translatedMetrics;

    _paint(
      document: document,
      layouts: layouts,
      gridCache: cache,
      camera: const PatternCamera(cellSize: 40, origin: Offset.zero),
      metrics: (value) => initialMetrics = value,
    );
    _paint(
      document: document,
      layouts: layouts,
      gridCache: cache,
      camera: const PatternCamera(cellSize: 40, origin: Offset(12, -8)),
      metrics: (value) => translatedMetrics = value,
    );

    expect(initialMetrics?.gridPathsRecorded, greaterThan(0));
    expect(initialMetrics?.gridPathsReplayed, 0);
    expect(translatedMetrics?.gridPathsRecorded, 0);
    expect(translatedMetrics?.gridPathsReplayed, greaterThan(0));
    expect(cache.entryCount, 1);
  });

  test('records only major rules for overview grid geometry', () {
    final document = LargeSamplePatternFixture.create();
    final layouts = PatternGlyphLayoutCache();
    final cache = PatternGridGeometryCache();
    addTearDown(layouts.dispose);
    addTearDown(cache.dispose);
    PatternRenderBatchMetrics? metrics;

    _paint(
      document: document,
      layouts: layouts,
      gridCache: cache,
      camera: const PatternCamera(cellSize: 2, origin: Offset.zero),
      bounds: const GridBounds(
        startRow: 0,
        endRow: 32,
        startColumn: 0,
        endColumn: 32,
      ),
      renderLod: RenderLod.overview,
      metrics: (value) => metrics = value,
    );

    expect(metrics?.gridRuleCount, 8);
    expect(metrics?.gridPathsRecorded, greaterThan(0));
  });
}

/// Creates the standard immutable key used by cache-focused tests.
PatternGridGeometryKey _key({
  GridBounds bounds = const GridBounds(
    startRow: 0,
    endRow: 16,
    startColumn: 0,
    endColumn: 16,
  ),
  PatternDimensions dimensions = const PatternDimensions(32, 32),
  int cellSizeBucket = 160,
  Color gridColor = Colors.black,
  RenderLod renderLod = RenderLod.grid,
}) => PatternGridGeometryKey(
  bounds: bounds,
  dimensions: dimensions,
  cellSizeBucket: cellSizeBucket,
  gridColor: gridColor,
  renderLod: renderLod,
);

/// Creates a non-empty immutable geometry value without native resources.
PatternGridGeometry _geometry() {
  final path = Path()
    ..moveTo(0, 0)
    ..lineTo(1, 1);
  return PatternGridGeometry(
    minorPath: path,
    majorPath: Path(),
    outsidePath: Path(),
    minorRuleCount: 1,
    majorRuleCount: 0,
    outsideRuleCount: 0,
    recordedCellSize: 40,
  );
}

/// Paints a representative grid frame and releases its recorded picture.
void _paint({
  required PatternDocument document,
  required PatternGlyphLayoutCache layouts,
  required PatternGridGeometryCache gridCache,
  required PatternCamera camera,
  GridBounds bounds = const GridBounds(
    startRow: 0,
    endRow: 4,
    startColumn: 0,
    endColumn: 5,
  ),
  RenderLod renderLod = RenderLod.grid,
  required ValueChanged<PatternRenderBatchMetrics> metrics,
}) {
  final painter = ViewportPatternPainter(
    document: document,
    camera: camera,
    visibleBounds: bounds,
    settings: const PatternRenderSettings(),
    selection: const PatternRenderSelection(),
    completedCells: const <GridCoordinate>{},
    completionSelection: const <GridCoordinate>{},
    surfaceColor: Colors.white,
    regionColor: Colors.blue,
    completionSelectionColor: Colors.teal,
    glyphLayoutCache: layouts,
    symbolRenderCache: PatternSymbolRenderCache(document),
    gridGeometryCache: gridCache,
    renderLod: renderLod,
    completedOverviewCoordinates: const <int, Set<PatternTileCoordinate>>{},
    onBatchMetrics: metrics,
  );
  final recorder = PictureRecorder();

  painter.paint(Canvas(recorder), const Size(400, 300));
  recorder.endRecording().dispose();
}
