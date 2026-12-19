// Version 3 protocol carries bounded inspection or extraction requests.
#ifndef PDFIUM_WORKER_PROTOCOL_H_
#define PDFIUM_WORKER_PROTOCOL_H_
#include <cstdint>
#include <cstdio>
#include <vector>

namespace protocol {
constexpr uint32_t kVersion = 3;
constexpr uint32_t kMaxSource = 256u * 1024 * 1024;
constexpr uint32_t kMaxEvidence = 16u * 1024 * 1024;

// One validated request and its operation-specific limits.
struct RequestData {
  uint32_t id = 0;
  uint32_t operation = 0;
  uint32_t source_limit = 0;
  uint32_t page_index = 0;
  uint32_t object_limit = 0;
  uint32_t depth_limit = 0;
  uint32_t evidence_limit = 0;
  uint32_t byte_size = 0;
  std::vector<unsigned char> bytes;
};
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
// Reads a bounded inspection or extraction request and its copied source bytes.
inline bool Request(RequestData* request) {
  unsigned char prefix[24];
  if (!Read(prefix, sizeof(prefix))) return false;
  const uint32_t frame = Decode(prefix);
  const uint32_t version = Decode(prefix + 4);
  request->id = Decode(prefix + 8);
  request->operation = Decode(prefix + 12);
  request->source_limit = Decode(prefix + 16);
  const uint32_t size = Decode(prefix + 20);
  request->byte_size = size;
  const uint32_t arguments = request->operation == 1 ? 0u : 16u;
  if (version != kVersion || request->id == 0 ||
      (request->operation != 1 && request->operation != 2) ||
      request->source_limit == 0 || request->source_limit > kMaxSource ||
      size > request->source_limit || frame != 20u + arguments + size) return false;
  if (request->operation == 2) {
    unsigned char options[16];
    if (!Read(options, sizeof(options))) return false;
    request->page_index = Decode(options);
    request->object_limit = Decode(options + 4);
    request->depth_limit = Decode(options + 8);
    request->evidence_limit = Decode(options + 12);
    if (request->object_limit == 0 || request->depth_limit > 1024 ||
        request->evidence_limit == 0 || request->evidence_limit > kMaxEvidence) return false;
  }
  request->bytes.resize(size ? size : 1);
  return Read(request->bytes.data(), size);
}

// Returns a typed response with an optional bounded result payload.
inline bool Response(uint32_t id, uint32_t type, const unsigned char* payload,
                     uint32_t payload_size) {
  if (payload_size > kMaxEvidence) return false;
  const uint32_t values[] = {16u + payload_size, kVersion, id, type, payload_size};
  unsigned char header[20];
  for (size_t index = 0; index < 5; ++index) {
    for (size_t byte = 0; byte < 4; ++byte) {
      header[index * 4 + byte] = static_cast<unsigned char>(values[index] >> (byte * 8));
    }
  }
  if (std::fwrite(header, 1, sizeof(header), stdout) != sizeof(header) ||
      std::fflush(stdout) != 0) return false;
  return payload_size == 0 ||
      (std::fwrite(payload, 1, payload_size, stdout) == payload_size && std::fflush(stdout) == 0);
}
}  // namespace protocol
#endif
