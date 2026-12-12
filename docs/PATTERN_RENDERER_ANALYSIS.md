# Pattern renderer analysis

Static review of the renderer and its domain queries, interaction paths, caches, and relevant tests. Paths and line numbers below refer to the implementation reviewed. No application code was changed, and no tests, device profiling, or visual checks were run for this review. Performance concerns describe possible costs, not measured bottlenecks.

> Implementation update: completion snapshots now drive repaint comparisons; prefetch remembers work considered within a camera revision and bounds recording attempts; gesture handling tracks tap candidates with movement and duration limits and resets transient state; atlas keys include appearances and cache failed requests; tile resolutions release idempotently. The painter reuses its recorder and camera-derived bounds, glyph appearances are computed once per painter, and canonical color parsing is shared. Regression tests were added for these paths and native-picture lifetimes. The findings below document the original review; line numbers and descriptions of corrected behavior may have changed. Device profiling, visual and accessibility evaluation, and any larger architectural or incremental-index changes remain follow-up work.

## Architecture and assessment

`PatternRenderView` embeds `PatternViewport`; the viewport owns a camera controller, interaction handling, and renderer resources. `ViewportPatternPainter` draws the background, overview or static cell layers, progress and selection overlays, glyphs, grid, regions, and backstitches. Source-grid queries, picture tiles, glyph atlases and layouts, grid paths, retained pictures, and post-frame prefetch support this pipeline. User progress remains separate from the source document.

The renderer has meaningful safeguards: visible-range queries, overview and detail levels with hysteresis, bounded caches, picture leases, explicit resource disposal, indexed overlays and backstitches, and targeted tests. The previous report's description of a roughly 900-line viewport and a full-list backstitch filter is out of date. The viewport is now divided into a widget and two `part` files, and backstitches have a coarse index. However, splitting files with `part` does not create independent library boundaries; the viewport library is about 1,000 physical lines and the painter library about 1,400, with substantial shared private state. Neither individual file exceeds the repository's approximately 800-line guideline, but the painter is still a god-object candidate by responsibility and coupling.

## Findings, in priority order

### 1. In-place completion updates can leave the display stale

**Correctness; conditional on a mutable input set.** `pattern_viewport_render_state.dart:112-135` deliberately keeps a defensive snapshot and rebuilds completion indexes when the contents change. However, `viewport_pattern_painter.dart:412-425` compares the old and new `completedCells` using `setEquals`. When a caller mutates the same set and rebuilds, both delegates refer to that same already-mutated object; the comparison cannot observe the previous contents. The replacement indexes and overview summaries are not themselves compared, so Flutter can skip the repaint until some unrelated repaint occurs. The selected-symbol exclusion also reads that mutable set.

Require immutable replacement sets as an explicit API contract, or pass an immutable snapshot/revision to the painter and compare it (including the index generation). Add a widget regression that mutates the same set, rebuilds without changing other inputs, and verifies both detail and overview pixels update. The index's defensive-copy unit test alone does not exercise painter invalidation.

### 2. Prefetch can thrash when the working set exceeds the cache

**Performance risk; depends on tile sizes, viewport and cache budget.** `pattern_tile_prefetch_coordinator.dart:58-99,118-138` submits every missing tile in the prefetch range, records up to two successful tiles per callback, and requests a repaint after useful work. Each repaint submits missing tiles again. `pattern_tile_picture_cache.dart:230-245,282-290` evicts the least recently used entries when the 24 MiB estimated budget is exceeded. If the requested range cannot fit, warming can evict tiles that the next paint or prefetch needs, leading to repeated recording and repaints even with a stationary camera. Oversized rejected tiles can also be reconsidered on later submissions. The count limit does not bound the duration of one expensive tile recording.

Test with a deliberately small budget, a working set larger than that budget, and a controlled scheduler; assert the queue and repaint count eventually settle. Consider a bounded, budget-aware prefetch window, remembering rejected or attempted keys for a revision, and avoiding re-enqueue of evicted offscreen tiles until the camera or relevant inputs change. Measure before selecting a time or memory budget.

