#include "pdf_eval.h"
#include "mupdf/fitz.h"
#include "mupdf/pdf.h"
#include <stdlib.h>
#include <string.h>

/* Retain source bytes while MuPDF's memory stream uses them. */
struct pdf_eval_document {
  fz_context *context;
  fz_stream *stream;
  fz_document *document;
  uint8_t *bytes;
};

/* MuPDF state is scoped to each opened document. */
pdf_eval_status pdf_eval_initialize(void) { return PDF_EVAL_OK; }
/* No process-wide MuPDF state is owned by this boundary. */
void pdf_eval_shutdown(void) { }

/* Suppress native messages that can contain document text or paths. */
static void discard_message(void *user, const char *message) {
  (void)user;
  (void)message;
}

/* Release all partially initialized native resources in reverse order. */
void pdf_eval_close(pdf_eval_document *document) {
  if (!document) return;
  if (document->context) {
    fz_drop_document(document->context, document->document);
    fz_drop_stream(document->context, document->stream);
    fz_drop_context(document->context);
  }
  free(document->bytes);
  free(document);
}

/* Open a PDF without enabling scripting and return redacted errors. */
pdf_eval_status pdf_eval_open(const uint8_t *bytes, size_t length, pdf_eval_document **out) {
  pdf_eval_document *handle;
  pdf_eval_status status = PDF_EVAL_OK;
  if (!out) return PDF_EVAL_INVALID;
  *out = NULL;
  if (!bytes || length < 5 || memcmp(bytes, "%PDF-", 5) != 0) return PDF_EVAL_INVALID;
  handle = (pdf_eval_document *)calloc(1, sizeof(*handle));
  if (!handle) return PDF_EVAL_INTERNAL;
  handle->bytes = (uint8_t *)malloc(length);
  if (!handle->bytes) { pdf_eval_close(handle); return PDF_EVAL_INTERNAL; }
  memcpy(handle->bytes, bytes, length);
  handle->context = fz_new_context(NULL, NULL, FZ_STORE_DEFAULT);
  if (!handle->context) { pdf_eval_close(handle); return PDF_EVAL_INTERNAL; }
  fz_set_error_callback(handle->context, discard_message, NULL);
  fz_set_warning_callback(handle->context, discard_message, NULL);
  fz_var(status);
  fz_try(handle->context) {
    fz_register_document_handlers(handle->context);
    handle->stream = fz_open_memory(handle->context, handle->bytes, length);
    handle->document = fz_open_document_with_stream(handle->context, "application/pdf", handle->stream);
    pdf_disable_js(handle->context, pdf_specifics(handle->context, handle->document));
    if (fz_needs_password(handle->context, handle->document)) status = PDF_EVAL_ENCRYPTED;
  }
  fz_catch(handle->context) { status = PDF_EVAL_INVALID; }
  if (status != PDF_EVAL_OK) { pdf_eval_close(handle); return status; }
  *out = handle;
  return PDF_EVAL_OK;
}

/* Return the number of pages while containing MuPDF exceptions. */
pdf_eval_status pdf_eval_page_count(pdf_eval_document *document, int *out) {
  pdf_eval_status status = PDF_EVAL_OK;
  if (!document || !out) return PDF_EVAL_INVALID;
  *out = 0;
  fz_var(status);
  fz_try(document->context) { *out = fz_count_pages(document->context, document->document); }
  fz_catch(document->context) { status = PDF_EVAL_INVALID; }
  return status;
}

/* Return the bounds MuPDF reports for a page and release the page handle. */
pdf_eval_status pdf_eval_page_bounds(pdf_eval_document *document, int page_index, double *left, double *top, double *right, double *bottom) {
  fz_page *page = NULL;
  pdf_eval_status status = PDF_EVAL_OK;
  if (!document || page_index < 0 || !left || !top || !right || !bottom) return PDF_EVAL_INVALID;
  fz_var(page);
  fz_var(status);
  fz_try(document->context) {
    fz_rect bounds;
    page = fz_load_page(document->context, document->document, page_index);
    bounds = fz_bound_page(document->context, page);
    *left = bounds.x0; *top = bounds.y0; *right = bounds.x1; *bottom = bounds.y1;
  }
  fz_always(document->context) { fz_drop_page(document->context, page); }
  fz_catch(document->context) { status = PDF_EVAL_INVALID; }
  return status;
}
