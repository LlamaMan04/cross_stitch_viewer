// A single-use PDFium inspection process. Standard output contains one result.
#include <dlfcn.h>
#include <unistd.h>

#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

// Read a complete request or reject a truncated pipe.
static bool ReadAll(void* data, size_t size) {
  return size == 0 || std::fread(data, 1, size, stdin) == size;
}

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
  const auto error = reinterpret_cast<Error>(dlsym(module, "FPDF_GetLastError"));
  const auto close = reinterpret_cast<Close>(dlsym(module, "FPDF_CloseDocument"));
  if (!init || !destroy || !load || !count || !error || !close) {
    dlclose(module);
    return 1;
  }

  // Decode the provisional protocol's bounded little-endian source length.
  unsigned char header[4];
  if (!ReadAll(header, sizeof(header))) return 1;
  const uint32_t size = static_cast<uint32_t>(header[0]) |
      (static_cast<uint32_t>(header[1]) << 8) |
      (static_cast<uint32_t>(header[2]) << 16) |
      (static_cast<uint32_t>(header[3]) << 24);
  if (size > 256u * 1024 * 1024) return 1;
  std::vector<unsigned char> bytes(size ? size : 1);
  if (!ReadAll(bytes.data(), size)) return 1;

  init();
  void* document = load(bytes.data(), size, nullptr);
  // Negative results are redacted errors; nonnegative values are page counts.
  const int32_t result = document ? count(document) : (error() == 4 ? -1 : -2);
  if (document) close(document);
  destroy();
  const uint32_t encoded = static_cast<uint32_t>(result);
  const unsigned char response[4] = {
      static_cast<unsigned char>(encoded),
      static_cast<unsigned char>(encoded >> 8),
      static_cast<unsigned char>(encoded >> 16),
      static_cast<unsigned char>(encoded >> 24)};
  const bool written = std::fwrite(response, 1, sizeof(response), stdout) == sizeof(response)
      && std::fflush(stdout) == 0;
  dlclose(module);
  return written ? 0 : 1;
}
