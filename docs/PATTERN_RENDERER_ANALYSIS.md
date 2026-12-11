# Pattern Renderer Analysis

This is a static code review of the pattern renderer. The renderer optimization plan has since implemented its Phase 1–4 mechanisms; the remaining conclusions below distinguish implemented behavior from follow-up opportunities and target-device work. Performance conclusions are based on code paths and repository instrumentation rather than saved device benchmarks.

## 1. God files and mixed responsibilities

### `pattern_viewport.dart`

[`pattern_viewport.dart`](../lib/presentation/pattern_renderer/viewport/pattern_viewport.dart) is the primary god file. It combines:

- Flutter widget construction and layout.
- Camera initialization, resizing, and persistence.
- Pan, pinch-zoom, wheel-zoom, and pointer gesture handling.
- Tap and backstitch hit testing.
- Completion-selection drag behavior.
- Cache invalidation and cache ownership.
- Overview completion indexing.
- Renderer instrumentation setup.
- Painter construction.

The file is approximately 900 lines and spans presentation layout, interaction state, camera control, cache lifecycle, and renderer-specific indexing.

Recommended split:

- `PatternViewport` widget/layout.
- `PatternViewportInteractionController`.
- `PatternViewportCacheCoordinator`.
- `PatternViewportSelectionController`.
- `PatternViewportCameraLifecycle`.

### `viewport_pattern_painter.dart`

The painter has been split into Dart `part` files, but the main painter remains responsible for coordinating:

- Static tile rendering.
- Dynamic overlays.
- Overview rendering.
- Grid rendering.
- Backstitches.
- Frame reuse.
- Prefetch submission.
- Instrumentation metrics.

The central `paint` method coordinates nearly every renderer subsystem. The `part` files reduce file size but remain tightly coupled to private state in the main painter.

### `pattern_symbol_render_cache.dart`

This class mixes several concerns:

- Symbol metadata construction.
- Backstitch metadata construction.
- Backstitch visibility queries.
- Mutable fill-paint caching.
- Weighted-average color calculations.
- Color parsing.

These could be separated into symbol metadata, a backstitch spatial index, fill-paint caching, and overview color aggregation utilities.

## 2. Efficiency and remaining optimization work

### Dynamic overlays use indexed, batched paths

Completed cells are queried through a source-tile index, and selected-symbol
cells through a document-derived thread-and-tile index. Selected fills and
outlines, completion-selection rectangles, and completed-cell rectangles are
accumulated into paths with separate paint state where required. The renderer
still visits only candidates in tiles intersecting the visible bounds.

This Phase 3 work is complete. Remaining overlay-related opportunities are
secondary, such as sharing more rectangle-conversion helpers and indexing
backstitches.

### Grid geometry is cached and replayed

`_paintGrid` uses a bounded `PatternGridGeometryCache`. It records
tile-aligned, document-local minor, major, and outside paths at a quantized
cell-size bucket, then replays them with the current camera translation and
scale. Cache keys include grid style, LOD, scale bucket, and document
dimensions, and invalidation is covered by focused tests.

This Phase 4 work is complete. Native-picture grid caching remains an optional
platform-specific experiment; the current implementation intentionally caches
Dart path geometry.

### Backstitch queries are linear scans

`backstitchesIntersecting` filters the entire backstitch list for every query and creates a new list. This affects both rendering and backstitch hit testing.

Recommended improvement:

- Build a spatial index keyed by tile or coarse region.
- Reuse the same index for rendering and hit testing.

### Prefetch candidate sorting can become expensive

The prefetch coordinator builds, filters, and sorts the full candidate list on every submission. Actual recording is bounded, but candidate generation remains proportional to the prefetch range and sorting is `O(P log P)`.

Recommended improvement:

- Use a bounded priority queue.
- Generate only candidates needed for the configured per-frame budget.
- Avoid re-sorting unchanged candidate ranges between nearby camera revisions.

### Static tile recorder creation is repeated

The painter creates a `PatternStaticTileRecorder` multiple times during one paint pass: during normal painting, static-frame preparation, and prefetch submission.

Recommended improvement:

- Create one recorder per paint pass.
- Pass it through static-frame preparation and prefetch submission.

### Viewport bounds are recalculated repeatedly

Bounds are calculated in the widget build, the painter's `paintBounds` getter, and prefetch submission. These calculations are cheap but redundant.

Recommended improvement:

- Create one immutable bounds snapshot per paint pass and pass it through the renderer.

### Glyph rendering still performs per-cell lookup work

Glyph-picture caching is implemented for direct detail painting and static tile
recording. Glyph keys include appearance and font-generation inputs, and the
cache is bounded with leased disposal and a direct `TextPainter` fallback.
Painting still resolves metadata and performs lookup/lease work per cell, so
grouping cells by repeated glyph appearance could reduce CPU overhead further.

