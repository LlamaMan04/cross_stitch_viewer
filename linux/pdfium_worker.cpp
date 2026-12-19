// A single-use PDFium inspection process. Standard output contains one result.
#include <dlfcn.h>
#include <unistd.h>

#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

#include "../pdfium_worker_protocol.h"

int main() {
  // Resolve the library relative to this executable, independent of cwd.
  std::vector<char> path(4096);
  const ssize_t length = readlink("/proc/self/exe", path.data(), path.size());
  if (length <= 0 || static_cast<size_t>(length) >= path.size()) return 1;
  const std::string executable(path.data(), static_cast<size_t>(length));
  const size_t separator = executable.rfind('/');
  if (separator == std::string::npos) return 1;
  const std::string library = executable.substr(0, separator) + "/lib/libpdfium.so";
  void* module = dlopen(library.c_str(), RTLD_NOW | RTLD_LOCAL);
  if (!module) return 1;

  // Resolve the public API from the PDFium asset bundled with the app.
  using Init = void (*)();
  using Load = void* (*)(const void*, size_t, const char*);
  using Count = int (*)(void*);
  using Error = unsigned long (*)();
  using Close = void (*)(void*);
  const auto init = reinterpret_cast<Init>(dlsym(module, "FPDF_InitLibrary"));
  const auto destroy = reinterpret_cast<Init>(dlsym(module, "FPDF_DestroyLibrary"));
  const auto load = reinterpret_cast<Load>(dlsym(module, "FPDF_LoadMemDocument64"));
  const auto count = reinterpret_cast<Count>(dlsym(module, "FPDF_GetPageCount"));
  const auto security = reinterpret_cast<Count>(dlsym(module, "FPDF_GetSecurityHandlerRevision"));
  const auto error = reinterpret_cast<Error>(dlsym(module, "FPDF_GetLastError"));
  const auto close = reinterpret_cast<Close>(dlsym(module, "FPDF_CloseDocument"));
  if (!init || !destroy || !load || !count || !security || !error || !close) {
    dlclose(module);
    return 1;
  }

  // Negotiate the protocol before accepting a bounded inspection request.
  uint32_t id = 0;
  uint32_t size = 0;
  std::vector<unsigned char> bytes;
  if (!protocol::Handshake() || !protocol::Request(&id, &bytes, &size)) return 1;
  init();
  void* document = load(bytes.data(), size, nullptr);
  // Negative results are redacted errors; nonnegative values are page counts.
  const int32_t result = document ? (security(document) == -1 ? count(document) : -1)
                                  : (error() == 4 ? -1 : -2);
  if (document) close(document);
  destroy();
  const bool written = protocol::Response(id, result);
  dlclose(module);
  return written ? 0 : 1;
}
