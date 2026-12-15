#include "pdf_eval.h"
#include "poppler-document.h"
#include "poppler-page.h"
#include "poppler_paths.h"
#include <climits>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>
#include <vector>

/* Retain bytes for the lifetime of Poppler's document. */
struct pdf_eval_document {
  std::vector<char> bytes;
  std::unique_ptr<poppler::document> document;
};

/* Discard native diagnostic text that may contain document data. */
static void discard_message(const std::string &, void *) { }

/* Configure the process-wide callback before opening documents. */
pdf_eval_status pdf_eval_initialize(void) {
  poppler::set_debug_error_function(discard_message, nullptr);
  return PDF_EVAL_OK;
}
/* Restore Poppler's default callback after closing every document. */
void pdf_eval_shutdown(void) { poppler::set_debug_error_function(nullptr, nullptr); }

/* Release a document and its backing source bytes. */
void pdf_eval_close(pdf_eval_document *document) { delete document; }

/* Open a PDF from copied bytes and return redacted status codes. */
pdf_eval_status pdf_eval_open(const uint8_t *bytes, size_t length, pdf_eval_document **out) {
  if (!out) return PDF_EVAL_INVALID;
  *out = nullptr;
  if (!bytes || length < 5 || length > INT_MAX || std::memcmp(bytes, "%PDF-", 5) != 0) return PDF_EVAL_INVALID;
  try {
    auto handle = std::make_unique<pdf_eval_document>();
    handle->bytes.assign(reinterpret_cast<const char *>(bytes), reinterpret_cast<const char *>(bytes) + length);
    handle->document.reset(poppler::document::load_from_raw_data(handle->bytes.data(), static_cast<int>(length)));
    if (!handle->document) return PDF_EVAL_INVALID;
    if (handle->document->is_locked() || handle->document->is_encrypted()) return PDF_EVAL_ENCRYPTED;
    *out = handle.release();
    return PDF_EVAL_OK;
  } catch (const std::bad_alloc &) { return PDF_EVAL_INTERNAL; }
    catch (...) { return PDF_EVAL_INVALID; }
}

/* Return the source page count without exposing C++ exceptions. */
pdf_eval_status pdf_eval_page_count(pdf_eval_document *document, int *out) {
  if (!document || !out) return PDF_EVAL_INVALID;
  try { *out = document->document->pages(); return PDF_EVAL_OK; }
  catch (...) { *out = 0; return PDF_EVAL_INVALID; }
}

/* Return Poppler's page rectangle and release the temporary page. */
pdf_eval_status pdf_eval_page_bounds(pdf_eval_document *document, int page_index, double *left, double *top, double *right, double *bottom) {
  if (!document || page_index < 0 || !left || !top || !right || !bottom) return PDF_EVAL_INVALID;
  try {
    std::unique_ptr<poppler::page> page(document->document->create_page(page_index));
    if (!page) return PDF_EVAL_INVALID;
    const auto bounds = page->page_rect();
    *left = bounds.left(); *top = bounds.top(); *right = bounds.right(); *bottom = bounds.bottom();
    return PDF_EVAL_OK;
  } catch (...) { return PDF_EVAL_INVALID; }
}

/* Extract Poppler word boxes on unrotated pages whose crop starts at the origin. */
extern "C" pdf_eval_status pdf_eval_poppler_extract(pdf_eval_document *document, int32_t page_index, size_t max_result_bytes, pdf_eval_page **out) {
  if (!document || !out || page_index < 0) return PDF_EVAL_INVALID;
  *out = nullptr;
  if (max_result_bytes < sizeof(pdf_eval_page)) return PDF_EVAL_LIMIT;
  try {
    std::unique_ptr<poppler::page> page(document->document->create_page(page_index));
    if (!page) return PDF_EVAL_INVALID;
    const auto box = page->page_rect();
    if (page->orientation() != poppler::page::portrait || box.left() != 0 || box.top() != 0) return PDF_EVAL_UNSUPPORTED;
    if (!std::isfinite(box.right()) || !std::isfinite(box.bottom()) || box.right() <= 0 || box.bottom() <= 0) return PDF_EVAL_INVALID;
    auto words = page->text_list();
    size_t used = sizeof(pdf_eval_page);
    if (words.size() > (max_result_bytes - used) / sizeof(pdf_eval_text_span)) return PDF_EVAL_LIMIT;
    used += words.size() * sizeof(pdf_eval_text_span);
    std::unique_ptr<pdf_eval_page, decltype(&pdf_eval_page_free)> result(static_cast<pdf_eval_page *>(std::calloc(1, sizeof(pdf_eval_page))), pdf_eval_page_free);
    if (!result) return PDF_EVAL_INTERNAL;
    result->page_index = page_index;
    result->bounds.right = box.right();
    result->bounds.bottom = box.bottom();
    if (!words.empty()) {
      result->text_spans = static_cast<pdf_eval_text_span *>(std::calloc(words.size(), sizeof(pdf_eval_text_span)));
      if (!result->text_spans) return PDF_EVAL_INTERNAL;
    }
    for (const auto &word : words) {
      const auto bounds = word.bbox();
      const auto text = word.text().to_utf8();
      if (text.empty() || !std::isfinite(bounds.left()) || !std::isfinite(bounds.right()) || !std::isfinite(bounds.top()) || !std::isfinite(bounds.bottom()) || bounds.right() <= bounds.left() || bounds.bottom() <= bounds.top()) return PDF_EVAL_UNSUPPORTED;
      /* A replacement character does not establish the source symbol. */
      for (size_t i = 0; i + 2 < text.size(); ++i) {
        if (static_cast<unsigned char>(text[i]) == 0xef && static_cast<unsigned char>(text[i + 1]) == 0xbf && static_cast<unsigned char>(text[i + 2]) == 0xbd) return PDF_EVAL_UNSUPPORTED;
      }
      if (text.size() > max_result_bytes - used) return PDF_EVAL_LIMIT;
      auto &span = result->text_spans[result->text_count];
      span.utf8 = static_cast<uint8_t *>(std::malloc(text.size()));
      if (!span.utf8) return PDF_EVAL_INTERNAL;
      std::memcpy(span.utf8, text.data(), text.size());
      span.utf8_length = text.size();
      span.bounds.left = bounds.left(); span.bounds.top = bounds.top();
      span.bounds.right = bounds.right(); span.bounds.bottom = bounds.bottom();
      result->text_count++;
      used += text.size();
    }
    const auto pathStatus = pdf_eval_poppler_paths(document->bytes.data(), document->bytes.size(), page_index, max_result_bytes, &used, result.get());
    if (pathStatus != PDF_EVAL_OK) return pathStatus;
    *out = result.release();
    return PDF_EVAL_OK;
  } catch (const std::bad_alloc &) { return PDF_EVAL_INTERNAL; }
    catch (...) { return PDF_EVAL_INVALID; }
}
