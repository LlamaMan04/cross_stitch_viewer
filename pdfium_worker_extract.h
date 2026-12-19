// Bounded extraction helpers shared by the Windows and Linux workers.
#ifndef PDFIUM_WORKER_EXTRACT_H_
#define PDFIUM_WORKER_EXTRACT_H_

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "pdfium_worker_protocol.h"

namespace extraction {
using Handle = void*;

struct Matrix {
  float a, b, c, d, e, f;
};

struct ImageMetadata {
  uint32_t width;
  uint32_t height;
  float horizontal_dpi;
  float vertical_dpi;
  uint32_t bits_per_pixel;
  int32_t colorspace;
  int32_t marked_content_id;
};

struct Api {
  int (*page_count)(Handle);
  Handle (*load_page)(Handle, int);
  void (*close_page)(Handle);
  int (*page_rotation)(Handle);
  int (*media_box)(Handle, float*, float*, float*, float*);
  int (*crop_box)(Handle, float*, float*, float*, float*);
  Handle (*text_load)(Handle);
  void (*text_close)(Handle);
  int (*text_count)(Handle);
  uint32_t (*text_unicode)(Handle, int);
  Handle (*text_object)(Handle, int);
  unsigned long (*text_font_info)(Handle, int, void*, unsigned long, int*);
  int (*text_char_box)(Handle, int, double*, double*, double*, double*);
  int (*text_matrix)(Handle, int, Matrix*);
  int (*page_object_count)(Handle);
  Handle (*page_object)(Handle, int);
  int (*object_type)(Handle);
  int (*object_bounds)(Handle, float*, float*, float*, float*);
  int (*object_matrix)(Handle, Matrix*);
  int (*path_segment_count)(Handle);
  Handle (*path_segment)(Handle, int);
  int (*segment_type)(Handle);
  int (*segment_point)(Handle, float*, float*);
  int (*segment_close)(Handle);
  int (*path_draw_mode)(Handle, int*, int*);
  int (*form_object_count)(Handle);
  Handle (*form_object)(Handle, unsigned long);
  int (*image_metadata)(Handle, Handle, ImageMetadata*);
};

// Appends bounded little-endian fields to one extraction response.
class Writer {
 public:
  explicit Writer(uint32_t maximum) : maximum_(maximum) {}

  // Adds one unsigned integer.
  bool u32(uint32_t value) {
    unsigned char bytes[4] = {
        static_cast<unsigned char>(value),
        static_cast<unsigned char>(value >> 8),
        static_cast<unsigned char>(value >> 16),
        static_cast<unsigned char>(value >> 24)};
    return raw(bytes, sizeof(bytes));
  }

  // Adds one signed integer while preserving its two's-complement bits.
  bool i32(int32_t value) { return u32(static_cast<uint32_t>(value)); }

  // Adds one finite IEEE-754 single-precision value.
  bool f32(float value) {
    if (!std::isfinite(value)) return false;
    uint32_t bits;
    std::memcpy(&bits, &value, sizeof(bits));
    return u32(bits);
  }

  // Adds bytes without allocating beyond the configured evidence ceiling.
  bool raw(const void* bytes, size_t length) {
    if (length > maximum_ || data_.size() > maximum_ - length) return false;
    const auto* first = static_cast<const unsigned char*>(bytes);
    data_.insert(data_.end(), first, first + length);
    return true;
  }

  // Adds a length-prefixed UTF-8 value.
  bool string(const std::string& value) {
    return value.size() <= UINT32_MAX && u32(static_cast<uint32_t>(value.size())) &&
        raw(value.data(), value.size());
  }

  // Reserves a count field that is filled after a bounded traversal.
  size_t reserve_u32() {
    const size_t position = data_.size();
    u32(0);
    return position;
  }

  // Replaces an earlier count field.
  void patch_u32(size_t position, uint32_t value) {
    if (position + 4 > data_.size()) return;
    for (size_t index = 0; index < 4; ++index) {
      data_[position + index] = static_cast<unsigned char>(value >> (index * 8));
    }
  }

