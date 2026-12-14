import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/native_evidence.dart';

/// Populates a valid page-space rectangle for native evidence tests.
void _setRect(NativeRect rect) {
  rect
    ..left = 0
    ..top = 0
    ..right = 10
    ..bottom = 10;
}

/// Exercises native-to-Dart evidence copying without any native engine.
void main() {
  test(
    'copies native text and glyph evidence before native memory changes',
    () {
      final arena = Arena();
      try {
        final page = arena<NativePage>();
        final spans = arena<NativeTextSpan>();
        final text = arena<Uint8>();
        final glyph = arena<Uint32>();
        text.value = 65;
        glyph.value = 42;
        page.ref
          ..pageIndex = 0
          ..rotationDegrees = 0
          ..textSpans = spans
          ..textCount = 1
          ..paths = nullptr
          ..pathCount = 0
          ..images = nullptr
          ..imageCount = 0
          ..hasMediaBox = 0
          ..hasCropBox = 0;
        _setRect(page.ref.bounds);
        _setRect(spans.ref.bounds);
        spans.ref
          ..utf8 = text
          ..utf8Length = 1
          ..fontId = nullptr
          ..fontIdLength = 0
          ..glyphCodes = glyph
          ..glyphCount = 1
          ..hasTransform = 0;
        final result = copyNativePage(page.ref, maxBytes: 4096);
        text.value = 66;
        glyph.value = 9;
        expect(result.textSpans.single.text, 'A');
        expect(result.textSpans.single.glyphCodes, [42]);
      } finally {
        arena.releaseAll();
      }
    },
  );

  test('rejects a missing native evidence array', () {
    final arena = Arena();
    try {
      final page = arena<NativePage>();
      page.ref
        ..textSpans = nullptr
        ..textCount = 1;
      expect(
        () => copyNativePage(page.ref, maxBytes: 4096),
        throwsFormatException,
      );
    } finally {
      arena.releaseAll();
    }
  });

  test('copies a vector path and rejects invalid command arity', () {
    final arena = Arena();
    try {
      final page = arena<NativePage>();
      final paths = arena<NativePath>();
      final command = arena<NativePathCommand>();
      page.ref
        ..pageIndex = 0
        ..rotationDegrees = 0
        ..paths = paths
        ..pathCount = 1;
      _setRect(page.ref.bounds);
      _setRect(paths.ref.bounds);
      paths.ref
        ..commands = command
        ..commandCount = 1
        ..paintFlags = 2
        ..clippingState = 1;
      command.ref
        ..operation = 2
        ..coordinateCount = 2;
      command.ref.coordinates[0] = 3;
      command.ref.coordinates[1] = 4;
      final result = copyNativePage(page.ref, maxBytes: 4096);
      command.ref.coordinates[0] = 99;
      expect(result.paths.single.commands.single.coordinates, [3, 4]);
      expect(result.paths.single.isClipped, isFalse);
      command.ref.coordinateCount = 7;
      expect(
        () => copyNativePage(page.ref, maxBytes: 4096),
        throwsFormatException,
      );
    } finally {
      arena.releaseAll();
    }
  });

  test('copies RGBA pixels and rejects a pixel count over budget', () {
    final arena = Arena();
    try {
      final raster = arena<NativeRaster>();
      final bytes = arena<Uint8>(4);
      bytes.asTypedList(4).setAll(0, [1, 2, 3, 4]);
      raster.ref
        ..width = 1
        ..height = 1
        ..pixels = bytes
        ..pixelsLength = 4;
      raster.ref.pageToImage
        ..a = 1
        ..b = 0
        ..c = 0
        ..d = 1
        ..e = 0
        ..f = 0;
      final result = copyNativeRaster(raster.ref, maxPixels: 1);
      bytes[0] = 9;
      expect(result.pixels, [1, 2, 3, 4]);
      expect(
        () => copyNativeRaster(raster.ref, maxPixels: 0),
        throwsFormatException,
      );
    } finally {
      arena.releaseAll();
    }
  });
}
