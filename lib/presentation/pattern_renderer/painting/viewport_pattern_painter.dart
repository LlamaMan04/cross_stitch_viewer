import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/pattern_document.dart';
import '../../../domain/pattern_grid.dart';
import '../../../domain/progress_models.dart';
import '../../../domain/value_objects.dart';
import '../../canonical_color.dart';
import '../cache/pattern_glyph_atlas_cache.dart';
import '../cache/pattern_cell_image_cache.dart';
import '../cache/pattern_glyph_layout_cache.dart';
import '../cache/pattern_grid_geometry_cache.dart';
import '../cache/pattern_overview_density_cache.dart';
import '../cache/pattern_scale_bucket.dart';
import '../cache/pattern_symbol_render_cache.dart';
import '../cache/pattern_tile_picture_cache.dart';
import '../tiles/pattern_static_frame_reuse.dart';
import '../tiles/pattern_static_tile_recorder.dart';
import '../tiles/pattern_tile_prefetch_coordinator.dart';
import '../viewport/pattern_camera.dart';
import '../viewport/completed_cell_tile_index.dart';
import '../viewport/pattern_render_selection.dart';
import '../viewport/selected_symbol_tile_index.dart';
import '../viewport/pattern_viewport_bounds.dart';
import '../viewport/pattern_viewport_controller.dart';
import '../viewport/render_lod.dart';

part 'parts/viewport_pattern_painter_cells.dart';
part 'parts/viewport_pattern_painter_grid.dart';
part 'parts/viewport_pattern_painter_overlays.dart';
part 'parts/viewport_pattern_painter_overview.dart';
part 'parts/viewport_pattern_painter_tiles.dart';

/// Paints only the pattern cells and rules intersecting visible grid bounds.
class ViewportPatternPainter extends CustomPainter {
  /// Creates a painter from immutable document, camera, bounds, and theme data.
  ViewportPatternPainter({
    required this.document,
    required PatternCamera camera,
    required GridBounds visibleBounds,
    required this.settings,
    required this.selection,
    required this.completedCells,
    CompletedCellTileIndex? completedCellTileIndex,
    SelectedSymbolTileIndex? selectedSymbolTileIndex,
    required this.completionSelection,
    required this.surfaceColor,
    required this.regionColor,
    required this.completionSelectionColor,
    required this.glyphLayoutCache,
    this.glyphAtlasCache,
    this.devicePixelRatio = 1,
    this.glyphRendererGeneration = 0,
    required this.symbolRenderCache,
    this.gridGeometryCache,
    PatternOverviewDensityCache? overviewDensityCache,
    required RenderLod renderLod,
    required this.completedOverviewCoordinates,
    this.pendingOverviewCoordinates,
    this.tilePictureCache,
    this.cellImageCache,
    this.tilePrefetchCoordinator,
    this.cameraController,
    this.viewportSize,
    this.prefetchTileDistance =
        PatternViewportBounds.defaultPrefetchTileDistance,
    this.maximumSynchronousTileRecordingsDuringPan = 1,
    this.staticFrameReuse,
  }) : overviewDensityCache =
           overviewDensityCache ?? PatternOverviewDensityCache(),
       completedCellTileIndex =
           completedCellTileIndex ?? CompletedCellTileIndex(completedCells),
       selectedSymbolTileIndex =
           selectedSymbolTileIndex ?? SelectedSymbolTileIndex(document),
       _staticGeometry = _StaticPaintGeometry(
         camera: camera,
         visibleBounds: visibleBounds,
         renderLod: renderLod,
       ),
       assert(
         (cameraController == null) == (viewportSize == null),
         'A notifier-driven painter requires its viewport size.',
       ),
       assert(prefetchTileDistance >= 0),
       assert(maximumSynchronousTileRecordingsDuringPan >= 0),
       super(repaint: cameraController);

  /// Normalized source document rendered by this painter.
  final PatternDocument document;

  /// Geometry used when no notifier-driven controller is supplied.
  final _StaticPaintGeometry _staticGeometry;

  /// Optional notifier supplying camera values without widget rebuilds.
  final PatternViewportController? cameraController;

  /// Fixed paint-surface size used for notifier-driven visible bounds.
  final Size? viewportSize;

  /// Number of source tiles expanded around the paint range for cache warming.
  final int prefetchTileDistance;

  /// Maximum visible tile pictures recorded synchronously in one pan frame.
  ///
  /// Additional cache misses paint directly and are warmed after the frame.
  final int maximumSynchronousTileRecordingsDuringPan;

