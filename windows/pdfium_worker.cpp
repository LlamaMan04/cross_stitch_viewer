// A single-use PDFium inspection process. Standard output contains one result.
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <cstdint>
#include <cstdio>
#include <vector>

// Read a complete request or reject a truncated pipe.
static bool ReadAll(void* data, size_t size) {
  return size == 0 || fread(data, 1, size, stdin) == size;
}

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
  auto error = reinterpret_cast<Error>(GetProcAddress(dll, "FPDF_GetLastError"));
  auto close = reinterpret_cast<Close>(GetProcAddress(dll, "FPDF_CloseDocument"));
  if (!init || !destroy || !load || !count || !error || !close) return 1;
  // The temporary protocol accepts a bounded 32-bit little-endian byte count.
  uint32_t size = 0;
  if (!ReadAll(&size, sizeof(size)) || size > 256u * 1024 * 1024) return 1;
  std::vector<unsigned char> bytes(size ? size : 1);
  if (!ReadAll(bytes.data(), size)) return 1;
  init();
  void* document = load(bytes.data(), size, nullptr);
  // Negative values represent redacted failures; nonnegative values are counts.
  int32_t result = document ? count(document) : (error() == 4 ? -1 : -2);
  if (document) close(document);
  destroy();
  bool written = fwrite(&result, 1, sizeof(result), stdout) == sizeof(result);
  fflush(stdout);
  FreeLibrary(dll);
  return written ? 0 : 1;
}
