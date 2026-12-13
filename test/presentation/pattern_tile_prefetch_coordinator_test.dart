import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/app/test_patterns/large_sample_pattern_fixture.dart';
import 'package:stitch_scope/domain/pattern_grid.dart';
import 'package:stitch_scope/presentation/pattern_renderer/viewport/pattern_camera.dart';
import 'package:stitch_scope/presentation/pattern_renderer/tiles/pattern_static_tile_recorder.dart';
import 'package:stitch_scope/presentation/pattern_renderer/cache/pattern_tile_picture_cache.dart';
import 'package:stitch_scope/presentation/pattern_renderer/tiles/pattern_tile_prefetch_coordinator.dart';
import 'package:stitch_scope/presentation/pattern_renderer/viewport/pattern_viewport_bounds.dart';
import 'package:stitch_scope/presentation/pattern_renderer/viewport/render_lod.dart';

/// Verifies bounded, duplicate-free, revision-aware tile cache warming.
void main() {
  test('suppresses duplicate requests and records at most the frame limit', () {
    final callbacks = <FrameCallback>[];
    final cache = PatternTilePictureCache();
    addTearDown(cache.dispose);
    final coordinator = PatternTilePrefetchCoordinator(
      maximumTilesPerFrame: 1,
      scheduleFrame: callbacks.add,
    );
    addTearDown(coordinator.dispose);
    var recordings = 0;
    final recorder = _recorder(cache, () => recordings++);
    final bounds = _bounds();

    coordinator.submit(
      camera: _camera(),
      renderLod: RenderLod.detail,
      bounds: bounds,
      revision: 1,
      recorder: recorder,
      requestRepaint: () {},
    );
    coordinator.submit(
      camera: _camera(),
      renderLod: RenderLod.detail,
      bounds: bounds,
      revision: 1,
      recorder: recorder,
      requestRepaint: () {},
    );

    expect(coordinator.queuedRequestCount, greaterThan(1));
    callbacks.removeAt(0)(Duration.zero);
    expect(recordings, 1);

    expect(coordinator.queuedRequestCount, greaterThan(0));
  });

  test('cancels obsolete camera revisions before they can record', () {
    final callbacks = <FrameCallback>[];
    final cache = PatternTilePictureCache();
    addTearDown(cache.dispose);
    final coordinator = PatternTilePrefetchCoordinator(
      scheduleFrame: callbacks.add,
    );
    addTearDown(coordinator.dispose);
    var recordings = 0;
    final recorder = _recorder(cache, () => recordings++);

    coordinator.submit(
      camera: _camera(),
      renderLod: RenderLod.detail,
      bounds: _bounds(),
      revision: 1,
      recorder: recorder,
      requestRepaint: () {},
    );
    coordinator.submit(
      camera: _camera(origin: const Offset(-32, 0)),
      renderLod: RenderLod.detail,
      bounds: _bounds(startColumn: 16),
      revision: 2,
      recorder: recorder,
      requestRepaint: () {},
    );

    callbacks.removeAt(0)(Duration.zero);
    expect(recordings, lessThanOrEqualTo(coordinator.maximumTilesPerFrame));
  });

  test('settles under cache pressure despite repaint submissions', () {
    final callbacks = <FrameCallback>[];
    final cache = PatternTilePictureCache(maximumEstimatedBytes: 1);
    addTearDown(cache.dispose);
    final coordinator = PatternTilePrefetchCoordinator(
      maximumTilesPerFrame: 1,
      scheduleFrame: callbacks.add,
    );
    addTearDown(coordinator.dispose);
    var recordings = 0;
    var repaints = 0;
    final recorder = _recorder(cache, () => recordings++);
    late VoidCallback submit;
    submit = () => coordinator.submit(
      camera: _camera(),
      renderLod: RenderLod.detail,
      bounds: _bounds(),
      revision: 1,
      recorder: recorder,
      requestRepaint: () {
        repaints++;
        submit();
      },
    );

    submit();
    // The four-tile working set cannot fit in the one-tile cache.
    for (var frame = 0; callbacks.isNotEmpty && frame < 10; frame++) {
      callbacks.removeAt(0)(Duration.zero);
    }
    expect(callbacks, isEmpty);
    expect(coordinator.queuedRequestCount, 0);
    expect(recordings, 4);
    expect(repaints, 4);
    submit();
    expect(callbacks, isEmpty);
  });

  test('bounds rejected recordings per frame and does not retry them', () {
    final callbacks = <FrameCallback>[];
    final cache = PatternTilePictureCache(maximumEstimatedBytes: 1);
    addTearDown(cache.dispose);
    final coordinator = PatternTilePrefetchCoordinator(
      maximumTilesPerFrame: 1,
      scheduleFrame: callbacks.add,
    );
    addTearDown(coordinator.dispose);
    var recordings = 0;
    final recorder = _recorder(cache, () => recordings++, byteSize: 2);
    void submit(int revision) => coordinator.submit(
      camera: _camera(),
      renderLod: RenderLod.detail,
      bounds: _bounds(),
      revision: revision,
      recorder: recorder,
      requestRepaint: () {},
    );

    submit(1);
    callbacks.removeAt(0)(Duration.zero);
    expect(recordings, 1);
    while (callbacks.isNotEmpty) {
      callbacks.removeAt(0)(Duration.zero);
    }
    expect(recordings, 4);
    submit(1);
    expect(callbacks, isEmpty);
    submit(2);
    expect(callbacks, hasLength(1));
  });

  test('disposal cancels work already scheduled for a later frame', () {
    final callbacks = <FrameCallback>[];
    final cache = PatternTilePictureCache();
    addTearDown(cache.dispose);
    final coordinator = PatternTilePrefetchCoordinator(
      scheduleFrame: callbacks.add,
    );
    var recordings = 0;
    var repaints = 0;
    coordinator.submit(
      camera: _camera(),
      renderLod: RenderLod.detail,
      bounds: _bounds(),
      revision: 1,
      recorder: _recorder(cache, () => recordings++),
      requestRepaint: () => repaints++,
    );
    coordinator.dispose();
    callbacks.removeAt(0)(Duration.zero);
    expect(recordings, 0);
    expect(repaints, 0);
    expect(callbacks, isEmpty);
  });
}