### 3. Selection drag detection treats every release as a tap

**Interaction risk.** In `pattern_viewport_interaction.dart:169-193,235-243`, an unmodified pointer release in completion mode stores a purported last tap even after a pan, and a subsequent nearby pointer down within 300 ms starts additive selection. This raw-pointer heuristic does not verify that the first gesture was a tap or distinguish pointer identities and devices. A quick second pan can therefore begin selecting cells instead. `_suppressNextTap` is also set on modifier down and is normally cleared only by tap handling or scale start, so cancelled gestures deserve explicit coverage.

Track a recognized tap and its pointer/gesture lifecycle, or use gesture recognizers with explicit arbitration. Test a pan followed immediately by another nearby pan, cancelled modifier gestures, rapid clicks, and touch multi-pointer interactions. The existing viewport tests cover navigation and additive dragging but do not establish these cases.

### 4. Atlas cache identity depends on an external invalidation contract

**Correctness and API robustness risk.** `pattern_glyph_atlas_cache.dart:64-77` keys atlases only by font bucket and pixel ratio, although `appearances` determines their contents. The normal viewport clears the atlas for document, relevant style, and dependency changes (`pattern_viewport_render_state.dart:78-107`), which mitigates this for its current use. A different caller, or a future missed invalidation, can request different appearances with the same key and receive an old atlas; missing entries fall back to text, while changed appearances may remain absent from the atlas. Make the cache explicitly document-scoped and enforce its invalidation contract, or include an appearance generation/signature in the key. Add a same-size, changed-appearance test.

Atlas construction synchronously lays out all distinct document appearances and calls `toImageSync` (`pattern_glyph_atlas_cache.dart:87-150`); failed builds are not negatively cached, so repeated requests may repeat expensive work. The cache is capped by four images, not bytes: individual textures can approach 2048 by 2048 pixels, and picture display-list estimates do not represent all referenced image/GPU memory. Profile first-use latency and real memory on target devices, especially with large symbol sets and high pixel ratios.

### 5. Completion changes and rebuilds scale with the full progress set

`pattern_viewport_render_state.dart:112-149` checks the complete set on widget updates, copies it, creates the tile index, and constructs overview sets for all five block sizes whenever completion changes. `viewport_pattern_painter.dart:419-420` also compares sets when delegates change. This is safe for detecting in-place input changes at the index level, but can make individual edits and unrelated rebuilds expensive for large progress sets. Prefer an immutable progress snapshot with a revision and incremental index updates if profiling warrants it; preserve correct repaint invalidation when doing so.

### 6. Several paint and prefetch costs repeat on camera updates

- `viewport_pattern_painter.dart:111-123,297-319,381-405` recalculates bounds via getters and creates separate static tile recorders for replay, frame preparation, and prefetch. `pattern_viewport.dart:193-202` computes another snapshot for construction. Consider one frame-local snapshot and recorder, while retaining live camera values for notifier-driven paints.
- `pattern_tile_prefetch_coordinator.dart:67-97` enumerates and sorts the entire prefetch range on submission and creates keys twice. `renderLod` is accepted but unused in `submit`; the recorder already carries the effective LOD. Use a bounded candidate strategy only if measurements justify it, and remove or explain the redundant parameter.
- On settled cache misses, `viewport_pattern_painter_tiles.dart:18-43` imposes no synchronous recording limit. During zoom, cache reuse and writes are suspended and visible cells are drawn directly (`pattern_viewport_interaction.dart:345-382`). Both are reasonable tradeoffs but can produce expensive frames; benchmark cold open, settled zoom, and continuous zoom separately.
- Overview painting allocates summary lists, vertices and paths, and recalculates weighted colors on each paint (`viewport_pattern_painter_overview.dart:6-78,105-152`). Backstitch queries gather and sort candidate indexes, and always examine separately stored long segments (`pattern_symbol_render_cache.dart:112-153`). Region queries scan regions (`pattern_document.dart:157`). These are workload-dependent opportunities, not evidence that any one is the dominant cost.

