import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../domain/pattern_document.dart';
import '../canonical_color.dart';

/// Displays a complete, unannotated pattern with pan and zoom controls.
class PatternPresentationScreen extends StatefulWidget {
  /// Creates a presentation of the immutable source document.
  const PatternPresentationScreen({required this.document, super.key});

  /// Pattern displayed independently of workspace settings and progress.
  final PatternDocument document;

  /// Creates the state that owns the rendered image.
  @override
  State<PatternPresentationScreen> createState() =>
      _PatternPresentationScreenState();
}

/// Retains one raster image for all presentation interactions.
class _PatternPresentationScreenState extends State<PatternPresentationScreen> {
  /// Number of image pixels devoted to each pattern cell.
  static const int _pixelsPerCell = 6;

  /// Cached image for the current document, released when replaced or closed.
  ui.Image? _image;

  /// Invalidates asynchronous image renders when the document changes.
  int _renderGeneration = 0;

  /// Whether image generation failed for the current document.
  bool _renderFailed = false;

  /// Starts image generation once when the presentation opens.
  @override
  void initState() {
    super.initState();
    _renderImage();
  }

  /// Regenerates the image when a different source document is supplied.
  @override
  void didUpdateWidget(PatternPresentationScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document != widget.document) {
      _image?.dispose();
      _image = null;
      _renderFailed = false;
      _renderImage();
    }
  }

  /// Releases the retained image and invalidates any pending render.
  @override
  void dispose() {
    _renderGeneration++;
    _image?.dispose();
    super.dispose();
  }

  /// Records the whole pattern once, then rasterizes it at six pixels per cell.
  Future<void> _renderImage() async {
    final generation = ++_renderGeneration;
    final document = widget.document;
    final dimensions = document.grid.dimensions;
    final width = dimensions.columns * _pixelsPerCell;
    final height = dimensions.rows * _pixelsPerCell;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    PatternPresentationPainter(
      document,
      _pixelsPerCell.toDouble(),
    ).paint(canvas, Size(width.toDouble(), height.toDouble()));
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(width, height);
      if (!mounted || generation != _renderGeneration) {
        image.dispose();
        return;
      }
      setState(() => _image = image);
    } catch (_) {
      if (mounted && generation == _renderGeneration) {
        setState(() => _renderFailed = true);
      }
    } finally {
      picture.dispose();
    }
  }

  /// Fits the cached image initially and allows it to be enlarged.
  @override
  Widget build(BuildContext context) {
    final document = widget.document;
    final image = _image;
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final dimensions = document.grid.dimensions;
                    final cellSize = math.min(
                      constraints.maxWidth / dimensions.columns,
                      constraints.maxHeight / dimensions.rows,
                    );
                    if (_renderFailed) {
                      return const Center(
                        child: Text('Unable to render presentation.'),
                      );
                    }
                    if (image == null) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    return InteractiveViewer(
                      key: const ValueKey('presentation-viewer'),
                      minScale: 1,
                      maxScale: 20,
                      child: Center(
                        child: RawImage(
                          key: const ValueKey('presentation-canvas'),
                          image: image,
                          width: dimensions.columns * cellSize,
                          height: dimensions.rows * cellSize,
                          filterQuality: FilterQuality.low,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filledTonal(
                key: const ValueKey('close-presentation'),
                tooltip: 'Close presentation',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Paints opaque stitch colors and backstitch linework without workspace layers.
class PatternPresentationPainter extends CustomPainter {
  /// Creates a painter for the whole document at [cellSize].
  PatternPresentationPainter(this.document, this.cellSize);

  /// Immutable pattern to paint.
  final PatternDocument document;

  /// Width and height of each stitch in logical pixels.
  final double cellSize;

  /// Draws the white fabric, colored cells, and thread-colored backstitches.
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final paints = <String, Paint>{
      for (final symbol in document.symbols)
        symbol.id: Paint()
          ..color = colorFromCanonicalRgb(
            document.threadForSymbol(symbol)!.color,
          ),
    };
    for (final cell in document.grid.cells) {
      canvas.drawRect(
        Rect.fromLTWH(
          cell.coordinate.column * cellSize,
          cell.coordinate.row * cellSize,
          cellSize,
          cellSize,
        ),
        paints[cell.symbolId]!,
      );
    }
    for (final segment in document.backstitches) {
      final definition = document.definitionForBackstitch(segment)!;
      final paint = Paint()
        ..color = colorFromCanonicalRgb(
          document.threadForBackstitch(definition)!.color,
        )
        ..strokeWidth = cellSize * 0.4
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(segment.start.column * cellSize, segment.start.row * cellSize),
        Offset(segment.end.column * cellSize, segment.end.row * cellSize),
        paint,
      );
    }
  }

  /// Repaints only when the document or fitted size changes.
  @override
  bool shouldRepaint(PatternPresentationPainter oldDelegate) =>
      oldDelegate.document != document || oldDelegate.cellSize != cellSize;
}
