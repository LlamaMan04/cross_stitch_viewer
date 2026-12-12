import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../../domain/pattern_document.dart';
import '../../../domain/pattern_grid.dart';
import 'pattern_symbol_render_cache.dart';

/// Retains compact, scale-independent color images for populated source tiles.
class PatternCellImageCache {
  /// Creates a bounded cache with limited concurrent image decoding.
  PatternCellImageCache({this.maximumEntries = 4096, this.maximumPending = 4})
    : assert(maximumEntries > 0),
      assert(maximumPending > 0);

  /// Maximum number of decoded tile images retained.
  final int maximumEntries;

  /// Maximum number of image decodes running at once.
  final int maximumPending;

  /// Decoded images ordered from least to most recently used.
  final LinkedHashMap<PatternTileCoordinate, ui.Image> _images =
      LinkedHashMap();

  /// Tile coordinates currently being decoded.
  final Set<PatternTileCoordinate> _pending = {};

  /// Generation used to discard images completed after invalidation.
  int _generation = 0;

  /// Returns a cached image or starts a bounded asynchronous decode.
  ui.Image? imageFor({
    required PatternTileCoordinate coordinate,
    required PatternDocument document,
    required PatternSymbolRenderCache symbols,
    required VoidCallback onReady,
  }) {
    final image = _images.remove(coordinate);
    if (image != null) {
      _images[coordinate] = image;
      return image;
    }
    if (_pending.contains(coordinate) || _pending.length >= maximumPending) {
      return null;
    }
    final size = PatternGrid.tileSize;
    final startRow = coordinate.row * size;
    final startColumn = coordinate.column * size;
    final bounds = GridBounds(
      startRow: startRow,
      endRow: (startRow + size).clamp(0, document.grid.dimensions.rows),
      startColumn: startColumn,
      endColumn: (startColumn + size).clamp(
        0,
        document.grid.dimensions.columns,
      ),
    );
    final pixels = Uint8List(size * size * 4);
    for (final cell in document.grid.cellsIntersecting(bounds)) {
      final color = symbols.metadataFor(cell.symbolId)?.threadColor;
      if (color == null) continue;
      final index =
          ((cell.coordinate.row - startRow) * size +
              cell.coordinate.column -
              startColumn) *
          4;
      final argb = color.toARGB32();
      pixels[index] = (argb >> 16) & 255;
      pixels[index + 1] = (argb >> 8) & 255;
      pixels[index + 2] = argb & 255;
      pixels[index + 3] = 255;
    }
    final generation = _generation;
    _pending.add(coordinate);
    ui.decodeImageFromPixels(pixels, size, size, ui.PixelFormat.rgba8888, (
      image,
    ) {
      if (generation != _generation) {
        image.dispose();
        return;
      }
      _pending.remove(coordinate);
      _images[coordinate] = image;
      while (_images.length > maximumEntries) {
        _images.remove(_images.keys.first)!.dispose();
      }
      onReady();
    });
    return null;
  }

  /// Discards retained images and invalidates in-flight decoding work.
  void clear() {
    _generation++;
    _pending.clear();
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
  }

  /// Releases all retained images.
  void dispose() => clear();
}
