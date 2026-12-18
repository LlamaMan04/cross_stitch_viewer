import 'dart:ffi';
import 'dart:io';

/// Locates the release-bundle helper when Flutter's test runner is unbundled.
String? pdfiumTestWorker() {
  if (Platform.isWindows) {
    return File('build/windows/x64/runner/Release/pdfium_worker.exe')
        .absolute
        .path;
  }
  if (Platform.isLinux) {
    final architecture = Abi.current() == Abi.linuxArm64 ? 'arm64' : 'x64';
    return File('build/linux/$architecture/release/bundle/pdfium_worker')
        .absolute
        .path;
  }
  return null;
}