/// Builds a shared-recorder equivalent with inexpensive native test pictures.
PatternStaticTileRecorder _recorder(
  PatternTilePictureCache cache,
  VoidCallback onRecord, {
  int byteSize = 1,
}) {
  final document = LargeSamplePatternFixture.create();
  return PatternStaticTileRecorder(
    document: document,
    cache: cache,
    renderLod: RenderLod.detail,
    cellSizeBucket: 80,
    style: const PatternTilePictureStyle(
      showCellColor: true,
      cellColorOpacity: 0.22,
      showSymbols: true,
      surfaceColor: Colors.white,
    ),
    recordPictures:
        ({required coordinate, required recordedCellSize, required cells}) {
          onRecord();
          final pictureRecorder = PictureRecorder();
          Canvas(pictureRecorder).drawRect(
            const Rect.fromLTWH(0, 0, 1, 1),
            Paint()..color = Colors.black,
          );
          return PatternTilePictures(
            fillPicture: pictureRecorder.endRecording(),
            glyphPicture: null,

            estimatedByteSize: byteSize,
          );
        },
  );
}

/// Produces a tile-aligned cache-warming range spanning multiple tiles.
PatternViewportBounds _bounds({int startColumn = 0}) => PatternViewportBounds(
  paintBounds: GridBounds(
    startRow: 0,
    endRow: PatternGrid.tileSize,
    startColumn: startColumn,
    endColumn: startColumn + PatternGrid.tileSize,
  ),
  prefetchBounds: GridBounds(
    startRow: 0,
    endRow: PatternGrid.tileSize * 2,
    startColumn: startColumn,
    endColumn: startColumn + PatternGrid.tileSize * 2,
  ),
);

/// Creates a fixed-scale camera whose origin can express pan direction.
PatternCamera _camera({Offset origin = Offset.zero}) =>
    PatternCamera(cellSize: 20, origin: origin);
