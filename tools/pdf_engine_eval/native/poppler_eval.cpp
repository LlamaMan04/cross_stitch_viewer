#include "pdf_eval.h"
#include "poppler-document.h"
#include "poppler-page.h"
#include <climits>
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