  /// Viewport-owned leases used to replay the prior static layer while panning.
  final PatternStaticFrameReuse? staticFrameReuse;

  /// Camera used for the current interaction or direct painter invocation.
  PatternCamera get camera =>
      cameraController?.camera ?? _staticGeometry.camera;

  /// Camera corresponding to the most recently computed dynamic bounds.
  PatternCamera? _boundsCamera;

  /// Paint and prefetch ranges shared until the immutable camera changes.
  PatternViewportBounds? _cachedViewportBounds;

  /// Calculates dynamic bounds once for each camera value used by this painter.
  PatternViewportBounds? get _viewportBounds {
    final size = viewportSize;
    if (cameraController == null || size == null) return null;
    final currentCamera = camera;
    if (_cachedViewportBounds == null || _boundsCamera != currentCamera) {
      _boundsCamera = currentCamera;
      _cachedViewportBounds = PatternViewportBounds.calculate(
        camera: currentCamera,
        viewportSize: size,
        dimensions: document.grid.dimensions,
        prefetchTileDistance: prefetchTileDistance,
      );
    }
    return _cachedViewportBounds;
  }

  /// Current document-clamped grid range that this painter may draw.
  GridBounds get paintBounds =>
      _viewportBounds?.paintBounds ?? _staticGeometry.visibleBounds;

  /// Current paint range retained for existing renderer consumers.
  GridBounds get visibleBounds => paintBounds;

  /// Persisted visual switches and colors for this paint pass.
  final PatternRenderSettings settings;

  /// Ephemeral symbol selection highlighted during this paint pass.
  final PatternRenderSelection selection;

  /// Completed grid coordinates used by dynamic cell overlays.
  final Set<GridCoordinate> completedCells;

  /// Tile-local completed coordinates used to avoid scanning visible stitches.
  final CompletedCellTileIndex completedCellTileIndex;

  /// Document-derived matching cells grouped by thread and source tile.
  final SelectedSymbolTileIndex selectedSymbolTileIndex;

  /// Exact coordinates selected for a pending completion action.
  final Set<GridCoordinate> completionSelection;

  /// Background color used for the viewport and empty cells.
  final Color surfaceColor;

  /// Theme color used for enabled source-region outlines.
  final Color regionColor;

  /// Primary application color used by completion-selection overlays.
  final Color completionSelectionColor;

  /// Shared glyph layouts retained across otherwise short-lived painters.
  final PatternGlyphLayoutCache glyphLayoutCache;

  /// Raster glyph atlases shared by this viewport.
  final PatternGlyphAtlasCache? glyphAtlasCache;

  /// Device pixels per logical pixel used to rasterize atlas images.
  final double devicePixelRatio;

  /// Generation that distinguishes pictures recorded before a font change.
  final int glyphRendererGeneration;

  /// Parsed symbol colors and fill paints shared across viewport painters.
  final PatternSymbolRenderCache symbolRenderCache;

  /// Document glyph appearances shared by tile and direct painting.
  late final Map<String, PatternAtlasAppearance> _glyphAppearances =
      Map<String, PatternAtlasAppearance>.unmodifiable({
        for (final symbol in document.symbols)
          symbol.id: (
            glyph: symbol.displayGlyph,
            foreground:
                _staticCellBackground(symbolRenderCache.metadataFor(symbol.id)!)
                        .computeLuminance() >
                    0.45
                ? Colors.black87
                : Colors.white,
          ),
      });

  /// Shared bounded cache of translation-invariant grid paths.
  final PatternGridGeometryCache? gridGeometryCache;

  /// Translation-independent overview meshes shared across viewport paints.
  final PatternOverviewDensityCache overviewDensityCache;

  /// Shared bounded cache that survives short-lived painter delegates.
  final PatternTilePictureCache? tilePictureCache;

  /// Compact color images shared by grid-mode viewport frames.
  final PatternCellImageCache? cellImageCache;

  /// Viewport-owned coordinator that warms nearby static tile pictures.
  final PatternTilePrefetchCoordinator? tilePrefetchCoordinator;

  /// Detail level retained by the camera controller across paint frames.
  RenderLod get renderLod =>
      cameraController?.renderLod ?? _staticGeometry.renderLod;

  /// Completed summary blocks indexed by every supported overview resolution.
  final Map<int, Set<PatternTileCoordinate>> completedOverviewCoordinates;

  /// Optional pre-indexed pending completion blocks by overview resolution.
  final Map<int, Set<PatternTileCoordinate>>? pendingOverviewCoordinates;

