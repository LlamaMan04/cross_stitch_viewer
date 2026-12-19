import '../../parser/interfaces/pdf_engine.dart';

/// Native object kinds copied out of a PDFium page before the page is closed.
enum PdfiumVectorObjectKind { path, form, unsupported }

/// A Dart-owned, pointer-free snapshot of one native page object.
class PdfiumVectorObjectSnapshot {
  /// Copies the geometry and descendants needed by the bounded mapper.
  PdfiumVectorObjectSnapshot({
    required this.kind,
    required this.bounds,
    Iterable<PdfPathCommand> commands = const [],
    this.paintOperation,
    this.transform,
    this.boundsIncludeObjectTransform = false,
    Iterable<PdfiumVectorObjectSnapshot> children = const [],
    this.childrenAvailable = false,
  }) : commands = List.unmodifiable(commands),
       children = List.unmodifiable(children);

  /// Native object category copied from PDFium.
  final PdfiumVectorObjectKind kind;

  /// Object bounds in its local coordinate space.
  final PageRect bounds;

  /// Supported path commands in its local coordinate space.
  final List<PdfPathCommand> commands;

  /// Normalized paint operation, when the binding reports it.
  final String? paintOperation;

  /// Local to parent affine transform, when available.
  final PageTransform? transform;

  /// Whether PDFium already included this object's matrix in its bounds.
  final bool boundsIncludeObjectTransform;

  /// Child objects for forms whose children are exposed by the binding.
  final List<PdfiumVectorObjectSnapshot> children;

  /// True when native traversal succeeded, even when the form is empty.
  final bool childrenAvailable;
}

/// Limits traversal and the amount of vector evidence copied from a page.
class PdfiumVectorLimits {
  /// Creates finite positive limits.
  const PdfiumVectorLimits({
    this.maxDepth = 16,
    this.maxObjects = 10000,
    this.maxCommands = 100000,
  });

  /// Maximum nested form depth, with page objects at depth zero.
  final int maxDepth;

  /// Maximum number of page objects and form descendants visited.
  final int maxObjects;

  /// Maximum total path commands copied.
  final int maxCommands;
}

/// Immutable vector results and redacted omission reasons for a page.
class PdfiumVectorExtraction {
  /// Creates a pointer-free result snapshot.
  PdfiumVectorExtraction({
    required Iterable<PdfVectorPath> paths,
    required Iterable<String> omissions,
    required this.visitedObjectCount,
    required this.commandCount,
  }) : paths = List.unmodifiable(paths),
       omissions = List.unmodifiable(omissions);

  /// Supported vector paths in page coordinates.
  final List<PdfVectorPath> paths;

  /// Stable, redacted reasons why evidence may be incomplete.
  final List<String> omissions;

  /// Number of native object snapshots examined.
  final int visitedObjectCount;

  /// Number of path commands copied.
  final int commandCount;

  /// Whether every encountered object was represented.
  bool get isComplete => omissions.isEmpty;
}

/// Flattens copied page objects into bounded, transformed path evidence.
///
/// Snapshot commands and matrices use native PDF user coordinates at the
/// root. [rootTransform] converts them into normalized page evidence space.
/// A missing clip representation is reported as unknown (`isClipped == null`),
/// never as unclipped.
class PdfiumVectorMapper {
  /// Creates a mapper with explicit traversal and output ceilings.
  PdfiumVectorMapper(this.limits) {
    if (limits.maxDepth < 0 ||
        limits.maxObjects <= 0 ||
        limits.maxCommands <= 0) {
      throw ArgumentError('Vector limits must be positive.');
    }
  }

  /// Configured traversal ceilings.
  final PdfiumVectorLimits limits;

