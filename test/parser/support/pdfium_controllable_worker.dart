import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

/// Writes protocol words using little-endian encoding.
Future<void> writeWords(List<int> words) async {
  final data = ByteData(words.length * 4);
  for (var i = 0; i < words.length; i++) {
    data.setUint32(i * 4, words[i], Endian.little);
  }
  stdout.add(data.buffer.asUint8List());
  await stdout.flush();
}

/// Stays alive until the parent terminates this helper.
Future<void> hang() {
  Timer.periodic(const Duration(seconds: 1), (_) {});
  return Completer<void>().future;
}

/// Simulates a native process crash in this separate executable only.
void crash() {
  final library = DynamicLibrary.open(
    Platform.isWindows ? 'msvcrt.dll' : 'libc.so.6',
  );
  final abort = library.lookupFunction<Void Function(), void Function()>(
    'abort',
  );
  abort();
}

/// Implements controllable startup and inspection responses for integration tests.
Future<void> main(List<String> args) async {
  final mode = args.isEmpty ? 'request' : args.first;
  if (mode == 'startupHang') return hang();
  if (mode == 'startupCrash') exit(23);
  if (mode == 'badHello') return writeWords([8, 99, 256 * 1024 * 1024]);
  await writeWords([8, 1, 256 * 1024 * 1024]);
  if (mode == 'brokenPipe') exit(24);
  final input = await stdin.fold<List<int>>(
    [],
    (bytes, chunk) => bytes..addAll(chunk),
  );
  if (args.length > 1) await File(args[1]).writeAsString('$pid');
  if (input.length < 25) exit(25);
  switch (input[24]) {
    case 1:
      return hang();
    case 2:
      crash();
      return;
    case 3:
      return writeWords([16, 1]);
    case 4:
      return writeWords([16, 1, 9, 1, 2]);
    case 5:
      return writeWords([100, 1, 1, 1, 2, 7, 8, 9, 10]);
    case 6:
      return writeWords([16, 2, 1, 1, 2]);
    case 7:
      return writeWords([16, 1, 1, 7, 0]);
    default:
      return writeWords([16, 1, 1, 1, 2]);
  }
}
