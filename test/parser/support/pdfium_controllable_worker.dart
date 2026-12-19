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

/// Implements controllable startup and version-3 worker responses for tests.
Future<void> main(List<String> args) async {
  final mode = args.isEmpty ? 'request' : args.first;
  if (mode == 'startupHang') return hang();
  if (mode == 'startupCrash') exit(23);
  if (mode == 'badHello') return writeWords([8, 99, 256 * 1024 * 1024]);
  await writeWords([8, 3, 256 * 1024 * 1024]);
  if (mode == 'brokenPipe') exit(24);
  final input = await stdin.fold<List<int>>(
    [],
    (bytes, chunk) => bytes..addAll(chunk),
  );
  if (args.length > 1) await File(args[1]).writeAsString('$pid');
  if (input.length < 25) exit(25);
  final operation = ByteData.sublistView(Uint8List.fromList(input))
      .getUint32(12, Endian.little);
  final requestBodyOffset = operation == 2 ? 40 : 24;
  if (input.length <= requestBodyOffset) exit(25);
  switch (input[requestBodyOffset]) {
    case 1:
      return hang();
    case 2:
      crash();
      return;
    case 3:
      return writeWords([16, 3]);
    case 4:
      return writeWords([16, 3, 9, 1, 0]);
    case 5:
      return writeWords([0xffffffff, 3, 1, 1, 0]);
    case 6:
      return writeWords([16, 2, 1, 1, 0]);
    case 7:
      return writeWords([16, 3, 1, 1, 0]);
    case 8:
      return writeWords([20, 3, 1, 4, 4, 1]);
    default:
      return writeWords([20, 3, 1, 1, 4, 2]);
  }
}
