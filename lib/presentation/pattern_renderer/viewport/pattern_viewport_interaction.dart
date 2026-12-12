part of 'pattern_viewport.dart';

/// Handles selection and hit testing for a viewport.
class _PatternViewportInteraction {
  /// Creates input handling with access to the current viewport state.
  _PatternViewportInteraction(
    this._widget,
    this._controller,
    this._size,
    this._renderState,
  );

  /// Reads current widget inputs.
  final PatternViewport Function() _widget;

  /// Reads the current camera controller.
  final PatternViewportController? Function() _controller;

  /// Reads the current drawable size.
  final Size? Function() _size;

  /// Shared renderer resources used by hit testing and camera gestures.
  final _PatternViewportRenderState _renderState;

  /// Current widget configuration.
  PatternViewport get widget => _widget();

  /// Current camera controller.
  PatternViewportController? get _cameraController => _controller();

  /// Current drawable size.
  Size? get _viewportSize => _size();

  /// Debounces wheel zoom before allowing a settling cache-population frame.
  Timer? _wheelInteractionTimer;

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

  /// Device type associated with the recognized tap.
  PointerDeviceKind? _lastTapKind;

  /// Active pointers used to disqualify multi-pointer tap candidates.
  final Set<int> _activePointers = <int>{};

  /// Down event retained while a pointer remains eligible as a tap.
  PointerDownEvent? _tapCandidate;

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

  /// Returns the nearest segment within its selection-dependent hit area.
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
    BackstitchRenderMetadata? nearest;
    var nearestDistance = double.infinity;
    for (final line in _renderState._symbolRenderCache.backstitchesIntersecting(
      bounds,
    )) {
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
      // Selected thread lines use their visible stroke, leaving nearby cells
      // accessible while other lines retain their touch-friendly hit area.
      final isSelected =
          widget.selection.hasBackstitchSelection &&
          line.threadId == widget.selection.threadId;
      final tolerance = isSelected
          ? strokeWidth / 2
          : math.max(12.0, strokeWidth / 2 + 6);
      if (distance <= tolerance && distance < nearestDistance) {
        nearest = line;
        nearestDistance = distance;
      }
    }
    return nearest;
  }

  /// Begins an additive drag for a modifier or nearby second tap/click.
  void _handlePointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    if (_activePointers.length > 1) {
      _tapCandidate = null;
      _clearLastTap();
      if (_selectionDragPointer != null) _endSelectionDrag();
      return;
    }
    // A previous cancelled drag must not suppress a later unrelated tap.
    _suppressNextTap = false;
    if (widget.interactionMode != PatternInteractionMode.editCompletion) {
      return;
    }
    if (_isSelectionModifierPressed) {
      _tapCandidate = null;
      _clearLastTap();
      _beginSelectionDrag(event.pointer, event.localPosition);
      return;
    }
    {
      final lastTapTime = _lastTapTime;
      final lastTapPosition = _lastTapPosition;
      final isTimelySecondTap =
          lastTapTime != null &&
          event.timeStamp >= lastTapTime &&
          event.timeStamp - lastTapTime <= const Duration(milliseconds: 300);
      final isNearbySecondTap =
          lastTapPosition != null &&
          (event.localPosition - lastTapPosition).distance <= 48;
      if (isTimelySecondTap &&
          isNearbySecondTap &&
          event.kind == _lastTapKind) {
        _clearLastTap();
        _tapCandidate = null;
        _beginSelectionDrag(event.pointer, event.localPosition);
      } else {
        _clearLastTap();
        _tapCandidate = event;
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
    _suppressNextTap = true;
    _selectionDragPointer = pointer;
    _selectionDragCoordinates.clear();
    _selectionDragLastPosition = localPosition;
    _selectionDragUnavailableReported = false;
    _addCompletionCellAt(localPosition);
  }

  /// Adds newly crossed populated cells while the selection pointer moves.
  void _handlePointerMove(PointerMoveEvent event) {
    final candidate = _tapCandidate;
    if (candidate != null &&
        candidate.pointer == event.pointer &&
        (event.localPosition - candidate.localPosition).distance > kTouchSlop) {
      _tapCandidate = null;
    }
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
    _activePointers.remove(event.pointer);
    final endedSelectionDrag = event.pointer == _selectionDragPointer;
    if (endedSelectionDrag) _endSelectionDrag();
    final candidate = _tapCandidate;
    if (!endedSelectionDrag &&
        candidate != null &&
        candidate.pointer == event.pointer &&
        event.timeStamp >= candidate.timeStamp &&
        event.timeStamp - candidate.timeStamp <=
            const Duration(milliseconds: 300) &&
        (event.localPosition - candidate.localPosition).distance <=
            kTouchSlop) {
      _lastTapTime = event.timeStamp;
      _lastTapPosition = event.localPosition;
      _lastTapKind = event.kind;
    }
    _tapCandidate = null;
  }

  /// Ends the active additive drag after its pointer is cancelled.
  void _handlePointerCancel(PointerCancelEvent event) {
    _activePointers.remove(event.pointer);
    if (event.pointer == _selectionDragPointer) _endSelectionDrag();
    _tapCandidate = null;
    _suppressNextTap = false;
    _clearLastTap();
  }

  /// Clears the recognized tap used to initiate a second-click drag.
  void _clearLastTap() {
    _lastTapTime = null;
    _lastTapPosition = null;
    _lastTapKind = null;
  }

  /// Discards transient input and pending wheel work before replacing a document.
  void _resetForDocumentChange() {
    _wheelInteractionTimer?.cancel();
    _wheelInteractionTimer = null;
    _gestureStartCamera = null;
    _endSelectionDrag();
    _activePointers.clear();
    _tapCandidate = null;
    _suppressNextTap = false;
    _clearLastTap();
    _renderState._tilePictureCache.resumeWrites();
    _renderState._tilePictureCache.resumeReuse();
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

  /// Captures stable camera inputs for the duration of one scale gesture.
  void _handleScaleStart(ScaleStartDetails details) {
    widget.onInteraction?.call();
    if (_selectionDragPointer != null) {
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
    _renderState._staticFrameReuse.clear();
    if (!_renderState._tilePictureCache.reuseEnabled) return;
    _renderState._tilePictureCache.suspendWrites();
    _renderState._tilePictureCache.suspendReuse();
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
    _renderState._tilePictureCache.resumeWrites();
    _renderState._tilePictureCache.resumeReuse();
    _renderState._staticFrameReuse.clear();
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