### 7. Native resource accounting and ownership deserve stress coverage

`PatternTilePictureCache` correctly defers disposal of evicted pictures while leases are active, and `PatternStaticFrameReuse` retains leases for settled frames. Consequently, the cache's `estimatedBytes` is a limit on entries currently in the LRU, not a strict ceiling on all live native memory: evicted but leased pictures remain alive until release, and atlas images are separately managed. `PatternStaticTileResolution.release` disposes temporary pictures and relies on picture disposal being idempotent; its comment promises exactly-once release, but the resolution itself does not track release state (`pattern_static_tile_recorder.dart:63-67`). Add stress tests around eviction while retained, repeated release, invalidation/disposal with queued prefetch, and many scale/style changes; distinguish estimated display-list bytes from actual process and GPU memory in diagnostics.

### 8. Painter and viewport library boundaries remain highly coupled

`ViewportPatternPainter` has a broad constructor and coordinates five private extensions, rendering, caches, prefetch and retained-frame lifetimes (`viewport_pattern_painter.dart:28-82,297-368`). The `part` files can access all library-private members and cannot be understood or tested as independent modules. The viewport similarly exposes widget, gesture and cache state across its parts (`pattern_viewport.dart:30-31`). The split improved file size but did not fully isolate responsibilities.

Consider an immutable paint context and focused collaborators for static content, dynamic overlays, and scheduling; keep orchestration and ownership explicit. Extract only where it reduces dependencies, and preserve layer order and resource lifetimes. `PatternSymbolRenderCache` also combines symbol metadata, paints, overview colors, and backstitch indexing; separating those concerns would make invalidation easier to reason about.

### 9. Smaller maintainability and lifecycle observations

- `pattern_viewport.dart:172-193,303-338` mutates camera/layout state inside `LayoutBuilder`. `replaceCameraForLayout` intentionally avoids notifications, but this makes layout and controller lifecycle interdependent; test document replacement, resize and ruler changes while gestures or prefetch are active.
- `pattern_static_frame_reuse.dart:94-96` computes `retainedCamera.origin + (camera.origin - retainedCamera.origin)`, algebraically the current origin. Simplify it to clarify the transform.
- Canonical color parsing occurs in several renderer locations and workspace palette code. A shared presentation helper would reduce duplication, provided domain validation remains at the boundary.
- Several comments restate identifiers or lifecycle names instead of documenting invariants. The repository requires comments, but focus them on ownership, invalidation and non-obvious logic; keep the requirement while improving their usefulness.
- The canvas has gesture handling but no renderer-specific semantics or keyboard navigation in the reviewed viewport. If accessible exploration/editing is a product requirement, define a scalable semantic model for visible cells and actions; exposing every cell of a huge pattern at once would be impractical.

## Validation gaps and recommended sequence

The repository includes tests for camera behavior, viewport gestures, LOD, bounds, picture and glyph caches, prefetch, frame reuse, overlays, scale-bucket visuals and backstitches. These are useful focused checks; their existence does not prove the conditional failures above or establish end-to-end device performance. This review did not run `flutter test` or `flutter analyze`; repository instructions require elevated permissions for all Flutter and Dart commands.

1. Reproduce and fix completion repaint invalidation, with same-set mutation tests at detail and overview levels.
2. Exercise prefetch under cache pressure and add a termination/churn regression before choosing a policy.
3. Add interaction regressions for rapid consecutive gestures and cancellation, then adjust gesture arbitration as needed.
4. Establish atlas invalidation and resource-lifetime tests, including appearance changes and failed builds.
5. Profile representative dense, sparse, large, many-symbol, many-region and backstitch-heavy documents on target devices. Capture UI and raster frame times, cold and warm behavior, cache hit/eviction/rejection counts, queue depth, and native/GPU memory. Manually inspect zoom transitions, text sharpness, grid/document edges, progress and selection overlays, and accessibility.
6. Use those results to prioritize incremental progress indexes, prefetch work, and structural refactoring; do not infer an optimization ranking from static inspection alone.