  /// Maps page objects; cycles and unsupported content are explicit omissions.
  PdfiumVectorExtraction map(
    Iterable<PdfiumVectorObjectSnapshot> objects, {
    PageTransform? rootTransform,
  }) {
    final paths = <PdfVectorPath>[];
    final omissions = <String>{};
    final active = <PdfiumVectorObjectSnapshot>{};
    var visited = 0;
    var commands = 0;

    void visit(
      PdfiumVectorObjectSnapshot object,
      PageTransform parent,
      int depth,
    ) {
      if (depth > limits.maxDepth) {
        omissions.add('depth_limit');
        return;
      }
      if (visited >= limits.maxObjects) {
        omissions.add('object_limit');
        return;
      }
      if (!active.add(object)) {
        omissions.add('form_cycle');
        return;
      }
      visited++;
      final transform = _compose(parent, object.transform ?? _identity);
      try {
        switch (object.kind) {
          case PdfiumVectorObjectKind.path:
            if (object.children.isNotEmpty) {
              omissions.add('unexpected_children');
            }
            omissions.add('clipping_state_unknown');
            final needed = object.commands.length;
            if (commands + needed > limits.maxCommands) {
              omissions.add('result_limit');
              return;
            }
            final normalized = <PdfPathCommand>[];
            for (final command in object.commands) {
              final mapped = _mapCommand(command, transform);
              if (mapped == null) {
                omissions.add('unsupported_path_command');
              } else {
                normalized.add(mapped);
              }
            }
            commands += needed;
            final paint = object.paintOperation;
            if (paint != null &&
                !const {
                  'stroke',
                  'fill',
                  'fill_stroke',
                  'fill_even_odd',
                  'fill_stroke_even_odd',
                  'none',
                }.contains(paint)) {
              omissions.add('unsupported_paint_operation');
            }
            paths.add(
              PdfVectorPath(
                bounds: _mapBounds(
                  object.bounds,
                  object.boundsIncludeObjectTransform ? parent : transform,
                ),
                commands: normalized,
                paintOperation:
                    paint != null &&
                        const {
                          'stroke',
                          'fill',
                          'fill_stroke',
                          'fill_even_odd',
                          'fill_stroke_even_odd',
                          'none',
                        }.contains(paint)
                    ? paint
                    : null,
                isClipped: null,
              ),
            );
          case PdfiumVectorObjectKind.form:
            if (!object.childrenAvailable) {
              omissions.add('form_children_unavailable');
            } else {
              for (final child in object.children) {
                visit(child, transform, depth + 1);
              }
            }
          case PdfiumVectorObjectKind.unsupported:
            omissions.add('unsupported_object');
        }
      } on ArgumentError {
        omissions.add('invalid_geometry');
      } finally {
        active.remove(object);
      }
    }

    final root = rootTransform ?? _identity;
    for (final object in objects) {
      visit(object, root, 0);
    }
    return PdfiumVectorExtraction(
      paths: paths,
      omissions: omissions,
      visitedObjectCount: visited,
      commandCount: commands,
    );
  }
}

/// Identity transform for objects without a native matrix.
final PageTransform _identity = PageTransform(1, 0, 0, 1, 0, 0);

/// Composes local-to-parent after parent-to-page under the interface convention.
PageTransform _compose(PageTransform parent, PageTransform local) =>
    PageTransform(
      parent.a * local.a + parent.c * local.b,
      parent.b * local.a + parent.d * local.b,
      parent.a * local.c + parent.c * local.d,
      parent.b * local.c + parent.d * local.d,
      parent.a * local.e + parent.c * local.f + parent.e,
      parent.b * local.e + parent.d * local.f + parent.f,
    );

/// Applies an affine transform to a point.
(double, double) _point(PageTransform transform, double x, double y) => (
  transform.a * x + transform.c * y + transform.e,
  transform.b * x + transform.d * y + transform.f,
);

/// Transforms every coordinate pair while retaining command semantics.
PdfPathCommand? _mapCommand(PdfPathCommand command, PageTransform transform) {
  final operation = command.operation;
  final expected = switch (operation) {
    'move' || 'line' => 2,
    'curve' => 6,
    'close' => 0,
    _ => -1,
  };
  if (expected < 0 || command.coordinates.length != expected) return null;
  final coordinates = <double>[];
  for (var i = 0; i < command.coordinates.length; i += 2) {
    final point = _point(
      transform,
      command.coordinates[i],
      command.coordinates[i + 1],
    );
    coordinates
      ..add(point.$1)
      ..add(point.$2);
  }
  return PdfPathCommand(operation, coordinates);
}

/// Transforms all rectangle corners and returns their enclosing axis-aligned box.
PageRect _mapBounds(PageRect bounds, PageTransform transform) {
  final corners = [
    _point(transform, bounds.left, bounds.top),
    _point(transform, bounds.right, bounds.top),
    _point(transform, bounds.left, bounds.bottom),
    _point(transform, bounds.right, bounds.bottom),
  ];
  final xs = corners.map((point) => point.$1).toList();
  final ys = corners.map((point) => point.$2).toList();
  return PageRect(
    xs.reduce((a, b) => a < b ? a : b),
    ys.reduce((a, b) => a < b ? a : b),
    xs.reduce((a, b) => a > b ? a : b),
    ys.reduce((a, b) => a > b ? a : b),
  );
}
