import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../domain/pattern_document.dart';
import '../../../domain/pattern_grid.dart';
import '../../../domain/progress_models.dart';
import '../../../domain/value_objects.dart';
import 'pattern_camera.dart';
import 'completed_cell_tile_index.dart';
import 'selected_symbol_tile_index.dart';
import '../cache/pattern_glyph_layout_cache.dart';
import '../cache/pattern_glyph_picture_cache.dart';
import '../cache/pattern_grid_geometry_cache.dart';
import '../cache/pattern_symbol_render_cache.dart';
import '../cache/pattern_tile_picture_cache.dart';
import '../diagnostics/pattern_render_instrumentation.dart';
import '../painting/viewport_pattern_painter.dart';
import '../painting/viewport_ruler_painter.dart';
import '../tiles/pattern_static_frame_reuse.dart';
import '../tiles/pattern_tile_prefetch_coordinator.dart';
import 'pattern_interaction.dart';
import 'pattern_render_selection.dart';
import 'pattern_viewport_bounds.dart';
import 'pattern_viewport_controller.dart';
import 'render_lod.dart';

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
  /// Glyph layouts shared by every painter created for this viewport.
  final PatternGlyphLayoutCache _glyphLayoutCache = PatternGlyphLayoutCache();

  /// Recorded glyph display lists shared by short-lived viewport painters.
  final PatternGlyphPictureCache _glyphPictureCache =
      PatternGlyphPictureCache();

  /// Grid paths shared across short-lived painters during same-scale panning.
  final PatternGridGeometryCache _gridGeometryCache =
      PatternGridGeometryCache();

  /// Increments whenever inherited font or renderer inputs invalidate glyphs.
  int _glyphRendererGeneration = 0;

  /// Static tile display lists shared by every painter for this viewport.
  final PatternTilePictureCache _tilePictureCache = PatternTilePictureCache();

  /// Retained settled pictures that may be translated during an active pan.
  final PatternStaticFrameReuse _staticFrameReuse = PatternStaticFrameReuse();

  /// Cooperative warmer for source tiles just beyond the visible viewport.
  final PatternTilePrefetchCoordinator _tilePrefetchCoordinator =
      PatternTilePrefetchCoordinator();

  /// Parsed symbol colors and fill paints shared across viewport painters.
  late PatternSymbolRenderCache _symbolRenderCache;

  /// Optional debug-only sink for renderer counters and frame timings.
  PatternRenderInstrumentation? _instrumentation;

  /// Debounces wheel zoom before allowing a settling cache-population frame.
  Timer? _wheelInteractionTimer;

  /// Whether dependency-driven cache invalidation passed its initial call.
  bool _dependenciesInitialized = false;

  /// Summary blocks containing completion at every overview resolution.
  late Map<int, Set<PatternTileCoordinate>> _completedOverviewCoordinates;

  /// Immutable source-tile index rebuilt only after completed coordinates change.
  late CompletedCellTileIndex _completedCellTileIndex;

  /// Immutable document index queried by transient selected-symbol overlays.
  late SelectedSymbolTileIndex _selectedSymbolTileIndex;

  /// Defensive completed-coordinate snapshot used to detect in-place mutation.
  late Set<GridCoordinate> _indexedCompletedCells;

  /// Summary blocks containing pending completion selections by resolution.
  late Map<int, Set<PatternTileCoordinate>> _pendingOverviewCoordinates;

  /// Camera notifier created after the viewport receives a layout size.
  PatternViewportController? _cameraController;

  /// Camera snapshot captured at the start of a scale gesture.
  PatternCamera? _gestureStartCamera;

  /// Focal point captured at the start of a scale gesture.
  Offset _gestureStartFocalPoint = Offset.zero;

  /// Relative scale change required before a scale gesture becomes zooming.
  ///
  /// Touch recognizers can report minute scale changes during ordinary drags.
  /// Keeping this tolerance above that noise preserves cached-picture reuse for
  /// same-scale pans while still reacting before a visible zoom is apparent.
  static const double _zoomScaleTolerance = 0.005;

  /// Pointer currently driving an additive completion-selection drag.
  int? _selectionDragPointer;

  /// Coordinates already reported during the current additive drag.
  final Set<GridCoordinate> _selectionDragCoordinates = <GridCoordinate>{};

  /// Last local pointer position sampled by the additive drag.
  Offset? _selectionDragLastPosition;

  /// Whether zoom guidance was already reported for the active drag.
  bool _selectionDragUnavailableReported = false;

  /// Prevents a modifier click from being handled again as a normal tap.
  bool _suppressNextTap = false;

  /// Release time of the most recent unmodified tap or click.
  Duration? _lastTapTime;

  /// Release position of the most recent unmodified tap or click.
  Offset? _lastTapPosition;

  /// Most recent non-empty viewport layout size.
  Size? _viewportSize;

  /// Creates document-specific renderer metadata before the first paint.
  @override
  void initState() {
    super.initState();
    _symbolRenderCache = PatternSymbolRenderCache(widget.document);
    _selectedSymbolTileIndex = SelectedSymbolTileIndex(widget.document);
    _instrumentation = PatternRenderInstrumentation.createIfEnabled();
    _instrumentation?.attach();
    _replaceCompletedCellIndexes(widget.completedCells);
    _pendingOverviewCoordinates = _indexOverviewCoordinates(
      widget.completionSelection.coordinates,
    );
  }

  /// Releases cached native text layouts with the owning viewport.
  @override
  void dispose() {
    _wheelInteractionTimer?.cancel();
    _instrumentation?.dispose();
    _cameraController?.dispose();
    _staticFrameReuse.clear();
    _tilePictureCache.dispose();
    _tilePrefetchCoordinator.dispose();
    _glyphLayoutCache.dispose();
    _glyphPictureCache.dispose();
    _gridGeometryCache.dispose();
    super.dispose();
  }

  /// Invalidates native pictures when inherited theme or font inputs change.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_dependenciesInitialized) {
      _tilePictureCache.clear();
      _staticFrameReuse.clear();
      _glyphLayoutCache.clear();
      _glyphPictureCache.clear();
      _gridGeometryCache.clear();
      _glyphRendererGeneration++;
      _tilePrefetchCoordinator.invalidate();
    }
    _dependenciesInitialized = true;
  }

  /// Resets the camera when a different document is placed in this viewport.
  @override
  void didUpdateWidget(covariant PatternViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document != widget.document) {
      _cameraController?.dispose();
      _cameraController = null;
      _gestureStartCamera = null;
      _symbolRenderCache = PatternSymbolRenderCache(widget.document);
      _selectedSymbolTileIndex = SelectedSymbolTileIndex(widget.document);
      _staticFrameReuse.clear();
      _tilePictureCache.clear();
      _glyphPictureCache.clear();
      _gridGeometryCache.clear();
      _tilePrefetchCoordinator.invalidate();
    } else if (_staticTilePictureSettingsChanged(oldWidget.settings)) {
      // Only static fills and glyph contrast require picture invalidation.
      _staticFrameReuse.clear();
      _tilePictureCache.clear();
      _glyphPictureCache.clear();
      _tilePrefetchCoordinator.invalidate();
    }
    if (_gridGeometrySettingsChanged(oldWidget.settings)) {
      _gridGeometryCache.clear();
    }
    if (oldWidget.document != widget.document ||
        !_completedCellsMatch(widget.completedCells)) {
      _replaceCompletedCellIndexes(widget.completedCells);
    }
    if (oldWidget.completionSelection != widget.completionSelection) {
      _pendingOverviewCoordinates = _indexOverviewCoordinates(
        widget.completionSelection.coordinates,
      );
    }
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
                    tickColor: _gridColor(widget.settings.gridColor.colorHex),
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
                onPointerDown: _handlePointerDown,
                onPointerMove: _handlePointerMove,
                onPointerUp: _handlePointerUp,
                onPointerCancel: _handlePointerCancel,
                onPointerSignal: _handlePointerSignal,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onScaleStart: _handleScaleStart,
                  onScaleUpdate: _handleScaleUpdate,
                  onScaleEnd: _handleScaleEnd,
                  onTapUp:
                      widget.onSymbolSelected == null &&
                          widget.onBackstitchSelected == null &&
                          widget.onCompletionCellSelected == null
                      ? null
                      : _handleTapUp,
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
                        completedCells: widget.completedCells,
                        completedCellTileIndex: _completedCellTileIndex,
                        selectedSymbolTileIndex: _selectedSymbolTileIndex,
                        completionSelection:
                            widget.completionSelection.coordinates,
                        surfaceColor: colors.surfaceContainerLowest,
                        regionColor: colors.primary,
                        completionSelectionColor: colors.primary,
                        glyphLayoutCache: _glyphLayoutCache,
                        glyphPictureCache: _glyphPictureCache,
                        glyphRendererGeneration: _glyphRendererGeneration,
                        symbolRenderCache: _symbolRenderCache,
                        gridGeometryCache: _gridGeometryCache,
                        tilePictureCache: _tilePictureCache,
                        tilePrefetchCoordinator: _tilePrefetchCoordinator,
                        renderLod: cameraController.renderLod,
                        completedOverviewCoordinates:
                            _completedOverviewCoordinates,
                        pendingOverviewCoordinates: _pendingOverviewCoordinates,
                        cameraController: cameraController,
                        viewportSize: viewportSize,
                        prefetchTileDistance: widget.prefetchTileDistance,
                        maximumSynchronousTileRecordingsDuringPan:
                            widget.maximumSynchronousTileRecordingsDuringPan,
                        staticFrameReuse: _staticFrameReuse,
                        onBatchMetrics: _instrumentation?.recordPaint,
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

  /// Replaces completion-derived indexes from a defensive progress snapshot.
  void _replaceCompletedCellIndexes(Set<GridCoordinate> completedCells) {
    _indexedCompletedCells = Set<GridCoordinate>.unmodifiable(completedCells);
    _completedCellTileIndex = CompletedCellTileIndex(_indexedCompletedCells);
    _completedOverviewCoordinates = _indexCompletedOverviewCoordinates(
      _indexedCompletedCells,
    );
  }

  /// Whether [completedCells] matches the snapshot backing completion indexes.
  bool _completedCellsMatch(Set<GridCoordinate> completedCells) =>
      _indexedCompletedCells.length == completedCells.length &&
      _indexedCompletedCells.containsAll(completedCells);

  /// Indexes completed coordinates at every supported overview resolution.
  Map<int, Set<PatternTileCoordinate>> _indexCompletedOverviewCoordinates(
    Set<GridCoordinate> completedCells,
  ) => Map<int, Set<PatternTileCoordinate>>.unmodifiable({
    for (final blockSize in PatternGrid.overviewBlockSizes)
      blockSize: Set<PatternTileCoordinate>.unmodifiable(
        completedCells.map(
          (coordinate) => PatternTileCoordinate(
            coordinate.row ~/ blockSize,
            coordinate.column ~/ blockSize,
          ),
        ),
      ),
  });

  /// Indexes coordinates into every supported overview resolution.
  Map<int, Set<PatternTileCoordinate>> _indexOverviewCoordinates(
    Set<GridCoordinate> coordinates,
  ) => Map<int, Set<PatternTileCoordinate>>.unmodifiable({
    for (final blockSize in PatternGrid.overviewBlockSizes)
      blockSize: Set<PatternTileCoordinate>.unmodifiable(
        coordinates.map(
          (coordinate) => PatternTileCoordinate(
            coordinate.row ~/ blockSize,
            coordinate.column ~/ blockSize,
          ),
        ),
      ),
  });

  /// Whether changed settings alter recorded tile picture output.
  bool _staticTilePictureSettingsChanged(PatternRenderSettings oldSettings) =>
      oldSettings.showCellColor != widget.settings.showCellColor ||
      oldSettings.cellColorOpacity != widget.settings.cellColorOpacity ||
      oldSettings.showSymbols != widget.settings.showSymbols;

  /// Whether changed settings alter cached grid geometry or paint styling.
  bool _gridGeometrySettingsChanged(PatternRenderSettings oldSettings) =>
      oldSettings.showGrid != widget.settings.showGrid ||
      oldSettings.gridColor != widget.settings.gridColor;

  /// Converts a persisted `#RRGGBB` grid preset into an opaque Flutter color.
  Color _gridColor(String colorHex) =>
      Color(int.parse('FF${colorHex.substring(1)}', radix: 16));

  /// Converts a tap into a backstitch or populated cell selection.
  void _handleTapUp(TapUpDetails details) {
    if (_suppressNextTap) {
      _suppressNextTap = false;
      return;
    }
    widget.onInteraction?.call();
    final camera = _cameraController?.camera;
    if (camera == null) return;
    if (_cameraController?.renderLod == RenderLod.overview) return;
    if (widget.interactionMode == PatternInteractionMode.editCompletion &&
        camera.cellSize < 12) {
      widget.onCompletionEditUnavailable?.call();
      return;
    }
    if (widget.interactionMode == PatternInteractionMode.browse) {
      final segment = _nearestBackstitchAt(details.localPosition, camera);
      if (segment != null) {
        widget.onBackstitchSelected?.call(
          PatternRenderSelection().selectBackstitch(
            segment.definition.id,
            segment.threadId,
          ),
        );
        return;
      }
    }
    final gridPoint = camera.screenToGrid(details.localPosition);
    final coordinate = GridCoordinate(
      gridPoint.dy.floor(),
      gridPoint.dx.floor(),
    );
    if (!widget.document.grid.dimensions.contains(coordinate)) {
      if (widget.interactionMode == PatternInteractionMode.browse) {
        widget.onSymbolSelected?.call(null);
        widget.onBackstitchSelected?.call(const PatternRenderSelection());
      }
      return;
    }
    final cell = widget.document.grid.cellAt(coordinate);
    if (widget.interactionMode == PatternInteractionMode.editCompletion) {
      if (cell != null) widget.onCompletionCellSelected?.call(coordinate);
      return;
    }
    if (cell == null) {
      widget.onBackstitchSelected?.call(const PatternRenderSelection());
    }
    widget.onSymbolSelected?.call(cell?.symbolId);
  }

  /// Returns the nearest visible segment within a touch-friendly tolerance.
  BackstitchRenderMetadata? _nearestBackstitchAt(
    Offset point,
    PatternCamera camera,
  ) {
    final viewportSize = _viewportSize;
    if (viewportSize == null) return null;
    final bounds = camera.visibleBounds(
      viewportSize: viewportSize,
      dimensions: widget.document.grid.dimensions,
    );
    final strokeWidth =
        (camera.cellSize * ViewportPatternPainter.backstitchStrokeScale).clamp(
          ViewportPatternPainter.minimumBackstitchStrokeWidth,
          ViewportPatternPainter.maximumBackstitchStrokeWidth,
        );
    final tolerance = math.max(12.0, strokeWidth / 2 + 6);
    BackstitchRenderMetadata? nearest;
    var nearestDistance = tolerance;
    for (final line in _symbolRenderCache.backstitchesIntersecting(bounds)) {
      final start = camera.gridToScreen(
        row: line.segment.start.row,
        column: line.segment.start.column,
      );
      final end = camera.gridToScreen(
        row: line.segment.end.row,
        column: line.segment.end.column,
      );
      final direction = end - start;
      final lengthSquared = direction.distanceSquared;
      final progress = lengthSquared == 0
          ? 0.0
          : (((point - start).dx * direction.dx +
                        (point - start).dy * direction.dy) /
                    lengthSquared)
                .clamp(0.0, 1.0)
                .toDouble();
      final distance = (point - (start + direction * progress)).distance;
      if (distance < nearestDistance) {
        nearest = line;
        nearestDistance = distance;
      }
    }
    return nearest;
  }

  /// Begins an additive drag for a modifier or nearby second tap/click.
  void _handlePointerDown(PointerDownEvent event) {
    if (widget.interactionMode != PatternInteractionMode.editCompletion) {
      return;
    }
    if (_isSelectionModifierPressed) {
      _suppressNextTap = true;
      _beginSelectionDrag(event.pointer, event.localPosition);
      return;
    }
    {
      final lastTapTime = _lastTapTime;
      final lastTapPosition = _lastTapPosition;
      final isTimelySecondTap =
          lastTapTime != null &&
          event.timeStamp - lastTapTime <= const Duration(milliseconds: 300);
      final isNearbySecondTap =
          lastTapPosition != null &&
          (event.localPosition - lastTapPosition).distance <= 48;
      if (isTimelySecondTap && isNearbySecondTap) {
        _lastTapTime = null;
        _lastTapPosition = null;
        _beginSelectionDrag(event.pointer, event.localPosition);
      }
    }
  }

  /// Whether Control or Command is held for additive selection.
  bool get _isSelectionModifierPressed {
    final pressedKeys = HardwareKeyboard.instance.logicalKeysPressed;
    return pressedKeys.contains(LogicalKeyboardKey.controlLeft) ||
        pressedKeys.contains(LogicalKeyboardKey.controlRight) ||
        pressedKeys.contains(LogicalKeyboardKey.metaLeft) ||
        pressedKeys.contains(LogicalKeyboardKey.metaRight);
  }

  /// Starts one additive drag and reports its initial populated cell.
  void _beginSelectionDrag(int pointer, Offset localPosition) {
    widget.onInteraction?.call();
    _selectionDragPointer = pointer;
    _selectionDragCoordinates.clear();
    _selectionDragLastPosition = localPosition;
    _selectionDragUnavailableReported = false;
    _addCompletionCellAt(localPosition);
  }

  /// Adds newly crossed populated cells while the selection pointer moves.
  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _selectionDragPointer) return;
    final previousPosition = _selectionDragLastPosition;
    final camera = _cameraController?.camera;
    if (previousPosition == null || camera == null) return;
    final distance = (event.localPosition - previousPosition).distance;
    final sampleCount = math.max(1, (distance / (camera.cellSize / 2)).ceil());
    for (var sample = 1; sample <= sampleCount; sample++) {
      _addCompletionCellAt(
        Offset.lerp(
          previousPosition,
          event.localPosition,
          sample / sampleCount,
        )!,
      );
    }
    _selectionDragLastPosition = event.localPosition;
  }

  /// Ends the active additive drag after its pointer is released.
  void _handlePointerUp(PointerUpEvent event) {
    final endedSelectionDrag = event.pointer == _selectionDragPointer;
    if (endedSelectionDrag) _endSelectionDrag();
    if (!endedSelectionDrag &&
        widget.interactionMode == PatternInteractionMode.editCompletion) {
      _lastTapTime = event.timeStamp;
      _lastTapPosition = event.localPosition;
    }
  }

  /// Ends the active additive drag after its pointer is cancelled.
  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer == _selectionDragPointer) _endSelectionDrag();
    _lastTapTime = null;
    _lastTapPosition = null;
  }

  /// Clears transient state belonging to an additive drag.
  void _endSelectionDrag() {
    _selectionDragPointer = null;
    _selectionDragCoordinates.clear();
    _selectionDragLastPosition = null;
    _selectionDragUnavailableReported = false;
  }

  /// Reports the populated cell beneath [localPosition] at most once per drag.
  void _addCompletionCellAt(Offset localPosition) {
    final camera = _cameraController?.camera;
    if (camera == null) return;
    if (camera.cellSize < 12) {
      if (!_selectionDragUnavailableReported) {
        _selectionDragUnavailableReported = true;
        widget.onCompletionEditUnavailable?.call();
      }
      return;
    }
    final gridPoint = camera.screenToGrid(localPosition);
    final coordinate = GridCoordinate(
      gridPoint.dy.floor(),
      gridPoint.dx.floor(),
    );
    if (!widget.document.grid.dimensions.contains(coordinate) ||
        widget.document.grid.cellAt(coordinate) == null ||
        !_selectionDragCoordinates.add(coordinate)) {
      return;
    }
    widget.onCompletionCellAdded?.call(coordinate);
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

  /// Captures stable camera inputs for the duration of one scale gesture.
  void _handleScaleStart(ScaleStartDetails details) {
    widget.onInteraction?.call();
    if (_selectionDragPointer != null) {
      _suppressNextTap = false;
      _gestureStartCamera = null;
      return;
    }
    _beginCameraInteraction();
    _gestureStartCamera = _cameraController?.camera;
    _gestureStartFocalPoint = details.localFocalPoint;
  }

  /// Finishes one touch or pointer gesture and populates missed cache tiles.
  void _handleScaleEnd(ScaleEndDetails details) {
    _gestureStartCamera = null;
    _finishCameraInteraction();
  }

  /// Applies combined drag and pinch input from the gesture's initial camera.
  void _handleScaleUpdate(ScaleUpdateDetails details) {
    if (_selectionDragPointer != null) return;
    // Gesture updates always derive from the same start snapshot.
    final startCamera = _gestureStartCamera;
    final viewportSize = _viewportSize;
    if (startCamera == null || viewportSize == null) return;

    // Preserve the initial grid point beneath the moving focal position.
    final gridPoint = startCamera.screenToGrid(_gestureStartFocalPoint);
    // The fit scale is the interaction floor for this exact viewport size.
    final minimumCellSize = PatternCamera.minimumCellSizeFor(
      dimensions: widget.document.grid.dimensions,
      viewportSize: viewportSize,
    );
    final maximumCellSize = PatternCamera.maximumCellSizeFor(
      dimensions: widget.document.grid.dimensions,
      viewportSize: viewportSize,
    );
    final nextCellSize = (startCamera.cellSize * details.scale).clamp(
      minimumCellSize,
      maximumCellSize,
    );
    final relativeScaleDelta =
        (nextCellSize - startCamera.cellSize).abs() / startCamera.cellSize;
    if (relativeScaleDelta > _zoomScaleTolerance) {
      _bypassTilePicturesForZoom();
    }
    // Combined focal movement and scale support both drag and pinch.
    final nextOrigin = Offset(
      details.localFocalPoint.dx - gridPoint.dx * nextCellSize,
      details.localFocalPoint.dy - gridPoint.dy * nextCellSize,
    );
    _updateInteractionCamera(
      PatternCamera(cellSize: nextCellSize, origin: nextOrigin).clampTo(
        dimensions: widget.document.grid.dimensions,
        viewportSize: viewportSize,
      ),
    );
  }

  /// Converts mouse-wheel movement into focal zoom at the pointer location.
  void _handlePointerSignal(PointerSignalEvent event) {
    final cameraController = _cameraController;
    if (event is! PointerScrollEvent || cameraController == null) return;
    widget.onInteraction?.call();
    final viewportSize = _viewportSize;
    if (viewportSize == null) return;
    _beginCameraInteraction(bypassTilePictures: true);
    // Exponential scaling makes equal wheel deltas feel symmetric.
    final scale = math.exp(-event.scrollDelta.dy * 0.0015);
    _updateInteractionCamera(
      cameraController.camera.zoomAround(
        focalPoint: event.localPosition,
        scale: scale,
        dimensions: widget.document.grid.dimensions,
        viewportSize: viewportSize,
      ),
    );
    _wheelInteractionTimer = Timer(
      const Duration(milliseconds: 120),
      _finishCameraInteraction,
    );
  }

  /// Starts a camera interaction while retaining cache access for panning.
  void _beginCameraInteraction({bool bypassTilePictures = false}) {
    _wheelInteractionTimer?.cancel();
    _cameraController?.beginPanning();
    if (bypassTilePictures) _bypassTilePicturesForZoom();
  }

  /// Disables tile-picture reads and writes as soon as an interaction zooms.
  void _bypassTilePicturesForZoom() {
    _cameraController?.beginZooming();
    _staticFrameReuse.clear();
    if (!_tilePictureCache.reuseEnabled) return;
    _tilePictureCache.suspendWrites();
    _tilePictureCache.suspendReuse();
  }

  /// Applies a camera update while retaining scale-keyed static pictures.
  void _updateInteractionCamera(PatternCamera nextCamera) {
    final cameraController = _cameraController;
    if (cameraController == null) return;
    cameraController.updateCamera(nextCamera);
  }

  /// Restores cache reuse and recording, then requests one settling repaint.
  void _finishCameraInteraction() {
    _wheelInteractionTimer?.cancel();
    _wheelInteractionTimer = null;
    _tilePictureCache.resumeWrites();
    _tilePictureCache.resumeReuse();
    _staticFrameReuse.clear();
    _cameraController?.settleInteraction();
    _cameraController?.requestRepaint();
    _reportSettledViewport();
  }

  /// Converts the current drawable camera into a durable grid-space snapshot.
  void _reportSettledViewport() {
    final camera = _cameraController?.camera;
    final viewportSize = _viewportSize;
    if (camera == null || viewportSize == null) return;
    final dimensions = widget.document.grid.dimensions;
    final center = camera.screenToGrid(viewportSize.center(Offset.zero));
    final anchor = GridCoordinate(
      center.dy.floor().clamp(0, dimensions.rows - 1).toInt(),
      center.dx.floor().clamp(0, dimensions.columns - 1).toInt(),
    );
    final visibleBounds = camera.visibleBounds(
      viewportSize: viewportSize,
      dimensions: dimensions,
      overscan: 0,
    );
    widget.onViewportSettled?.call(
      ViewportState(
        zoom: camera.cellSize,
        panX: camera.origin.dx / camera.cellSize,
        panY: camera.origin.dy / camera.cellSize,
        anchor: anchor,
        visibleRows: visibleBounds.endRow - visibleBounds.startRow,
        visibleColumns: visibleBounds.endColumn - visibleBounds.startColumn,
        renderSettings: widget.settings,
      ),
    );
  }
}
