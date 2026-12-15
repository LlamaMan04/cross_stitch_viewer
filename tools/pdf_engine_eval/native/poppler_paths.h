#ifndef STITCH_POPPLER_PATHS_H
#define STITCH_POPPLER_PATHS_H

#include "pdf_eval.h"

/* Append path evidence using the pinned Poppler internal drawing API. */
pdf_eval_status pdf_eval_poppler_paths(const char *bytes, size_t length,
                                      int32_t page_index, size_t ceiling,
                                      size_t *used, pdf_eval_page *result);

#endif