  /// Completed-cell color and opacity resolved once for this paint delegate.
  late final Color _completedOverlayColor = colorFromCanonicalRgb(
    settings.completedCellColor.colorHex,
  ).withValues(alpha: settings.completedCellOpacity);

  /// Paint reused for every completed-cell overlay in this delegate.
  late final Paint _completedOverlayPaint = Paint()
    ..color = _completedOverlayColor;

  /// Parsed grid color shared by every rule-class paint in this delegate.
  late final Color _gridColor = colorFromCanonicalRgb(
    settings.gridColor.colorHex,
  );

  /// Paint reused for the path containing every visible minor grid rule.
  late final Paint _minorGridPaint = Paint()
    ..color = _gridColor
    ..style = PaintingStyle.stroke;

  /// Paint reused for the path containing every visible ten-cell grid rule.
  late final Paint _majorGridPaint = Paint()
    ..color = _gridColor
    ..style = PaintingStyle.stroke;

  /// Paint reused for the path containing visible document-edge rules.
  late final Paint _outsideGridPaint = Paint()
    ..color = _gridColor
    ..style = PaintingStyle.stroke;

  /// Paint that applies overview cross-fade opacity to cached vertex colors.
  late final Paint _overviewDensityPaint = Paint()..color = Colors.white;

  /// Bounds associated with the current cached visible-cell snapshot.
  GridBounds? _cachedCellBounds;

  /// Populated cells cached for all layers in the current visible range.
  List<StitchCell>? _cachedVisibleCells;

  /// Visible cells materialized once and refreshed only when bounds change.
  List<StitchCell> get _visibleCells {
    final currentBounds = visibleBounds;
    if (_cachedCellBounds != currentBounds || _cachedVisibleCells == null) {
      _cachedCellBounds = currentBounds;
      _cachedVisibleCells = List<StitchCell>.unmodifiable(
        document.grid.cellsIntersecting(currentBounds),
      );
    }
    return _cachedVisibleCells!;
  }

  /// Bounds associated with the current cached backstitch snapshot.
  GridBounds? _cachedBackstitchBounds;

  /// Immutable visible backstitches shared by all backstitch layers.
  List<BackstitchRenderMetadata>? _cachedBackstitches;

  /// Returns the current visible segment snapshot without scanning at overview.
  List<BackstitchRenderMetadata> get visibleBackstitches {
    if (renderLod == RenderLod.overview) return const [];
    final bounds = visibleBounds;
    if (_cachedBackstitchBounds != bounds || _cachedBackstitches == null) {
      _cachedBackstitchBounds = bounds;
      _cachedBackstitches = symbolRenderCache.backstitchesIntersecting(bounds);
    }
    return _cachedBackstitches!;
  }

  /// Minimum screen-space backstitch width, exceeding major grid rules.
  static const double minimumBackstitchStrokeWidth = 2.5;

  /// Maximum screen-space backstitch width at high zoom.
  static const double maximumBackstitchStrokeWidth = 6;

  /// Fraction of a cell used to size backstitch strokes.
  static const double backstitchStrokeScale = 0.1;

  /// Current bounded screen-space width of backstitch strokes.
  double get backstitchStrokeWidth => (camera.cellSize * backstitchStrokeScale)
      .clamp(minimumBackstitchStrokeWidth, maximumBackstitchStrokeWidth);

  /// Completed populated cells intersecting the current visible bounds.
  Iterable<StitchCell> get completedVisibleCells sync* {
    for (final coordinate in completedCellTileIndex.coordinatesIntersecting(
      visibleBounds,
    )) {
      final cell = document.grid.cellAt(coordinate);
      if (cell != null) yield cell;
    }
  }

  /// Matching visible cells used by selection painting and focused tests.
  Iterable<StitchCell> get selectedVisibleCells sync* {
    if (renderLod == RenderLod.overview) return;
    final selectedThreadId = selection.hasSymbolSelection
        ? selection.threadId
        : null;
    if (selectedThreadId == null) return;
    for (final cell in selectedSymbolTileIndex.cellsForThreadIntersecting(
      selectedThreadId,
      visibleBounds,
    )) {
      final isExcludedCompletedCell =
          !settings.includeCompletedCellsInSelection &&
          completedCells.contains(cell.coordinate);
      if (!isExcludedCompletedCell) {
        yield cell;
      }
    }
  }

