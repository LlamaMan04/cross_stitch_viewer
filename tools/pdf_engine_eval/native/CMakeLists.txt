cmake_minimum_required(VERSION 3.28)
project(pdf_engine_evaluation C CXX)

# The evaluation build consumes the locally pinned, prebuilt MuPDF libraries.
set(MUPDF_ROOT "" CACHE PATH "Path to the pinned MuPDF checkout")
if(NOT EXISTS "${MUPDF_ROOT}/include/mupdf/fitz.h")
  message(FATAL_ERROR "Set MUPDF_ROOT to the pinned MuPDF checkout")
endif()
set(MUPDF_LIB_DIR "${MUPDF_ROOT}/platform/win32/x64/Release")
add_library(mupdf_eval SHARED mupdf_eval.c mupdf_paths.c pdf_eval_common.c)
target_compile_definitions(mupdf_eval PRIVATE PDF_EVAL_MUPDF_TEXT=1)
target_include_directories(mupdf_eval PRIVATE "${MUPDF_ROOT}/include")
target_link_libraries(mupdf_eval PRIVATE
  "${MUPDF_LIB_DIR}/libmupdf.lib"
  "${MUPDF_LIB_DIR}/libthirdparty.lib"
  "${MUPDF_LIB_DIR}/libresources.lib"
  "${MUPDF_LIB_DIR}/libharfbuzz.lib"
  "${MUPDF_LIB_DIR}/libextract.lib"
  "${MUPDF_LIB_DIR}/libpkcs7.lib"
  "${MUPDF_LIB_DIR}/libtesseract.lib"
  "${MUPDF_LIB_DIR}/libleptonica.lib"
  "${MUPDF_LIB_DIR}/libmubarcode.lib"
  "${MUPDF_LIB_DIR}/libzxing.lib"
  ws2_32 bcrypt crypt32 user32 gdi32 ole32 shlwapi)

# The C++ frontend and generated export header come from a separate build.
set(POPPLER_ROOT "" CACHE PATH "Path to the pinned Poppler checkout")
set(POPPLER_BUILD "" CACHE PATH "Path to the Poppler CMake build")
if(POPPLER_ROOT AND POPPLER_BUILD)
  add_library(poppler_eval SHARED poppler_eval.cpp poppler_paths.cpp pdf_eval_common.c)
  target_compile_definitions(poppler_eval PRIVATE PDF_EVAL_POPPLER_TEXT=1)
  target_compile_features(poppler_eval PRIVATE cxx_std_23)
  target_include_directories(poppler_eval PRIVATE "${POPPLER_ROOT}/cpp" "${POPPLER_BUILD}/cpp" "${POPPLER_ROOT}/poppler" "${POPPLER_BUILD}/poppler" "${POPPLER_ROOT}" "${POPPLER_BUILD}")
  target_link_libraries(poppler_eval PRIVATE "${POPPLER_BUILD}/cpp/Release/poppler-cpp.lib" "${POPPLER_BUILD}/Release/poppler.lib")
endif()

# PDFium's import library must be supplied once its build is complete.
set(PDFIUM_ROOT "" CACHE PATH "Path to the pinned PDFium checkout")
set(PDFIUM_LIBRARY "" CACHE FILEPATH "Path to PDFium's import library")
if(PDFIUM_ROOT AND PDFIUM_LIBRARY)
  add_library(pdfium_eval SHARED pdfium_eval.c pdf_eval_common.c)
  target_compile_definitions(pdfium_eval PRIVATE PDF_EVAL_PDFIUM_TEXT=1)
  target_include_directories(pdfium_eval PRIVATE "${PDFIUM_ROOT}/public")
  target_link_libraries(pdfium_eval PRIVATE "${PDFIUM_LIBRARY}")
endif()
