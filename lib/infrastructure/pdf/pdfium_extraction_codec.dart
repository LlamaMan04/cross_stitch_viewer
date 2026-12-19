import 'dart:convert';
import 'dart:typed_data';

import '../../parser/interfaces/pdf_engine.dart';
import '../../parser/models/parser_options.dart';
import 'pdf_coordinate_transform.dart';
import 'pdfium_image_mapper.dart';
import 'pdfium_vector_mapper.dart';

/// Decodes the bounded, versioned page payload emitted by desktop PDFium workers.
class PdfiumExtractionCodec {
  /// Decodes a Dart-owned page result and applies the shared coordinate layer.
  static ExtractedPdfPage decode(
    Uint8List payload,
    int expectedPageIndex,
    ParserResourceLimits limits,
  ) {
    final reader = _Reader(payload);
    final pageIndex = reader.u32();
    final rotation = reader.u32();
    if (pageIndex != expectedPageIndex ||
        rotation > 270 ||
        rotation % 90 != 0) {
      throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
    }
    final mediaBox = reader.optionalBox();
    final cropBox = reader.optionalBox();
    final effectiveBox = reader.box();
    final coordinates = PdfCoordinateTransform(
      box: effectiveBox,
      rotationDegrees: rotation,
    );
    final rootTransform = PageTransform(
      1,
      0,
      0,
      -1,
      -effectiveBox.left,
      effectiveBox.top,
    );

    final textCount = reader.count(limits.objects);
    final textSpans = <PdfTextSpan>[];
    for (var index = 0; index < textCount; index++) {
      final text = reader.string();
      final rawBounds = reader.box();
      final fontName = reader.string();
      final rawFontFlags = reader.i32();
      final textStatus = reader.status();
      final characterTextStatus = reader.status();
      final characterBoundsStatus = reader.status();
      final characterCount = reader.count(
        (limits.stageMemoryBytes ~/ 96).clamp(1, 1000000).toInt(),
      );
      final characterText = <String?>[];
      final characterBounds = <PageRect?>[];
      for (var character = 0; character < characterCount; character++) {
        final characterLength = reader.u32();
        characterText.add(
          characterLength == 0xffffffff
              ? null
              : reader.stringWithLength(characterLength),
        );
        final hasBounds = reader.boolean();
        characterBounds.add(
          hasBounds ? coordinates.userBoxToEvidence(reader.box()) : null,
        );
      }
      final transform = reader.boolean()
          ? PdfCoordinateTransform.compose(rootTransform, reader.matrix())
          : null;
      textSpans.add(
        PdfTextSpan(
          text: text,
          bounds: coordinates.userBoxToEvidence(rawBounds),
          fontFaceName: fontName.isEmpty ? null : fontName,
          fontFlags: rawFontFlags < 0 ? null : rawFontFlags,
          glyphCodes: const [],
          glyphCodeMapping: PdfEvidenceStatus.unavailable,
          characterText: characterText,
          characterTextStatus: characterTextStatus,
          characterBounds: characterBounds,
          characterBoundsStatus: characterBoundsStatus,
          textStatus: textStatus,
          transform: transform,
        ),
      );
    }

    final vectorCount = reader.count(limits.objects);
    final vectorObjects = <PdfiumVectorObjectSnapshot>[];
    for (var index = 0; index < vectorCount; index++) {
      vectorObjects.add(_readVectorObject(reader, limits, 0));
    }
    final imageCount = reader.count(limits.objects);
    final imageSnapshots = <PdfiumImageSnapshot>[];
    for (var index = 0; index < imageCount; index++) {
      final rawBounds = reader.box();
      final width = reader.u32();
      final height = reader.u32();
      final colorSpaceCode = reader.i32();
      final transform = reader.matrix();
      imageSnapshots.add(
        PdfiumImageSnapshot(
          bounds: coordinates.userBoxToEvidence(rawBounds),
          width: width,
          height: height,
          colorSpaceCode: colorSpaceCode,
          transform: PdfCoordinateTransform.compose(rootTransform, transform),
        ),
      );
    }
    final omissionCount = reader.count(128);
    final omissions = <String>[];
    for (var index = 0; index < omissionCount; index++) {
      omissions.add(reader.string());
    }
    if (!reader.isDone) {
      throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
    }

    final commandBudget = (limits.stageMemoryBytes ~/ 32)
        .clamp(1, 1000000)
        .toInt();
    final vectorEvidence = PdfiumVectorMapper(
      PdfiumVectorLimits(
        maxDepth: limits.nestingDepth,
        maxObjects: limits.objects,
        maxCommands: commandBudget,
      ),
    ).map(vectorObjects, rootTransform: rootTransform);
    final imageEvidence = PdfiumImageMapper(
      PdfiumImageLimits(
        maxImages: limits.objects,
        maxDimension: limits.imageDimension,
        maxPixels: limits.imagePixels,
        maxEvidenceBytes: (limits.stageMemoryBytes ~/ 2)
            .clamp(1, 16 * 1024 * 1024)
            .toInt(),
      ),
    ).map(imageSnapshots);

    return ExtractedPdfPage(
      pageIndex: pageIndex,
      bounds: PageRect(0, 0, effectiveBox.width, effectiveBox.height),
      textSpans: textSpans,
      mediaBox: mediaBox == null
          ? null
          : coordinates.userBoxToEvidence(mediaBox),
      cropBox: cropBox == null ? null : coordinates.userBoxToEvidence(cropBox),
      rotationDegrees: rotation,
      paths: vectorEvidence.paths,
      images: imageEvidence.images,
      omissions: {
        ...omissions,
        ...vectorEvidence.omissions,
        ...imageEvidence.omissions,
      },
    );
  }