  /// Paints the visible document background, cells, glyphs, and grid rules.
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = surfaceColor);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    _paintDocumentBackground(canvas);
    if (renderLod == RenderLod.overview) {
      _paintOverviewTiles(canvas);
    }
    final recorder = createStaticTileRecorder();
    final reuse = staticFrameReuse;
    final canReplayRetainedFrame =
        cameraController?.interactionState ==
            PatternViewportInteractionState.panning &&
        recorder != null &&
        reuse?.canReplay(recorder: recorder, camera: camera) == true;
    final retainedCoordinates = canReplayRetainedFrame
        ? reuse!.coordinatesIntersecting(visibleBounds)
        : const <PatternTileCoordinate>{};
    final staticTileFrame = tilePictureCache == null
        ? null
        : _prepareStaticTileFrame(
            recorder: recorder,
            excludedCoordinates: retainedCoordinates,
          );
    try {
      if (canReplayRetainedFrame) {
        reuse!.paintLayer(
          canvas: canvas,
          camera: camera,
          bounds: visibleBounds,
          dimensions: document.grid.dimensions,
          pictureFor: (pictures) => pictures.fillPicture,
        );
      }
      if (renderLod == RenderLod.grid &&
          cellImageCache != null &&
          cameraController != null) {
        _paintCellImages(canvas);
      } else if (staticTileFrame == null) {
        _paintCellFills(canvas);
      } else {
        staticTileFrame.paintFills(canvas, this);
      }
      if (settings.showCompletedCellOverlay) _paintCompletedCells(canvas);
      _paintSelectedSymbol(canvas);
      _paintCompletionSelection(canvas);
      if (staticTileFrame == null) {
        _paintGlyphs(canvas);
      } else {
        staticTileFrame.paintGlyphs(canvas, this);
      }
      if (canReplayRetainedFrame) {
        reuse!.paintLayer(
          canvas: canvas,
          camera: camera,
          bounds: visibleBounds,
          dimensions: document.grid.dimensions,
          pictureFor: (pictures) => pictures.glyphPicture,
        );
      }
      if (settings.showGrid) _paintGrid(canvas);
      if (settings.showRegions) _paintRegions(canvas);
      _paintBackstitches(canvas);
      _submitTilePrefetch(recorder);
      canvas.restore();
      if (recorder != null &&
          cameraController?.interactionState ==
              PatternViewportInteractionState.settled) {
        reuse?.capture(
          coordinates: staticTileFrame?.coordinates ?? const [],
          recorder: recorder,
          camera: camera,
        );
      }
    } finally {
      staticTileFrame?.release();
    }
  }

  /// Theme-derived color used to overlay exact completion-cell selections.
  Color get completionSelectionOverlayColor {
    final overlayOpacity = math.max(0.55, settings.completedCellOpacity);
    return completionSelectionColor.withValues(alpha: overlayOpacity);
  }

  /// Defers nearby static tile recordings until after this frame is complete.
  void _submitTilePrefetch(PatternStaticTileRecorder? recorder) {
    final coordinator = tilePrefetchCoordinator;
    final cache = tilePictureCache;
    final controller = cameraController;
    final bounds = _viewportBounds;
    if (coordinator == null ||
        cache == null ||
        controller == null ||
        bounds == null ||
        recorder == null) {
      return;
    }
    coordinator.submit(
      camera: camera,
      renderLod: renderLod,
      bounds: bounds,
      revision: controller.cameraRevision,
      recorder: recorder,
      requestRepaint: controller.requestRepaint,
    );
  }

  /// Repaints when any visible rendering input changes.
  @override
  bool shouldRepaint(ViewportPatternPainter oldDelegate) =>
      oldDelegate.document != document ||
      oldDelegate.cameraController != cameraController ||
      oldDelegate.camera != camera ||
      oldDelegate.visibleBounds != visibleBounds ||
      oldDelegate.settings != settings ||
      oldDelegate.selection != selection ||
      !setEquals(oldDelegate.completedCells, completedCells) ||
      !setEquals(oldDelegate.completionSelection, completionSelection) ||
      oldDelegate.renderLod != renderLod ||
      oldDelegate.surfaceColor != surfaceColor ||
      oldDelegate.regionColor != regionColor ||
      oldDelegate.completionSelectionColor != completionSelectionColor ||
      oldDelegate.glyphRendererGeneration != glyphRendererGeneration;
}

/// Groups fixed geometry for direct, non-notifier painter use.
class _StaticPaintGeometry {
  /// Creates one immutable direct-paint geometry snapshot.
  const _StaticPaintGeometry({
    required this.camera,
    required this.visibleBounds,
    required this.renderLod,
  });

  /// Camera supplied when the painter was constructed.
  final PatternCamera camera;

  /// Half-open bounds supplied when the painter was constructed.
  final GridBounds visibleBounds;

  /// Detail level supplied when the painter was constructed.
  final RenderLod renderLod;
}
