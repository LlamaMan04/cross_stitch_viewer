import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Finds Dart's executable without passing a library path through a shell.
Future<String> _dartExecutable() async {
  if (!Platform.isWindows) return 'dart';
  final explicit = Platform.environment['PDF_EVAL_DART_EXECUTABLE'];
  if (explicit != null && explicit.isNotEmpty) return explicit;
  final lookup = await Process.run('where.exe', ['dart.bat']);
  if (lookup.exitCode != 0) {
    throw StateError(
      'Set PDF_EVAL_DART_EXECUTABLE to the Dart SDK executable.',
    );
  }
  // Flutter's dart.bat resides in bin, alongside the cached Dart SDK.
  final batchPath = (lookup.stdout as String)
      .trim()
      .split(RegExp(r'\r?\n'))
      .first;
  final executable =
      '${File(batchPath).parent.path}\\cache\\dart-sdk\\bin\\dart.exe';
  if (!File(executable).existsSync()) {
    throw StateError(
      'Set PDF_EVAL_DART_EXECUTABLE to the Dart SDK executable.',
    );
  }
  return executable;
}

/// Runs each native engine in its own Dart process to isolate native libraries.
void main() {
  for (final engine in ['MUPDF', 'POPPLER', 'PDFIUM']) {
    final path = Platform.environment['PDF_EVAL_${engine}_DLL'];
    test(
      '$engine native FFI inspection',
      () async {
        // A fresh process prevents native DLL name collisions with Flutter itself.
        final result = await Process.run(await _dartExecutable(), [
          'run',
          'tools/pdf_engine_eval/native/native_inspection_runner.dart',
          path!,
        ]);
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
      },
      skip: path == null || path.isEmpty
          ? 'Set PDF_EVAL_${engine}_DLL to the native library.'
          : false,
    );
  }
}
