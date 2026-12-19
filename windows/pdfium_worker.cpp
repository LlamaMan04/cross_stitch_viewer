// A single-use PDFium inspection process. Standard output contains one result.
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <cstdint>
#include <cstdio>
#include <vector>

#include "../pdfium_worker_extract.h"

int main() {
  _setmode(_fileno(stdin), _O_BINARY);
  _setmode(_fileno(stdout), _O_BINARY);
  // Resolve the DLL beside this executable, never through the current directory.
  wchar_t path[32768];
  DWORD length = GetModuleFileNameW(nullptr, path, 32768);
  if (!length || length >= 32768) return 1;
  while (length && path[length - 1] != L'\\') --length;
  if (!length || length + 11 >= 32768) return 1;
  const wchar_t name[] = L"pdfium.dll";
  for (size_t i = 0; i < sizeof(name) / sizeof(name[0]); ++i) path[length + i] = name[i];
  HMODULE dll = LoadLibraryExW(path, nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!dll) return 1;
  // PDFium's public C API is resolved explicitly from the pinned native asset.
  using Init = void (*)();
  using Load = void* (*)(const void*, size_t, const char*);
  using Count = int (*)(void*);
  using Error = unsigned long (*)();
  using Close = void (*)(void*);
  auto lookup = [dll](const char* name) -> void* {
    return reinterpret_cast<void*>(GetProcAddress(dll, name));
  };
  auto init = reinterpret_cast<Init>(lookup("FPDF_InitLibrary"));
  auto destroy = reinterpret_cast<Init>(lookup("FPDF_DestroyLibrary"));
  auto load = reinterpret_cast<Load>(lookup("FPDF_LoadMemDocument64"));
  auto count = reinterpret_cast<Count>(lookup("FPDF_GetPageCount"));
  auto security = reinterpret_cast<Count>(lookup("FPDF_GetSecurityHandlerRevision"));
  auto error = reinterpret_cast<Error>(lookup("FPDF_GetLastError"));
  auto close = reinterpret_cast<Close>(lookup("FPDF_CloseDocument"));
  if (!init || !destroy || !load || !count || !security || !error || !close) return 1;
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
  FreeLibrary(dll);
  return written ? 0 : 1;
}
