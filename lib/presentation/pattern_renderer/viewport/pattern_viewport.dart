import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../domain/pattern_document.dart';
import '../../../domain/pattern_grid.dart';
import '../../../domain/progress_models.dart';
import '../../../domain/value_objects.dart';
import '../../canonical_color.dart';
import 'pattern_camera.dart';
import 'completed_cell_tile_index.dart';
import 'selected_symbol_tile_index.dart';
import '../cache/pattern_glyph_atlas_cache.dart';
import '../cache/pattern_cell_image_cache.dart';
import '../cache/pattern_glyph_layout_cache.dart';
import '../cache/pattern_grid_geometry_cache.dart';
import '../cache/pattern_overview_density_cache.dart';
import '../cache/pattern_symbol_render_cache.dart';
import '../cache/pattern_tile_picture_cache.dart';
import '../painting/viewport_pattern_painter.dart';
import '../painting/viewport_ruler_painter.dart';
import '../tiles/pattern_static_frame_reuse.dart';
import '../tiles/pattern_tile_prefetch_coordinator.dart';
import 'pattern_interaction.dart';
import 'pattern_render_selection.dart';
import 'pattern_viewport_bounds.dart';
import 'pattern_viewport_controller.dart';
import 'render_lod.dart';

part 'pattern_viewport_interaction.dart';
part 'pattern_viewport_render_state.dart';

/// Interactive viewport that owns camera gestures and visible-only painting.
class PatternViewport extends StatefulWidget {
  /// Creates a viewport for an immutable normalized pattern document.
  const PatternViewport({
    required this.document,
    required this.settings,
    required this.selection,
    required this.completedCells,
    required this.interactionMode,
    required this.completionSelection,
    this.onSymbolSelected,
    this.onBackstitchSelected,
    this.onCompletionCellSelected,
    this.onCompletionCellAdded,
    this.onCompletionEditUnavailable,
    this.onInteraction,
    this.initialViewport,
    this.onViewportSettled,
    this.prefetchTileDistance =
        PatternViewportBounds.defaultPrefetchTileDistance,
    this.maximumSynchronousTileRecordingsDuringPan = 1,
    super.key,
  }) : assert(prefetchTileDistance >= 0),
       assert(maximumSynchronousTileRecordingsDuringPan >= 0);

  /// Pattern document displayed by the viewport.
  final PatternDocument document;

  /// Persisted visual settings applied without replacing camera state.
  final PatternRenderSettings settings;

  /// Ephemeral symbol selection highlighted without modifying pattern data.
  final PatternRenderSelection selection;

  /// Completed coordinates used by dynamic renderer overlays.
  final Set<GridCoordinate> completedCells;

  /// Active interpretation of taps inside the viewport.
  final PatternInteractionMode interactionMode;

  /// Exact cells selected for a pending completion action.
  final CompletionCellSelection completionSelection;

  /// Reports a tapped populated cell's symbol ID, or null for an empty cell.
  final ValueChanged<String?>? onSymbolSelected;

  /// Reports a selected backstitch, or null when a browse tap clears it.
  final ValueChanged<PatternRenderSelection>? onBackstitchSelected;

  /// Reports a populated coordinate tapped in completion-edit mode.
  final ValueChanged<GridCoordinate>? onCompletionCellSelected;

  /// Reports a populated coordinate crossed by an additive selection drag.
  final ValueChanged<GridCoordinate>? onCompletionCellAdded;

  /// Reports that completion editing requires a more legible zoom level.
  final VoidCallback? onCompletionEditUnavailable;

  /// Reports navigation or tap interaction so transient feedback can clear.
  final VoidCallback? onInteraction;

  /// Persisted camera snapshot restored after this viewport receives its size.
  final ViewportState? initialViewport;

  /// Reports a stable camera snapshot after pan or zoom input settles.
  final ValueChanged<ViewportState>? onViewportSettled;

  /// Number of source tiles expanded around paint bounds for cache warming.
  final int prefetchTileDistance;

  /// Maximum visible tile pictures recorded synchronously during a pan frame.
  final int maximumSynchronousTileRecordingsDuringPan;

  /// Creates the mutable camera state for this viewport.
  @override
  State<PatternViewport> createState() => _PatternViewportState();
}

/// Owns camera initialization, resizing, panning, and focal-point zoom.
class _PatternViewportState extends State<PatternViewport> {
  /// Renderer caches and document-derived indexes.
  late final _PatternViewportRenderState _renderState;

  /// Input handling for the current viewport.
  late final _PatternViewportInteraction _interaction;

  /// Camera notifier created after the viewport receives a layout size.
  PatternViewportController? _cameraController;

  /// Most recent non-empty viewport layout size.
  Size? _viewportSize;

