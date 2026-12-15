#ifndef STITCH_MUPDF_PATHS_H
#define STITCH_MUPDF_PATHS_H

#include "pdf_eval.h"
#include "mupdf/fitz.h"

/* Append supported path evidence; exceptions are handled by the caller. */
void pdf_eval_mupdf_paths(fz_context *ctx, fz_page *page, fz_rect bounds,
                          size_t ceiling, size_t *used, pdf_eval_page *result);

#endif
