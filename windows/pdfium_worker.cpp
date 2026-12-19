// A single-use PDFium inspection process. Standard output contains one result.
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <cstdint>
#include <cstdio>
#include <vector>

#include "../pdfium_worker_protocol.h"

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
  auto init = reinterpret_cast<Init>(GetProcAddress(dll, "FPDF_InitLibrary"));
  auto destroy = reinterpret_cast<Init>(GetProcAddress(dll, "FPDF_DestroyLibrary"));
  auto load = reinterpret_cast<Load>(GetProcAddress(dll, "FPDF_LoadMemDocument64"));
  auto count = reinterpret_cast<Count>(GetProcAddress(dll, "FPDF_GetPageCount"));
  auto security = reinterpret_cast<Count>(GetProcAddress(dll, "FPDF_GetSecurityHandlerRevision"));
  auto error = reinterpret_cast<Error>(GetProcAddress(dll, "FPDF_GetLastError"));
  auto close = reinterpret_cast<Close>(GetProcAddress(dll, "FPDF_CloseDocument"));
  if (!init || !destroy || !load || !count || !security || !error || !close) return 1;
  // Negotiate the protocol before accepting a bounded inspection request.
  uint32_t id = 0;
  uint32_t size = 0;
  std::vector<unsigned char> bytes;
  if (!protocol::Handshake() || !protocol::Request(&id, &bytes, &size)) return 1;
  init();
  void* document = load(bytes.data(), size, nullptr);
  // Negative values represent redacted failures; nonnegative values are counts.
  int32_t result = document ? (security(document) == -1 ? count(document) : -1)
                            : (error() == 4 ? -1 : -2);
  if (document) close(document);
  destroy();
  const bool written = protocol::Response(id, result);
  FreeLibrary(dll);
  return written ? 0 : 1;
}
