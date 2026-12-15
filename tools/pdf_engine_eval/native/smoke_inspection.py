"""Check the initial C ABI inspection operations against a known PDF."""

import ctypes
import os
from pathlib import Path
import sys


def main():
    """Load one library and verify success, failure, and cleanup."""
    library_path = Path(sys.argv[1]).resolve()
    fixture_path = Path(sys.argv[2]).resolve()
    # Additional directories contain dependent DLLs for non-static engines.
    directories = [os.add_dll_directory(str(Path(p).resolve())) for p in sys.argv[3:]]
    library = ctypes.CDLL(str(library_path))
    library.pdf_eval_abi_version.restype = ctypes.c_uint32
    library.pdf_eval_capabilities.restype = ctypes.c_uint32
    assert library.pdf_eval_abi_version() == 2
    assert library.pdf_eval_capabilities() & 3 == 3
    library.pdf_eval_initialize.restype = ctypes.c_int
    library.pdf_eval_open.argtypes = [ctypes.POINTER(ctypes.c_uint8), ctypes.c_size_t, ctypes.POINTER(ctypes.c_void_p)]
    library.pdf_eval_open.restype = ctypes.c_int
    library.pdf_eval_open_bounded.argtypes = [ctypes.POINTER(ctypes.c_uint8), ctypes.c_size_t, ctypes.c_size_t, ctypes.POINTER(ctypes.c_void_p)]
    library.pdf_eval_open_bounded.restype = ctypes.c_int
    library.pdf_eval_page_count.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_int)]
    library.pdf_eval_page_count.restype = ctypes.c_int
    library.pdf_eval_page_bounds.argtypes = [ctypes.c_void_p, ctypes.c_int] + [ctypes.POINTER(ctypes.c_double)] * 4
    library.pdf_eval_page_bounds.restype = ctypes.c_int
    library.pdf_eval_close.argtypes = [ctypes.c_void_p]
    library.pdf_eval_shutdown.argtypes = []
    assert library.pdf_eval_initialize() == 0
    try:
        data = fixture_path.read_bytes()
        source = (ctypes.c_uint8 * len(data)).from_buffer_copy(data)
        handle = ctypes.c_void_p()
        assert library.pdf_eval_open_bounded(source, len(data), len(data) - 1, ctypes.byref(handle)) == 4
        assert not handle.value
        assert library.pdf_eval_open_bounded(source, len(data), len(data), ctypes.byref(handle)) == 0
        try:
            pages = ctypes.c_int()
            assert library.pdf_eval_page_count(handle, ctypes.byref(pages)) == 0
            assert pages.value == 1
            bounds = [ctypes.c_double() for _ in range(4)]
            assert library.pdf_eval_page_bounds(handle, 0, *(ctypes.byref(v) for v in bounds)) == 0
            assert [v.value for v in bounds] == [0, 0, 100, 100]
            assert library.pdf_eval_page_bounds(handle, 1, *(ctypes.byref(v) for v in bounds)) == 1
        finally:
            library.pdf_eval_close(handle)
        invalid = (ctypes.c_uint8 * 4)(0, 1, 2, 3)
        handle = ctypes.c_void_p()
        assert library.pdf_eval_open(invalid, 4, ctypes.byref(handle)) == 1
        assert not handle.value
        # A failed open must not prevent a subsequent successful open.
        assert library.pdf_eval_open(source, len(data), ctypes.byref(handle)) == 0
        library.pdf_eval_close(handle)
    finally:
        library.pdf_eval_shutdown()
        for directory in directories:
            directory.close()
    print(f"Inspection smoke check passed: {library_path.name}")


if __name__ == "__main__":
    main()
