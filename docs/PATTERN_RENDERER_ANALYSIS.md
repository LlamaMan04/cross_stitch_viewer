# Pattern Renderer Analysis

This is a static review of the renderer as currently implemented. It describes code paths and repository tests; it does not claim device-level performance results. The renderer now includes the main mechanisms from the optimization work: sparse tile queries, multiple levels of detail, bounded picture and glyph caches, retained-frame reuse, cooperative prefetch, indexed and batched cell overlays, cached grid paths, overview summaries, and diagnostics.

## Current status

- **Sparse content queries:** `PatternGrid` supports tile-backed visible-cell and overview-summary queries. The painter limits normal cell work to the visible bounds.
- **Levels of detail:** `render_lod.dart` resolves overview, grid, and detail modes with hysteresis. Overview uses summarized tile data; grid mode omits glyphs; detail mode paints glyphs.
- **Static content caching:** Tile pictures are keyed by rendering inputs and held in bounded caches. Glyph pictures have a separate bounded cache and direct text-painting fallback. Frame reuse retains static layers during panning, while synchronous tile recording during a pan is limited.
- **Prefetch:** Nearby tiles are queued for post-frame recording with a per-frame work limit, duplicate suppression, stale-revision cancellation, and pan-direction prioritization. Candidate enumeration and sorting still cover the full prefetch range on each submission.
- **Dynamic overlays:** Completed cells use a tile index; selected-symbol cells use a document-derived thread-and-tile index. Cell rectangles are batched into paths by paint state. Backstitch queries use a shared coarse spatial index.
- **Grid:** `PatternGridGeometryCache` stores tile-aligned document-local paths by style, LOD, scale bucket, and document dimensions. It replays Dart path geometry; native-picture caching is not part of the implementation.
- **Bounds and diagnostics:** `PatternViewportBounds` is an immutable snapshot type with paint and prefetch ranges. Instrumentation is available for renderer activity. The viewport, painter, and prefetch coordination still derive bounds in their respective contexts rather than sharing one frame-wide snapshot.

These are implementation observations, not benchmark conclusions. Cache sizes, tile sizes, scale quantization, and prefetch settings need profiling on representative target devices before they can be called optimal.

## Maintainability findings

### `pattern_viewport.dart` remains a large stateful coordinator

At review time this file is about 900 lines. It owns widget construction and layout, camera lifecycle, gesture handling, hit testing, completion-selection drag behavior, cache invalidation, overview completion indexing, instrumentation setup, and painter construction. A `PatternViewportController` already owns camera notifications and LOD state, but the widget state still coordinates many other lifecycles.

Potential follow-up: extract interaction/selection handling and cache coordination behind focused collaborators, keeping widget layout and lifecycle in the widget.

### The painter is split into parts but remains centrally coupled

`viewport_pattern_painter.dart` uses Dart `part` files for cells, grid, overlays, overview, and tiles. This keeps individual source files smaller, but those extensions still share private painter state and the main `paint` method coordinates tile replay, direct drawing, overlays, grid, backstitches, prefetch, and frame capture.

Potential follow-up: consider separating coordination from rendering strategies if the painter continues to grow. The `part` split is a file organization choice, not independent module boundaries.

### `PatternSymbolRenderCache` has several responsibilities

It builds symbol and backstitch metadata, answers backstitch visibility queries, caches fill paints, parses colors, and calculates weighted average colors for overview rendering. These concerns could be separated if they become difficult to maintain, but that would be a structural cleanup rather than an identified correctness issue.

## Remaining optimization opportunities

### Backstitch visibility queries

`backstitchesIntersecting` gathers candidates from source tiles, deduplicates and restores document order, then checks their bounds. Both painting and viewport hit testing use this method. Segments spanning more than 256 tiles are checked separately to bound index memory; each query still allocates an unmodifiable result.

Potential follow-up: profile query time and index memory on patterns with many backstitches, including long segments and wide viewports.

