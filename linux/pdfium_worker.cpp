// A single-use PDFium inspection process. Standard output contains one result.
#include <dlfcn.h>
#include <unistd.h>

#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

#include "../pdfium_worker_extract.h"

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
  auto lookup = [module](const char* name) -> void* { return dlsym(module, name); };
  const auto init = reinterpret_cast<Init>(lookup("FPDF_InitLibrary"));
  const auto destroy = reinterpret_cast<Init>(lookup("FPDF_DestroyLibrary"));
  const auto load = reinterpret_cast<Load>(lookup("FPDF_LoadMemDocument64"));
  const auto count = reinterpret_cast<Count>(lookup("FPDF_GetPageCount"));
  const auto security = reinterpret_cast<Count>(lookup("FPDF_GetSecurityHandlerRevision"));
  const auto error = reinterpret_cast<Error>(lookup("FPDF_GetLastError"));
  const auto close = reinterpret_cast<Close>(lookup("FPDF_CloseDocument"));
  if (!init || !destroy || !load || !count || !security || !error || !close) {
    dlclose(module);
    return 1;
  }

  protocol::RequestData request;
  if (!protocol::Handshake() || !protocol::Request(&request)) return 1;
  init();
  void* document = load(request.bytes.data(), request.byte_size, nullptr);
  uint32_t response_type = 7;
  std::vector<unsigned char> payload;
  if (!document) response_type = error() == 4 ? 2 : 3;
  else if (security(document) != -1) response_type = 2;
  else if (request.operation == 1) {
    const int page_count = count(document);
    if (page_count < 0) response_type = 3;
    else {
      response_type = 1;
      payload = {static_cast<unsigned char>(page_count),
                 static_cast<unsigned char>(page_count >> 8),
                 static_cast<unsigned char>(page_count >> 16),
                 static_cast<unsigned char>(page_count >> 24)};
    }
  } else {
    extraction::Api api{};
    const int page_count = count(document);
    if (!extraction::LoadApi(lookup, &api)) response_type = 7;
    else if (page_count < 0 || request.page_index >= static_cast<uint32_t>(page_count)) response_type = 6;
    else {
      extraction::Writer writer(request.evidence_limit);
      std::set<std::string> omissions;
      if (extraction::Extract(api, document, request, &writer, &omissions)) {
        response_type = 4;
        payload = writer.take_data();
      } else response_type = 6;
    }
  }
  if (document) close(document);
  destroy();
  const bool written = protocol::Response(request.id, response_type,
      payload.empty() ? nullptr : payload.data(), static_cast<uint32_t>(payload.size()));
  dlclose(module);
  return written ? 0 : 1;
}
