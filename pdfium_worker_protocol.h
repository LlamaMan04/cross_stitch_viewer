// Version 2 inspection protocol rejects protected sources. Integers are little-endian.
#ifndef PDFIUM_WORKER_PROTOCOL_H_
#define PDFIUM_WORKER_PROTOCOL_H_
#include <cstdint>
#include <cstdio>
#include <vector>

namespace protocol {
constexpr uint32_t kVersion = 2;
constexpr uint32_t kMaxSource = 256u * 1024 * 1024;
// Reads an exact number of bytes from the request pipe.
inline bool Read(void* data, size_t size) {
  return size == 0 || std::fread(data, 1, size, stdin) == size;
}
// Decodes a little-endian integer without relying on host byte order.
inline uint32_t Decode(const unsigned char* p) {
  return uint32_t(p[0]) | (uint32_t(p[1]) << 8) |
      (uint32_t(p[2]) << 16) | (uint32_t(p[3]) << 24);
}
// Writes a framed sequence of little-endian integers and flushes it.
inline bool Frame(const uint32_t* words, size_t count) {
  std::vector<unsigned char> frame((count + 1) * 4);
  for (size_t i = 0; i <= count; ++i) {
    const uint32_t value = i ? words[i - 1] : uint32_t(count * 4);
    for (size_t j = 0; j < 4; ++j) frame[i * 4 + j] = static_cast<unsigned char>(value >> (8 * j));
  }
  return std::fwrite(frame.data(), 1, frame.size(), stdout) == frame.size() && std::fflush(stdout) == 0;
}
// Announces protocol version and the largest source this worker accepts.
inline bool Handshake() {
  const uint32_t words[] = {kVersion, kMaxSource};
  return Frame(words, 2);
}
// Reads an inspect request: version, ID, operation, source limit, length, bytes.
inline bool Request(uint32_t* id, std::vector<unsigned char>* bytes, uint32_t* size) {
  unsigned char prefix[24];
  if (!Read(prefix, sizeof(prefix))) return false;
  const uint32_t frame = Decode(prefix);
  const uint32_t version = Decode(prefix + 4);
  *id = Decode(prefix + 8);
  const uint32_t operation = Decode(prefix + 12);
  const uint32_t limit = Decode(prefix + 16);
  *size = Decode(prefix + 20);
  if (version != kVersion || *id == 0 || operation != 1 || limit == 0 ||
      limit > kMaxSource || *size > limit || frame != 20u + *size) return false;
  bytes->resize(*size ? *size : 1);
  return Read(bytes->data(), *size);
}
// Returns a typed page count, encrypted error, or malformed error.
inline bool Response(uint32_t id, int32_t result) {
  const uint32_t type = result >= 0 ? 1 : result == -1 ? 2 : 3;
  const uint32_t words[] = {kVersion, id, type, result >= 0 ? uint32_t(result) : 0u};
  return Frame(words, 4);
}
}  // namespace protocol
#endif