### Prefetch candidate selection sorts the whole candidate set

`PatternTilePrefetchCoordinator.submit` enumerates candidates in the prefetch bounds, filters cached and queued keys, then sorts the remaining list. Recording is bounded per frame, but candidate generation and sorting are proportional to the full prefetch range. `renderLod` is accepted but not used in the coordinator; the recorder's cache key and rendering behavior already encode LOD.

Potential follow-up: use a bounded selection strategy or preserve ordering across nearby camera revisions if profiling identifies candidate preparation as material. Remove the unused parameter or use it to make the coordinator's contract explicit.

### Recorder and bounds work is repeated across a paint pass

The painter creates a static tile recorder for frame-reuse checks, creates another while preparing visible static tiles, and creates another when submitting prefetch. Each is short-lived configuration around shared document/cache inputs. Viewport bounds are similarly derived by widget, painter, and prefetch code paths.

Potential follow-up: pass one recorder and one immutable bounds snapshot through the paint and prefetch flow, provided lifecycle and camera-revision semantics remain clear.

### Glyph lookup remains per cell

Direct detail painting and static tile recording use glyph-picture caching with appearance and font-generation inputs, bounded storage, leased disposal, and a text-painting fallback. Each cell still resolves metadata and obtains a cache entry or lease individually.

Potential follow-up: group visible cells by repeated glyph appearance and share lookup work if profiling shows glyph lookup overhead is significant.

### Overview completion indexing revisits all completed coordinates

When completion data changes, the viewport rebuilds completion summaries across five overview block sizes. This is a full pass over the completion set, not an incremental update.

Potential follow-up: incremental updates may help if completion changes are frequent and the completion set is large.

## Duplication and correctness risks to keep in view

- `_indexCompletedOverviewCoordinates` and `_indexOverviewCoordinates` in `pattern_viewport.dart` contain effectively duplicated coordinate-to-tile indexing logic.
- Color parsing from canonical `#RRGGBB` values appears in multiple renderer locations and workspace palette code.
- Viewport and painter code each perform screen/grid coordinate conversions; a shared geometry helper could reduce boundary drift.
- `PatternViewport.build` invokes `_updateCameraForLayout` from the layout builder path. This couples layout evaluation to camera mutation and merits careful lifecycle review.
- The viewport accepts mutable completion sets. Some update decisions use identity, so in-place mutation can bypass change detection; callers should currently provide replacement sets when contents change.
- Frame-reuse transform code contains the expression `retainedCamera.origin + (camera.origin - retainedCamera.origin)`, which simplifies to `camera.origin` and can be written directly for clarity.

These points are cleanup or robustness risks found by static inspection; this document does not establish that they currently produce visible defects.

## Validation status and next steps

Repository tests cover focused renderer behavior such as backstitch rendering, completed-cell tile indexing, grid geometry caching, tile caching and reuse, glyph caching, viewport bounds, and LOD selection. Passing those tests does not establish frame time, memory pressure, or visual quality on target hardware. No saved device benchmark results are referenced here.

Recommended next steps:

1. Profile representative large and sparse patterns on target devices before tuning cache budgets, tile sizes, scale buckets, or prefetch distance.
2. Manually inspect native-picture scaling, text sharpness, document edges, empty cells, active gestures, and changes to style and font.
3. Profile the shared backstitch spatial index on realistic documents.
4. Consider the recorder/bounds reuse and maintainability refactors above after measuring their complexity and benefit.

## Overall assessment

The renderer has a substantially implemented optimization foundation and focused repository coverage. The strongest remaining known runtime cost is full-list backstitch filtering, followed by prefetch candidate generation/sorting and per-cell glyph lookup. The largest maintainability concern is the concentration of viewport lifecycle, interaction, indexing, and cache coordination in `pattern_viewport.dart`. Device performance and visual validation remain outstanding evidence, rather than conclusions this code review can supply.
