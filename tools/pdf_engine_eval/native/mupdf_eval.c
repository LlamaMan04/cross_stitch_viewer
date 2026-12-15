#include "pdf_eval.h"
#include "mupdf/fitz.h"
#include "mupdf/pdf.h"
#include "mupdf_paths.h"
#include <stdlib.h>
#include <string.h>
#include <math.h>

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

/* Extract native Unicode characters on unrotated pages with bounded output. */
pdf_eval_status pdf_eval_mupdf_extract(pdf_eval_document *document, int32_t page_index, size_t max_result_bytes, pdf_eval_page **out) {
  fz_context *ctx;
  fz_page *page = NULL;
  fz_stext_page *text = NULL;
  pdf_eval_page *result = NULL;
  pdf_eval_status status = PDF_EVAL_INVALID;
  fz_stext_block *block;
  fz_stext_line *line;
  fz_stext_char *character;
  fz_rect bounds;
  size_t count = 0, used = sizeof(pdf_eval_page);
  if (!document || !out || page_index < 0) return PDF_EVAL_INVALID;
  *out = NULL;
  if (max_result_bytes < sizeof(pdf_eval_page)) return PDF_EVAL_LIMIT;
  ctx = document->context;
  fz_var(page); fz_var(text); fz_var(result); fz_var(status); fz_var(count); fz_var(used);
  fz_try(ctx) {
    pdf_document *pdf = pdf_specifics(ctx, document->document);
    pdf_obj *page_object = pdf_lookup_page_obj(ctx, pdf, page_index);
    int rotation = pdf_dict_get_inheritable_int(ctx, page_object, PDF_NAME(Rotate));
    if (rotation % 360 != 0) {
      status = PDF_EVAL_UNSUPPORTED;
    } else {
      page = fz_load_page(ctx, document->document, page_index);
      bounds = fz_bound_page(ctx, page);
      if (!isfinite(bounds.x0) || !isfinite(bounds.y0) || !isfinite(bounds.x1) || !isfinite(bounds.y1) || bounds.x1 <= bounds.x0 || bounds.y1 <= bounds.y0) {
        status = PDF_EVAL_INVALID;
      } else {
        fz_stext_options options;
        fz_init_stext_options(ctx, &options);
        options.flags |= FZ_STEXT_INHIBIT_SPACES | FZ_STEXT_IGNORE_ACTUALTEXT;
        text = fz_new_stext_page_from_page(ctx, page, &options);
        for (block = text->first_block; block; block = block->next) {
          if (block->type != FZ_STEXT_BLOCK_TEXT) continue;
          for (line = block->u.t.first_line; line; line = line->next)
            for (character = line->first_char; character; character = character->next) ++count;
        }
        if (count > (max_result_bytes - used) / sizeof(pdf_eval_text_span)) {
          status = PDF_EVAL_LIMIT;
        } else {
          used += count * sizeof(pdf_eval_text_span);
          result = (pdf_eval_page *)calloc(1, sizeof(*result));
          if (!result) fz_throw(ctx, FZ_ERROR_SYSTEM, "allocation failed");
          result->page_index = page_index;
          result->bounds.right = bounds.x1 - bounds.x0;
          result->bounds.bottom = bounds.y1 - bounds.y0;
          if (count) {
            result->text_spans = (pdf_eval_text_span *)calloc(count, sizeof(pdf_eval_text_span));
            if (!result->text_spans) fz_throw(ctx, FZ_ERROR_SYSTEM, "allocation failed");
          }
          status = PDF_EVAL_OK;
          for (block = text->first_block; block && status == PDF_EVAL_OK; block = block->next) {
            if (block->type != FZ_STEXT_BLOCK_TEXT) continue;
            for (line = block->u.t.first_line; line && status == PDF_EVAL_OK; line = line->next) {
              for (character = line->first_char; character && status == PDF_EVAL_OK; character = character->next) {
                fz_rect box = fz_rect_from_quad(character->quad);
                char encoded[8];
                int length;
                pdf_eval_text_span *span;
                if ((character->flags & FZ_STEXT_SYNTHETIC) || character->c <= 0 || character->c == 0xfffd || character->c > 0x10ffff || (character->c >= 0xd800 && character->c <= 0xdfff) || !isfinite(box.x0) || !isfinite(box.y0) || !isfinite(box.x1) || !isfinite(box.y1) || box.x1 <= box.x0 || box.y1 <= box.y0) { status = PDF_EVAL_UNSUPPORTED; break; }
                length = fz_runetochar(encoded, character->c);
                if (length <= 0 || (size_t)length > max_result_bytes - used) { status = PDF_EVAL_LIMIT; break; }
                span = &result->text_spans[result->text_count];
                span->utf8 = (uint8_t *)malloc((size_t)length);
                if (!span->utf8) fz_throw(ctx, FZ_ERROR_SYSTEM, "allocation failed");
                memcpy(span->utf8, encoded, (size_t)length);
                span->utf8_length = (size_t)length;
                span->bounds.left = box.x0 - bounds.x0;
                span->bounds.top = box.y0 - bounds.y0;
                span->bounds.right = box.x1 - bounds.x0;
                span->bounds.bottom = box.y1 - bounds.y0;
                result->text_count++;
                used += (size_t)length;
              }
            }
          }
          if (status == PDF_EVAL_OK) pdf_eval_mupdf_paths(ctx, page, bounds, max_result_bytes, &used, result);
        }
      }
    }
  }
  fz_always(ctx) { fz_drop_stext_page(ctx, text); fz_drop_page(ctx, page); }
  fz_catch(ctx) {
    int error = fz_caught(ctx);
    status = error == FZ_ERROR_SYSTEM ? PDF_EVAL_INTERNAL : error == FZ_ERROR_LIMIT ? PDF_EVAL_LIMIT : error == FZ_ERROR_UNSUPPORTED ? PDF_EVAL_UNSUPPORTED : PDF_EVAL_INVALID;
  }
  if (status == PDF_EVAL_OK) { *out = result; result = NULL; }
  pdf_eval_page_free(result);
  return status;
}