  /// Creates document-specific renderer metadata before the first paint.
  @override
  void initState() {
    super.initState();
    _renderState = _PatternViewportRenderState(() => widget);
    _interaction = _PatternViewportInteraction(
      () => widget,
      () => _cameraController,
      () => _viewportSize,
      _renderState,
    );
    _renderState.initialize();
  }

  /// Releases cached native text layouts with the owning viewport.
  @override
  void dispose() {
    _interaction._wheelInteractionTimer?.cancel();
    _cameraController?.dispose();
    _renderState.dispose();
    super.dispose();
  }

  /// Invalidates native pictures when inherited theme or font inputs change.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _renderState.dependenciesChanged();
  }

  /// Resets the camera when a different document is placed in this viewport.
  @override
  void didUpdateWidget(covariant PatternViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document != widget.document) {
      _interaction._resetForDocumentChange();
      _cameraController?.dispose();
      _cameraController = null;
    }
    _renderState.update(oldWidget);
  }

  /// Builds a fixed-size custom painter behind pan and zoom gesture handling.
  @override
  Widget build(BuildContext context) {
    // Resolve painter colors from the active application theme.
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Layout can briefly report zero; retain finite camera geometry.
        final fullViewportSize = Size(
          math.max(1, constraints.maxWidth),
          math.max(1, constraints.maxHeight),
        );
        final showLeftRuler =
            widget.settings.showLeftRuler && widget.settings.showGrid;
        final showTopRuler =
            widget.settings.showTopRuler && widget.settings.showGrid;
        final leftRulerExtent = showLeftRuler
            ? ViewportRulerPainter.leftExtent
            : 0.0;
        final topRulerExtent = showTopRuler
            ? ViewportRulerPainter.topExtent
            : 0.0;
        final viewportSize = Size(
          math.max(1, fullViewportSize.width - leftRulerExtent),
          math.max(1, fullViewportSize.height - topRulerExtent),
        );
        _updateCameraForLayout(viewportSize);
        // Camera and bounds are immutable inputs for this paint pass.
        final cameraController = _cameraController!;
        final camera = cameraController.camera;
        final viewportBounds = PatternViewportBounds.calculate(
          camera: camera,
          viewportSize: viewportSize,
          dimensions: widget.document.grid.dimensions,
          prefetchTileDistance: widget.prefetchTileDistance,
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            if (showTopRuler || showLeftRuler)
              IgnorePointer(
                child: CustomPaint(
                  key: const ValueKey('pattern-viewport-rulers'),
                  painter: ViewportRulerPainter(
                    cameraController: cameraController,
                    dimensions: widget.document.grid.dimensions,
                    drawableSize: viewportSize,
                    showTopRuler: showTopRuler,
                    showLeftRuler: showLeftRuler,
                    rulerColor: ViewportRulerPainter.backgroundColor,
                    tickColor: colorFromCanonicalRgb(
                      widget.settings.gridColor.colorHex,
                    ),
                    labelColor: colors.onSurfaceVariant,
                  ),
                ),
              ),
            Positioned(
              left: leftRulerExtent,
              top: topRulerExtent,
              width: viewportSize.width,
              height: viewportSize.height,
              child: Listener(
                key: const ValueKey('pattern-viewport'),
                onPointerDown: _interaction._handlePointerDown,
                onPointerMove: _interaction._handlePointerMove,
                onPointerUp: _interaction._handlePointerUp,
                onPointerCancel: _interaction._handlePointerCancel,
                onPointerSignal: _interaction._handlePointerSignal,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onScaleStart: _interaction._handleScaleStart,
                  onScaleUpdate: _interaction._handleScaleUpdate,
                  onScaleEnd: _interaction._handleScaleEnd,
                  onTapUp:
                      widget.onSymbolSelected == null &&
                          widget.onBackstitchSelected == null &&
                          widget.onCompletionCellSelected == null
                      ? null
                      : _interaction._handleTapUp,
                  child: RepaintBoundary(
                    key: const ValueKey('pattern-render-boundary'),
                    child: CustomPaint(
                      key: const ValueKey('pattern-grid-canvas'),
                      painter: ViewportPatternPainter(
                        document: widget.document,
                        camera: camera,
                        visibleBounds: viewportBounds.paintBounds,
                        settings: widget.settings,
                        selection: widget.selection,
                        completedCells: _renderState._indexedCompletedCells,
                        completedCellTileIndex:
                            _renderState._completedCellTileIndex,
                        selectedSymbolTileIndex:
                            _renderState._selectedSymbolTileIndex,
                        completionSelection:
                            widget.completionSelection.coordinates,
                        surfaceColor: colors.surfaceContainerLowest,
                        regionColor: colors.primary,
                        completionSelectionColor: colors.primary,
                        glyphLayoutCache: _renderState._glyphLayoutCache,
                        glyphAtlasCache: _renderState._glyphAtlasCache,
                        devicePixelRatio: MediaQuery.devicePixelRatioOf(
                          context,
                        ),
                        glyphRendererGeneration:
                            _renderState._glyphRendererGeneration,
                        symbolRenderCache: _renderState._symbolRenderCache,
                        gridGeometryCache: _renderState._gridGeometryCache,
                        overviewDensityCache:
                            _renderState._overviewDensityCache,
                        tilePictureCache: _renderState._tilePictureCache,
                        cellImageCache: _renderState._cellImageCache,
                        tilePrefetchCoordinator:
                            _renderState._tilePrefetchCoordinator,
                        renderLod: cameraController.renderLod,
                        completedOverviewCoordinates:
                            _renderState._completedOverviewCoordinates,
                        pendingOverviewCoordinates:
                            _renderState._pendingOverviewCoordinates,
                        cameraController: cameraController,
                        viewportSize: viewportSize,
                        prefetchTileDistance: widget.prefetchTileDistance,
                        maximumSynchronousTileRecordingsDuringPan:
                            widget.maximumSynchronousTileRecordingsDuringPan,
                        staticFrameReuse: _renderState._staticFrameReuse,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// Initializes a fitted camera or clamps the existing camera after resize.
  void _updateCameraForLayout(Size viewportSize) {
    final cameraController = _cameraController;
    if (cameraController == null) {
      _cameraController = PatternViewportController(
        camera: _restoreCamera(viewportSize),
      );
    } else if (_viewportSize != viewportSize) {
      final currentCamera = cameraController.camera;
      // A larger layout can raise the fitted minimum scale.
      final minimumCellSize = PatternCamera.minimumCellSizeFor(
        dimensions: widget.document.grid.dimensions,
        viewportSize: viewportSize,
      );
      final maximumCellSize = PatternCamera.maximumCellSizeFor(
        dimensions: widget.document.grid.dimensions,
        viewportSize: viewportSize,
      );
      final layoutCamera = currentCamera.cellSize < minimumCellSize
          ? PatternCamera.fit(
              dimensions: widget.document.grid.dimensions,
              viewportSize: viewportSize,
            )
          : PatternCamera(
              cellSize: currentCamera.cellSize.clamp(
                minimumCellSize,
                maximumCellSize,
              ),
              origin: currentCamera.origin,
            ).clampTo(
              dimensions: widget.document.grid.dimensions,
              viewportSize: viewportSize,
            );
      cameraController.replaceCameraForLayout(layoutCamera);
    }
    _viewportSize = viewportSize;
  }

  /// Restores a saved grid-space camera or creates the documented fitted view.
  PatternCamera _restoreCamera(Size viewportSize) {
    final savedViewport = widget.initialViewport;
    final dimensions = widget.document.grid.dimensions;
    if (savedViewport == null) {
      return PatternCamera.fit(
        dimensions: dimensions,
        viewportSize: viewportSize,
      );
    }
    final minimumCellSize = PatternCamera.minimumCellSizeFor(
      dimensions: dimensions,
      viewportSize: viewportSize,
    );
    final cellSize = savedViewport.zoom
        .clamp(
          minimumCellSize,
          PatternCamera.maximumCellSizeFor(
            dimensions: dimensions,
            viewportSize: viewportSize,
          ),
        )
        .toDouble();
    final anchor = GridCoordinate(
      savedViewport.anchor.row.clamp(0, dimensions.rows - 1).toInt(),
      savedViewport.anchor.column.clamp(0, dimensions.columns - 1).toInt(),
    );
    final centeredOrigin = Offset(
      viewportSize.width / 2 - (anchor.column.toDouble() + 0.5) * cellSize,
      viewportSize.height / 2 - (anchor.row.toDouble() + 0.5) * cellSize,
    );
    final storedOrigin = Offset(
      savedViewport.panX * cellSize,
      savedViewport.panY * cellSize,
    );
    final storedAnchor = PatternCamera(
      cellSize: cellSize,
      origin: storedOrigin,
    ).screenToGrid(viewportSize.center(Offset.zero));
    // Preserve the exact saved pan only when it retains the saved center cell.
    final origin =
        storedAnchor.dx.floor() == anchor.column &&
            storedAnchor.dy.floor() == anchor.row
        ? storedOrigin
        : centeredOrigin;
    return PatternCamera(
      cellSize: cellSize,
      origin: origin,
    ).clampTo(dimensions: dimensions, viewportSize: viewportSize);
  }
}