  /// Reads one nested vector object and validates worker-supplied bounds.
  static PdfiumVectorObjectSnapshot _readVectorObject(
    _Reader reader,
    ParserResourceLimits limits,
    int depth,
  ) {
    if (depth > limits.nestingDepth) {
      throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
    }
    final kind = switch (reader.u32()) {
      1 => PdfiumVectorObjectKind.path,
      2 => PdfiumVectorObjectKind.form,
      3 => PdfiumVectorObjectKind.unsupported,
      _ => throw const PdfEngineException(PdfEngineFailureKind.workerFailure),
    };
    final bounds = reader.box();
    final transform = reader.boolean() ? reader.matrix() : null;
    final boundsIncludeObjectTransform = reader.boolean();
    final commandCount = reader.count(
      (limits.stageMemoryBytes ~/ 16).clamp(1, 1000000).toInt(),
    );
    final rawPaint = reader.i32();
    final commands = <PdfPathCommand>[];
    for (var index = 0; index < commandCount; index++) {
      final operation = reader.u32();
      final values = switch (operation) {
        1 || 2 => 2,
        3 => 6,
        4 => 0,
        _ => throw const PdfEngineException(PdfEngineFailureKind.workerFailure),
      };
      commands.add(
        PdfPathCommand(switch (operation) {
          1 => 'move',
          2 => 'line',
          3 => 'curve',
          4 => 'close',
          _ => throw const PdfEngineException(
            PdfEngineFailureKind.workerFailure,
          ),
        }, List<double>.generate(values, (_) => reader.f32())),
      );
    }
    final childrenAvailable = reader.boolean();
    final childCount = reader.count(limits.objects);
    if (kind != PdfiumVectorObjectKind.form && childCount != 0) {
      throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
    }
    final children = <PdfiumVectorObjectSnapshot>[];
    for (var index = 0; index < childCount; index++) {
      children.add(_readVectorObject(reader, limits, depth + 1));
    }
    return PdfiumVectorObjectSnapshot(
      kind: kind,
      bounds: PageRect(bounds.left, bounds.bottom, bounds.right, bounds.top),
      commands: commands,
      paintOperation: switch (rawPaint) {
        0 => 'none',
        1 => 'stroke',
        2 => 'fill',
        3 => 'fill_stroke',
        4 => 'fill_even_odd',
        5 => 'fill_stroke_even_odd',
        _ => null,
      },
      transform: transform,
      boundsIncludeObjectTransform: boundsIncludeObjectTransform,
      children: children,
      childrenAvailable: childrenAvailable,
    );
  }
}

/// Reads only complete, bounded values from one helper response.
class _Reader {
  /// Creates a decoder over one owned response payload.
  _Reader(Uint8List bytes) : bytes = bytes, data = ByteData.sublistView(bytes);

  /// Bounded payload bytes.
  final Uint8List bytes;

  /// Little-endian view over [bytes].
  final ByteData data;

  /// Current read position.
  int offset = 0;

  /// Whether the entire response payload was consumed.
  bool get isDone => offset == bytes.length;

  /// Reads one little-endian unsigned word.
  int u32() {
    _require(4);
    final value = data.getUint32(offset, Endian.little);
    offset += 4;
    return value;
  }

  /// Reads one little-endian signed word.
  int i32() {
    _require(4);
    final value = data.getInt32(offset, Endian.little);
    offset += 4;
    return value;
  }

  /// Reads one finite little-endian single-precision value.
  double f32() {
    _require(4);
    final value = data.getFloat32(offset, Endian.little);
    offset += 4;
    if (!value.isFinite) {
      throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
    }
    return value;
  }

  /// Reads a strict zero-or-one flag.
  bool boolean() {
    final value = u32();
    if (value > 1) {
      throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
    }
    return value == 1;
  }

  /// Reads a bounded number of repeated records.
  int count(int ceiling) {
    final value = u32();
    if (value > ceiling) {
      throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
    }
    return value;
  }

  /// Reads one stable evidence-completeness value.
  PdfEvidenceStatus status() {
    final value = u32();
    if (value >= PdfEvidenceStatus.values.length) {
      throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
    }
    return PdfEvidenceStatus.values[value];
  }

  /// Reads a length-prefixed UTF-8 string.
  String string() => stringWithLength(u32());

  /// Reads UTF-8 after validating its byte length.
  String stringWithLength(int length) {
    if (length == 0xffffffff) {
      throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
    }
    _require(length);
    try {
      final result = utf8.decode(bytes.sublist(offset, offset + length));
      offset += length;
      return result;
    } on FormatException {
      throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
    }
  }

  /// Reads an optional raw PDF user-space box.
  PdfUserSpaceBox? optionalBox() => boolean() ? box() : null;

  /// Reads a raw PDF box in left, bottom, right, top order.
  PdfUserSpaceBox box() =>
      PdfUserSpaceBox(left: f32(), bottom: f32(), right: f32(), top: f32());

  /// Reads a PDF affine matrix in [a b c d e f] order.
  PageTransform matrix() =>
      PageTransform(f32(), f32(), f32(), f32(), f32(), f32());

  /// Rejects truncated or overlong values before allocation or decoding.
  void _require(int length) {
    if (length < 0 || length > bytes.length - offset) {
      throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
    }
  }
}