  // Exposes the immutable response bytes for IPC.
  const std::vector<unsigned char>& data() const { return data_; }

  // Moves the bounded payload into its IPC owner without a second full copy.
  std::vector<unsigned char> take_data() { return std::move(data_); }

 private:
  uint32_t maximum_;
  std::vector<unsigned char> data_;
};

// Writes a PDF user-space box in left, bottom, right, top order.
inline bool Rect(Writer* writer, float left, float bottom, float right, float top) {
  return writer->f32(left) && writer->f32(bottom) && writer->f32(right) && writer->f32(top);
}

// Writes a six-value PDF affine matrix.
inline bool MatrixValue(Writer* writer, const Matrix& value) {
  return writer->f32(value.a) && writer->f32(value.b) && writer->f32(value.c) &&
      writer->f32(value.d) && writer->f32(value.e) && writer->f32(value.f);
}

// Composes an outer matrix after an inner matrix.
inline Matrix Compose(const Matrix& outer, const Matrix& inner) {
  return Matrix{
      outer.a * inner.a + outer.c * inner.b,
      outer.b * inner.a + outer.d * inner.b,
      outer.a * inner.c + outer.c * inner.d,
      outer.b * inner.c + outer.d * inner.d,
      outer.a * inner.e + outer.c * inner.f + outer.e,
      outer.b * inner.e + outer.d * inner.f + outer.f};
}

// Resolves the extraction API from the worker's explicitly loaded PDFium DLL.
template <typename Lookup>
inline bool LoadApi(Lookup lookup, Api* api) {
#define PDFIUM_REQUIRED(field, type, symbol) \
  api->field = reinterpret_cast<type>(lookup(symbol)); \
  if (!api->field) return false
#define PDFIUM_OPTIONAL(field, type, symbol) \
  api->field = reinterpret_cast<type>(lookup(symbol))
  PDFIUM_REQUIRED(page_count, int (*)(Handle), "FPDF_GetPageCount");
  PDFIUM_REQUIRED(load_page, Handle (*)(Handle, int), "FPDF_LoadPage");
  PDFIUM_REQUIRED(close_page, void (*)(Handle), "FPDF_ClosePage");
  PDFIUM_REQUIRED(page_rotation, int (*)(Handle), "FPDFPage_GetRotation");
  PDFIUM_OPTIONAL(media_box, int (*)(Handle, float*, float*, float*, float*), "FPDFPage_GetMediaBox");
  PDFIUM_OPTIONAL(crop_box, int (*)(Handle, float*, float*, float*, float*), "FPDFPage_GetCropBox");
  PDFIUM_REQUIRED(text_load, Handle (*)(Handle), "FPDFText_LoadPage");
  PDFIUM_REQUIRED(text_close, void (*)(Handle), "FPDFText_ClosePage");
  PDFIUM_REQUIRED(text_count, int (*)(Handle), "FPDFText_CountChars");
  PDFIUM_REQUIRED(text_unicode, uint32_t (*)(Handle, int), "FPDFText_GetUnicode");
  PDFIUM_OPTIONAL(text_object, Handle (*)(Handle, int), "FPDFText_GetTextObject");
  PDFIUM_OPTIONAL(text_font_info, unsigned long (*)(Handle, int, void*, unsigned long, int*), "FPDFText_GetFontInfo");
  PDFIUM_REQUIRED(text_char_box, int (*)(Handle, int, double*, double*, double*, double*), "FPDFText_GetCharBox");
  PDFIUM_OPTIONAL(text_matrix, int (*)(Handle, int, Matrix*), "FPDFText_GetMatrix");
  PDFIUM_REQUIRED(page_object_count, int (*)(Handle), "FPDFPage_CountObjects");
  PDFIUM_REQUIRED(page_object, Handle (*)(Handle, int), "FPDFPage_GetObject");
  PDFIUM_REQUIRED(object_type, int (*)(Handle), "FPDFPageObj_GetType");
  PDFIUM_REQUIRED(object_bounds, int (*)(Handle, float*, float*, float*, float*), "FPDFPageObj_GetBounds");
  PDFIUM_REQUIRED(object_matrix, int (*)(Handle, Matrix*), "FPDFPageObj_GetMatrix");
  PDFIUM_REQUIRED(path_segment_count, int (*)(Handle), "FPDFPath_CountSegments");
  PDFIUM_REQUIRED(path_segment, Handle (*)(Handle, int), "FPDFPath_GetPathSegment");
  PDFIUM_REQUIRED(segment_type, int (*)(Handle), "FPDFPathSegment_GetType");
  PDFIUM_REQUIRED(segment_point, int (*)(Handle, float*, float*), "FPDFPathSegment_GetPoint");
  PDFIUM_REQUIRED(segment_close, int (*)(Handle), "FPDFPathSegment_GetClose");
  PDFIUM_REQUIRED(path_draw_mode, int (*)(Handle, int*, int*), "FPDFPath_GetDrawMode");
  PDFIUM_OPTIONAL(form_object_count, int (*)(Handle), "FPDFFormObj_CountObjects");
  PDFIUM_OPTIONAL(form_object, Handle (*)(Handle, unsigned long), "FPDFFormObj_GetObject");
  PDFIUM_OPTIONAL(image_metadata, int (*)(Handle, Handle, ImageMetadata*), "FPDFImageObj_GetImageMetadata");
#undef PDFIUM_REQUIRED
#undef PDFIUM_OPTIONAL
  return true;
}

// Encodes one valid Unicode scalar as UTF-8 without substituting unknown text.
inline bool ScalarUtf8(uint32_t scalar, std::string* output) {
  if (scalar == 0 || scalar > 0x10ffff || (scalar >= 0xd800 && scalar <= 0xdfff)) return false;
  if (scalar < 0x80) output->push_back(static_cast<char>(scalar));
  else if (scalar < 0x800) {
    output->push_back(static_cast<char>(0xc0 | (scalar >> 6)));
    output->push_back(static_cast<char>(0x80 | (scalar & 63)));
  } else if (scalar < 0x10000) {
    output->push_back(static_cast<char>(0xe0 | (scalar >> 12)));
    output->push_back(static_cast<char>(0x80 | ((scalar >> 6) & 63)));
    output->push_back(static_cast<char>(0x80 | (scalar & 63)));
  } else {
    output->push_back(static_cast<char>(0xf0 | (scalar >> 18)));
    output->push_back(static_cast<char>(0x80 | ((scalar >> 12) & 63)));
    output->push_back(static_cast<char>(0x80 | ((scalar >> 6) & 63)));
    output->push_back(static_cast<char>(0x80 | (scalar & 63)));
  }
  return true;
}

// Bounded character record copied from a PDFium text page.
struct Character {
  bool has_text = false;
  std::string text;
  bool has_box = false;
  float left = 0, bottom = 0, right = 0, top = 0;
};

// Image metadata retained during the single bounded page-object traversal.
struct ImageRecord {
  float left, bottom, right, top;
  uint32_t width, height;
  int32_t colorspace;
  Matrix transform;
};

// Writes grouped text evidence with explicit per-character gaps.
inline bool WriteTextGroup(Writer* writer, const Api& api,
                           const std::vector<Character>& characters,
                           size_t first, size_t last, Handle text_page,
                           std::set<std::string>* omissions) {
  std::vector<Character> group(characters.begin() + first, characters.begin() + last);
  bool has_bounds = false;
  float left = 0, bottom = 0, right = 0, top = 0;
  std::string text;
  for (const Character& character : group) {
    if (character.has_text) text += character.text;
    if (!character.has_box) continue;
    if (!has_bounds) {
      left = character.left; bottom = character.bottom;
      right = character.right; top = character.top; has_bounds = true;
    } else {
      left = std::min(left, character.left); bottom = std::min(bottom, character.bottom);
      right = std::max(right, character.right); top = std::max(top, character.top);
    }
  }
  if (!has_bounds || right <= left || top <= bottom) {
    omissions->insert("text_bounds_unavailable");
    return true;
  }
  if (group.size() > UINT32_MAX || !writer->string(text) ||
      !Rect(writer, left, bottom, right, top)) return false;

  // Face names describe the font; they are not stable document font IDs.
  char font_name[1024] = {};
  int font_flags = -1;
  const unsigned long font_length = api.text_font_info
      ? api.text_font_info(text_page, static_cast<int>(first), font_name,
                           sizeof(font_name), &font_flags)
      : 0;
  std::string font_face;
  if (font_length > 0 && font_length <= sizeof(font_name) && font_name[font_length - 1] == '\0') {
    font_face.assign(font_name, static_cast<size_t>(font_length - 1));
  } else {
    font_flags = -1;
    omissions->insert("font_metadata_unavailable");
  }

  const bool any_text = std::any_of(group.begin(), group.end(), [](const Character& c) { return c.has_text; });
  const bool all_text = std::all_of(group.begin(), group.end(), [](const Character& c) { return c.has_text; });
  const bool any_box = std::any_of(group.begin(), group.end(), [](const Character& c) { return c.has_box; });
  const bool all_box = std::all_of(group.begin(), group.end(), [](const Character& c) { return c.has_box; });
  const uint32_t text_status = all_text ? 0u : any_text ? 1u : 2u;
  const uint32_t box_status = all_box ? 0u : any_box ? 1u : 2u;
  if (!writer->string(font_face) || !writer->i32(font_flags) ||
      !writer->u32(text_status) || !writer->u32(text_status) || !writer->u32(box_status) ||
      !writer->u32(static_cast<uint32_t>(group.size()))) return false;
  if (!all_text) omissions->insert("text_unicode_incomplete");
  if (!all_box) omissions->insert("text_bounds_incomplete");
  for (const Character& character : group) {
    if (!character.has_text) {
      if (!writer->u32(UINT32_MAX)) return false;
    } else if (!writer->string(character.text)) return false;
    if (!writer->u32(character.has_box ? 1u : 0u) ||
        (character.has_box && !Rect(writer, character.left, character.bottom, character.right, character.top))) return false;
  }
  Matrix transform{};
  const bool has_transform = api.text_matrix &&
      api.text_matrix(text_page, static_cast<int>(first), &transform) != 0;
  if (!writer->u32(has_transform ? 1u : 0u) ||
      (has_transform && !MatrixValue(writer, transform))) {
    return false;
  }
  if (!has_transform) omissions->insert("text_transform_unavailable");
  return true;
}

// Serializes a bounded path/form tree using pointer-free snapshots.
inline bool WriteObject(Writer* writer, const Api& api, Handle page, Handle object,
                        const Matrix& parent_transform, uint32_t depth,
                        uint32_t max_depth, uint32_t max_objects, uint32_t* visited,
                        size_t max_images, std::vector<uintptr_t>* active,
                        std::vector<ImageRecord>* images,
                        std::set<std::string>* omissions, uint32_t* path_count) {
  if (depth > max_depth) { omissions->insert("depth_limit"); return true; }
  if (*visited >= max_objects) { omissions->insert("object_limit"); return true; }
  const uintptr_t identity = reinterpret_cast<uintptr_t>(object);
  if (std::find(active->begin(), active->end(), identity) != active->end()) {
    omissions->insert("form_cycle");
    return true;
  }
  ++*visited;
  const int type = api.object_type(object);
  if (type == 1) return true;  // Text is emitted by the text API.
  Matrix matrix{1, 0, 0, 1, 0, 0};
  const bool has_matrix = api.object_matrix(object, &matrix) != 0;
  if (type == 3) {
    if (images->size() >= max_images) {
      omissions->insert("image_evidence_limit");
      return true;
    }
    ImageMetadata metadata{};
    if (!has_matrix) omissions->insert("object_matrix_unavailable");
    else if (!api.image_metadata || !api.image_metadata(object, page, &metadata) ||
             !metadata.width || !metadata.height) omissions->insert("image_metadata_unavailable");
    else {
      const Matrix combined = Compose(parent_transform, matrix);
      const float x1 = combined.e, y1 = combined.f;
      const float x2 = combined.a + combined.e, y2 = combined.b + combined.f;
      const float x3 = combined.c + combined.e, y3 = combined.d + combined.f;
      const float x4 = combined.a + combined.c + combined.e, y4 = combined.b + combined.d + combined.f;
      images->push_back(ImageRecord{
          std::min(std::min(x1, x2), std::min(x3, x4)),
          std::min(std::min(y1, y2), std::min(y3, y4)),
          std::max(std::max(x1, x2), std::max(x3, x4)),
          std::max(std::max(y1, y2), std::max(y3, y4)),
          metadata.width, metadata.height, metadata.colorspace, combined});
    }
    return true;
  }
  active->push_back(identity);
  const uint32_t kind = type == 2 ? 1u : type == 5 ? 2u : 3u;
  float left = 0, bottom = 0, right = 0, top = 0;
  const bool has_bounds = api.object_bounds(object, &left, &bottom, &right, &top) != 0;
  const bool usable_bounds = has_bounds && std::isfinite(left) && std::isfinite(bottom) &&
      std::isfinite(right) && std::isfinite(top) && right > left && top > bottom;
  const uint32_t output_kind = usable_bounds && (kind != 1 || has_matrix) &&
      (kind != 2 || has_matrix) ? kind : 3u;
  if (!usable_bounds) {
    left = 0; bottom = 0; right = 1; top = 1;
  }
  bool ok = writer->u32(output_kind) && Rect(writer, left, bottom, right, top) &&
      writer->u32(has_matrix ? 1u : 0u) && (!has_matrix || MatrixValue(writer, matrix)) &&
      writer->u32(usable_bounds ? 1u : 0u);
  if (!usable_bounds || !has_matrix) omissions->insert("object_geometry_incomplete");

  uint32_t commands = 0;
  size_t command_position = 0;
  if (ok) command_position = writer->reserve_u32();
  if (ok && output_kind == 1 && has_matrix) {
    int fill_mode = 0, stroke = 0;
    const bool has_paint = api.path_draw_mode(object, &fill_mode, &stroke) != 0;
    int32_t paint = -1;
    if (has_paint) {
      paint = fill_mode == 0 ? (stroke ? 1 : 0)
          : fill_mode == 1 ? (stroke ? 5 : 4)
          : (stroke ? 3 : 2);
    }
    ok = writer->i32(paint);
    if (!has_paint) omissions->insert("paint_operation_unavailable");
    const int count = api.path_segment_count(object);
    if (count < 0) omissions->insert("path_segments_unavailable");
    for (int segment_index = 0; ok && segment_index < count;) {
      Handle segment = api.path_segment(object, segment_index);
      if (!segment) { omissions->insert("path_segment_unavailable"); break; }
      const int segment_type = api.segment_type(segment);
      if (segment_type == 2 || segment_type == 0) {
        float x = 0, y = 0;
        if (!api.segment_point(segment, &x, &y)) { omissions->insert("path_point_unavailable"); break; }
        ok = writer->u32(segment_type == 2 ? 1u : 2u) && writer->f32(x) && writer->f32(y);
        ++commands;
        if (api.segment_close(segment)) { ok = ok && writer->u32(4u); ++commands; }
        ++segment_index;
      } else if (segment_type == 1 && segment_index + 2 < count) {
        float coordinates[6] = {};
        bool curve_ok = true;
        for (int point_index = 0; point_index < 3; ++point_index) {
          Handle point = api.path_segment(object, segment_index + point_index);
          if (!point || api.segment_type(point) != 1 ||
              !api.segment_point(point, &coordinates[point_index * 2], &coordinates[point_index * 2 + 1])) {
            curve_ok = false; break;
          }
        }
        if (!curve_ok) { omissions->insert("path_curve_incomplete"); ++segment_index; continue; }
        ok = writer->u32(3u);
        for (float coordinate : coordinates) ok = ok && writer->f32(coordinate);
        ++commands;
        Handle endpoint = api.path_segment(object, segment_index + 2);
        if (api.segment_close(endpoint)) { ok = ok && writer->u32(4u); ++commands; }
        segment_index += 3;
      } else {
        omissions->insert("unsupported_path_segment");
        ++segment_index;
      }
    }
  } else if (ok) {
    ok = writer->i32(-1);
    if (output_kind == 3) omissions->insert("unsupported_object");
  }
  if (ok) writer->patch_u32(command_position, commands);
  const size_t availability_position = ok ? writer->reserve_u32() : 0;
  const size_t children_position = ok ? writer->reserve_u32() : 0;
  uint32_t children = 0;
  bool children_available = output_kind != 2;
  if (ok && output_kind == 2) {
    const int count = api.form_object_count && api.form_object
        ? api.form_object_count(object)
        : -1;
    if (count < 0) omissions->insert("form_children_unavailable");
    else {
      uint32_t enumerated = 0;
      const Matrix combined = Compose(parent_transform, matrix);
      for (int index = 0; ok && index < count; ++index) {
        if (*visited >= max_objects || depth >= max_depth) {
          omissions->insert(*visited >= max_objects ? "object_limit" : "depth_limit");
          break;
        }
        Handle child = api.form_object ? api.form_object(object, static_cast<unsigned long>(index)) : nullptr;
        if (!child) { omissions->insert("form_children_unavailable"); break; }
        const size_t child_start = writer->data().size();
        ok = WriteObject(writer, api, page, child, combined, depth + 1,
                         max_depth, max_objects, visited, max_images, active, images,
                         omissions, path_count);
        if (ok) ++enumerated;
        if (ok && writer->data().size() > child_start) ++children;
      }
      children_available = enumerated == static_cast<uint32_t>(count);
      if (!children_available && omissions->count("form_children_unavailable") == 0) {
        omissions->insert("form_children_incomplete");
      }
    }
  }
  if (ok) writer->patch_u32(availability_position, children_available ? 1u : 0u);
  if (ok) writer->patch_u32(children_position, children);
  active->pop_back();
  if (ok && output_kind == 1) ++*path_count;
  return ok;
}

// Writes one extraction payload, enforcing native traversal and result ceilings.
inline bool Extract(const Api& api, Handle document, const protocol::RequestData& request,
                    Writer* writer, std::set<std::string>* omissions) {
  if (request.page_index >= static_cast<uint32_t>(api.page_count(document))) return false;
  Handle page = api.load_page(document, static_cast<int>(request.page_index));
  if (!page) return false;
  bool ok = true;
  float ml = 0, mb = 0, mr = 0, mt = 0;
  float cl = 0, cb = 0, cr = 0, ct = 0;
  const bool has_media = api.media_box && api.media_box(page, &ml, &mb, &mr, &mt) != 0 && mr > ml && mt > mb;
  const bool has_crop = api.crop_box && api.crop_box(page, &cl, &cb, &cr, &ct) != 0 && cr > cl && ct > cb;
  if (!has_crop && has_media) { cl = ml; cb = mb; cr = mr; ct = mt; }
  if (!has_crop && !has_media) { api.close_page(page); return false; }
  const uint32_t rotation = static_cast<uint32_t>(api.page_rotation(page) * 90);
  if (rotation > 270) { api.close_page(page); return false; }
  ok = writer->u32(request.page_index) && writer->u32(rotation) &&
      writer->u32(has_media ? 1u : 0u) && (!has_media || Rect(writer, ml, mb, mr, mt)) &&
      writer->u32(has_crop ? 1u : 0u) && (!has_crop || Rect(writer, cl, cb, cr, ct)) &&
      Rect(writer, cl, cb, cr, ct);

  Handle text_page = ok ? api.text_load(page) : nullptr;
  if (ok && text_page) {
    const int count = api.text_count(text_page);
    if (count < 0) omissions->insert("text_inventory_unavailable");
    const uint32_t character_limit = static_cast<uint32_t>(std::max<size_t>(
        1, request.evidence_limit / (sizeof(Character) + sizeof(Handle) + 4)));
    const uint32_t copied_count = count < 0 ? 0u : std::min<uint32_t>(static_cast<uint32_t>(count), character_limit);
    if (count >= 0 && static_cast<uint32_t>(count) > copied_count) omissions->insert("text_result_limit");
    std::vector<Character> characters(copied_count);
    std::vector<Handle> text_objects(copied_count);
    for (uint32_t index = 0; index < copied_count; ++index) {
      const uint32_t scalar = api.text_unicode(text_page, static_cast<int>(index));
      characters[index].has_text = ScalarUtf8(scalar, &characters[index].text);
      text_objects[index] = api.text_object ? api.text_object(text_page, static_cast<int>(index)) : nullptr;
      double left = 0, right = 0, bottom = 0, top = 0;
      if (api.text_char_box(text_page, static_cast<int>(index), &left, &right, &bottom, &top) &&
          std::isfinite(left) && std::isfinite(right) && std::isfinite(bottom) &&
          std::isfinite(top) && right > left && top > bottom) {
        characters[index].has_box = true;
        characters[index].left = static_cast<float>(left);
        characters[index].bottom = static_cast<float>(bottom);
        characters[index].right = static_cast<float>(right);
        characters[index].top = static_cast<float>(top);
      }
    }
    const size_t text_count_position = writer->reserve_u32();
    uint32_t text_count = 0;
    for (size_t first = 0; ok && first < characters.size();) {
      size_t last = first + 1;
      const Handle object = text_objects[first];
      if (object) while (last < characters.size() && text_objects[last] == object) ++last;
      const size_t old_size = writer->data().size();
      if (!WriteTextGroup(writer, api, characters, first, last, text_page, omissions)) ok = false;
      else if (writer->data().size() > old_size) ++text_count;
      first = last;
    }
    // The text writer emits one count per group and uses the group start as its font index.
    if (ok) writer->patch_u32(text_count_position, text_count);
  } else if (ok) omissions->insert("text_inventory_unavailable");
  if (text_page) api.text_close(text_page);

  const size_t vector_count_position = ok ? writer->reserve_u32() : 0;
  uint32_t visited = 0, path_count = 0;
  const int object_count = ok ? api.page_object_count(page) : 0;
  std::vector<uintptr_t> active;
  std::vector<ImageRecord> images;
  const size_t max_images = std::max<size_t>(1, request.evidence_limit / sizeof(ImageRecord));
  const Matrix identity{1, 0, 0, 1, 0, 0};
  uint32_t vector_count = 0;
  if (object_count < 0) omissions->insert("object_inventory_unavailable");
  else for (int index = 0; ok && index < object_count; ++index) {
    if (visited >= request.object_limit) { omissions->insert("object_limit"); break; }
    Handle object = api.page_object(page, index);
    if (!object) { omissions->insert("object_inventory_incomplete"); break; }
    const size_t object_start = writer->data().size();
    ok = WriteObject(writer, api, page, object, identity, 0, request.depth_limit,
                     request.object_limit, &visited, max_images, &active, &images, omissions,
                     &path_count);
    if (ok && writer->data().size() > object_start) ++vector_count;
  }
  if (ok) writer->patch_u32(vector_count_position, vector_count);

  const size_t image_count_position = ok ? writer->reserve_u32() : 0;
  uint32_t image_count = 0;
  for (const ImageRecord& image : images) {
    ok = ok && Rect(writer, image.left, image.bottom, image.right, image.top) &&
        writer->u32(image.width) && writer->u32(image.height) &&
        writer->i32(image.colorspace) && MatrixValue(writer, image.transform);
    if (ok) ++image_count;
  }
  if (ok) writer->patch_u32(image_count_position, image_count);
  api.close_page(page);
  if (!ok || omissions->size() > 128) return false;
  if (!writer->u32(static_cast<uint32_t>(omissions->size()))) return false;
  for (const std::string& omission : *omissions) if (!writer->string(omission)) return false;
  return true;
}

}  // namespace extraction
#endif