Recommended improvement:

- Group cells by glyph appearance key.
- Resolve or acquire one glyph picture per group.
- Replay it for all matching cells.

### Completion overview indexing can be expensive

When completion data changes, the viewport maps the entire completion set over every overview block size. This is `O(5C)` for the current five resolutions.

Recommended improvement:

- Maintain or incrementally update overview completion indexes when completion changes are frequent.

## 3. Duplication

### Duplicate overview-indexing implementations

`_indexCompletedOverviewCoordinates` and `_indexOverviewCoordinates` in `pattern_viewport.dart` have effectively identical implementations. They should share one helper accepting an iterable of coordinates.

### Duplicate color parsing logic

The same `#RRGGBB` to opaque Flutter `Color` conversion appears in multiple renderer files and in the workspace palette code.

Recommended improvement:

- Move color parsing into a shared value-object or rendering utility.

### Repeated overlay filtering and rectangle painting

Completed cells, selected cells, and completion-selection cells each independently iterate candidates, check visibility, calculate rectangles, and issue draw calls.

The overlays are semantically distinct, but they can share candidate indexing, rectangle conversion, and path-batching helpers.

### Repeated coordinate conversion logic

The viewport and painter independently perform screen-to-grid and grid-to-screen conversions. A shared geometry service would reduce duplicated boundary and coordinate logic.

## 4. Poor coding practices and structural improvements

### Side effects during `build`

`PatternViewport.build` calls `_updateCameraForLayout` before constructing widgets. This mutates camera state during build and makes lifecycle behavior harder to reason about.

Recommended improvement:

- Move layout-dependent camera updates into a dedicated layout callback or controller.
- Keep build focused on deriving widgets from current state.

### Too many mutable state machines in one state object

The viewport state tracks camera lifecycle, gesture lifecycle, selection drag lifecycle, wheel-zoom debounce, cache generations, completion indexes, instrumentation, and theme invalidation.

Recommended improvement:

- Extract controllers with explicit ownership of each state machine.
- Centralize cache invalidation rules.

### Unused prefetch parameter

`PatternTilePrefetchCoordinator.submit` accepts `renderLod`, but the coordinator does not use it.

Recommended improvement:

- Remove the parameter, or use it to prevent inappropriate prefetch work for unsupported LODs.

### Redundant frame-reuse expression

The frame-reuse code computes:

```dart
retainedCamera.origin + (camera.origin - retainedCamera.origin)
```

This is algebraically equal to `camera.origin`. The simpler expression would make the transform easier to verify.

### Paint allocation is scattered through hot paths

Background, selection, region, backstitch, and overview paints are created in multiple paint paths. Some per-frame allocation is justified, but a centralized style bundle would make paint state easier to manage and may reduce allocation overhead.

### Overlay batching is implemented

Completed, selected, and pending completion-selection rectangles are submitted
as one or two paths per paint-state group. This preserves fill/outline draw
order while avoiding one canvas call per cell. Backstitch and region lines
remain line/rectangle operations because their geometry and paint semantics are
different.

### Mutable collections weaken invalidation assumptions

The viewport accepts mutable `Set<GridCoordinate>` instances and uses identity comparisons for some invalidation decisions. In-place mutation can therefore make changes difficult to detect reliably.

Recommended improvement:

- Use immutable collections or defensive snapshots at the widget boundary.

## Follow-up work and validation order

1. Run target-device profiling before tuning tile sizes, cache budgets,
   prefetch distance, per-frame recording limits, or scale quantization.
2. Complete manual visual checks for native-picture scaling, text sharpness,
   document edges, empty cells, active gestures, and style/font changes.
3. Consider a backstitch spatial index shared by painting and hit testing.
4. Consider reusing one immutable bounds snapshot and one static tile recorder
   across the complete paint/prefetch pass.
5. Consider grouping repeated glyph appearance keys to reduce per-cell cache
   lookup overhead.
6. Consolidate duplicate overview indexing, color parsing, and coordinate
   conversion helpers.
7. Split viewport interaction, camera lifecycle, and cache coordination into
   separate controllers as a maintainability refactor.

## Overall assessment

The renderer has a strong optimization foundation: sparse tile queries, bounded tile caches, glyph-picture caching, frame reuse, prefetch limits, overview summaries, and diagnostics are already present.

The optimization foundation is now substantially implemented: sparse tile
queries, bounded tile and glyph caches, frame reuse, cooperative prefetch,
indexed and batched overlays, cached grid geometry, overview summaries, and
diagnostics are present. The plan's remaining work is measured tuning and
target-device functional/performance/visual validation. The most significant
maintainability issue remains the concentration of widget lifecycle,
interaction, cache, and rendering coordination inside `pattern_viewport.dart`.
