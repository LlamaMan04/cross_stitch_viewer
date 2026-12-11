import 'dart:collection';

import 'package:flutter/material.dart';

import '../../../domain/pattern_grid.dart';
import '../../../domain/value_objects.dart';
import '../viewport/render_lod.dart';

/// Immutable visual and spatial identity for one cached grid-geometry range.
class PatternGridGeometryKey {
  /// Creates a key describing every input that changes a cached grid path.
  const PatternGridGeometryKey({
    required this.bounds,
    required this.dimensions,
    required this.cellSizeBucket,
    required this.gridColor,
    required this.renderLod,
  });

  /// Tile-aligned document range covered by the cached paths.
  final GridBounds bounds;

  /// Full document extent used to classify document-edge rules.
  final PatternDimensions dimensions;

  /// Quantized logical cell size used when recording the geometry.
  final int cellSizeBucket;

  /// Grid color retained to prevent cross-style cache reuse.
  final Color gridColor;

  /// Detail level that controls whether minor rules are included.
  final RenderLod renderLod;

  /// Compares every cached grid-geometry input.
  @override
  bool operator ==(Object other) =>
      other is PatternGridGeometryKey &&
      bounds == other.bounds &&
      dimensions.rows == other.dimensions.rows &&
      dimensions.columns == other.dimensions.columns &&
      cellSizeBucket == other.cellSizeBucket &&
      gridColor == other.gridColor &&
      renderLod == other.renderLod;

  /// Hash code consistent with [operator ==].
  @override
  int get hashCode => Object.hash(
    bounds,
    dimensions.rows,
    dimensions.columns,
    cellSizeBucket,
    gridColor,
    renderLod,
  );
}

/// Reusable minor, major, and document-edge grid paths for one range.
class PatternGridGeometry {
  /// Creates immutable grid paths recorded at [recordedCellSize].
  const PatternGridGeometry({
    required this.minorPath,
    required this.majorPath,
    required this.outsidePath,
    required this.minorRuleCount,
    required this.majorRuleCount,
    required this.outsideRuleCount,
    required this.recordedCellSize,
  });

  /// Path containing all non-major, non-edge rules.
  final Path minorPath;

  /// Path containing every ten-cell rule excluding document edges.
  final Path majorPath;

  /// Path containing document-edge rules.
  final Path outsidePath;

  /// Number of line primitives in [minorPath].
  final int minorRuleCount;

  /// Number of line primitives in [majorPath].
  final int majorRuleCount;

  /// Number of line primitives in [outsidePath].
  final int outsideRuleCount;

  /// Cell size used for the coordinates stored in these paths.
  final double recordedCellSize;

  /// Total line primitives represented by all cached paths.
  int get ruleCount => minorRuleCount + majorRuleCount + outsideRuleCount;

  /// Number of non-empty paths that will be replayed.
  int get drawCallCount =>
      (minorRuleCount > 0 ? 1 : 0) +
      (majorRuleCount > 0 ? 1 : 0) +
      (outsideRuleCount > 0 ? 1 : 0);
}

/// Bounded least-recently-used cache for translation-invariant grid paths.
class PatternGridGeometryCache {
  /// Creates a geometry cache limited by a small number of visible ranges.
  PatternGridGeometryCache({this.maximumEntries = 32})
    : assert(maximumEntries > 0);

  /// Maximum visible-range geometries retained across paint frames.
  final int maximumEntries;

  /// Entries ordered from least to most recently used.
  final LinkedHashMap<PatternGridGeometryKey, PatternGridGeometry> _entries =
      LinkedHashMap<PatternGridGeometryKey, PatternGridGeometry>();

  /// Successful lookups recorded for diagnostics and focused tests.
  int _hitCount = 0;

  /// Unsuccessful lookups recorded for diagnostics and focused tests.
  int _missCount = 0;

  /// Budget-driven removals recorded for diagnostics and focused tests.
  int _evictionCount = 0;

  /// Number of retained grid geometries.
  int get entryCount => _entries.length;

  /// Total successful lookup count.
  int get hitCount => _hitCount;

  /// Total unsuccessful lookup count.
  int get missCount => _missCount;

  /// Total least-recently-used removals.
  int get evictionCount => _evictionCount;

  /// Returns and promotes the geometry for [key], or records a miss.
  PatternGridGeometry? acquire(PatternGridGeometryKey key) {
    final geometry = _entries.remove(key);
    if (geometry == null) {
      _missCount++;
      return null;
    }
    _entries[key] = geometry;
    _hitCount++;
    return geometry;
  }

  /// Retains [geometry] for [key] and evicts the least-recent entry if needed.
  void put(PatternGridGeometryKey key, PatternGridGeometry geometry) {
    _entries.remove(key);
    _entries[key] = geometry;
    while (_entries.length > maximumEntries) {
      _entries.remove(_entries.keys.first);
      _evictionCount++;
    }
  }

  /// Removes all retained paths after a broad renderer invalidation.
  void clear() {
    _entries.clear();
  }

  /// Releases cache-owned Dart objects when the owning viewport is disposed.
  void dispose() {
    clear();
  }
}
