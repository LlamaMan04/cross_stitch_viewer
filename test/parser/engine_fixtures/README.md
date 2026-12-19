# Native engine evaluation fixtures

These original synthetic fixtures were created for this project and may be
redistributed and modified under CC0-1.0. They are not complete cross-stitch
patterns and should not be expected to produce a final `PatternDocument`.
Regenerate them with `python tools/pdf_engine_eval/generate_edge_fixtures.py`.
Coordinates below are raw PDF user space: origin at the lower left, in points.
Adapter tests must convert them to the contract's unrotated, top-down space.

| Fixture | Expected evidence | Purpose |
| --- | --- | --- |
| `rotated_crop.pdf` | One page, media box `[0, 0, 200, 120]`, crop box `[10, 20, 190, 110]`, clockwise rotation 90 degrees; a black 10-by-10 rectangle at `[10, 20, 20, 30]`. | Check page-box offsets, rotation, clipping, and preview transforms. |
| `vector_grid_text.pdf` | One unrotated 100-by-100 page, six stroked grid lines at x = 10, 40, 70 and y = 10, 30, 50; a Helvetica `A` placed at (20, 17). | Check native paths, text extraction, and rendered alignment. This has no legend. |
| `truncated_page_tree.pdf` | Incomplete page tree and no cross-reference table or trailer. | Check safe, typed failure or explicit repair behavior; it must never produce a complete pattern. |
| `encrypted_password.pdf`, `encrypted_empty_password.pdf` | Copies of the synthetic vector fixture encrypted with RC4-128 using pypdf 5.9.0. Their user passwords are `fixture-password` and empty, respectively; the owner password is `owner-password`. | Verify both protected forms are rejected. |

The malformed fixture is intentionally invalid. Engines may recover malformed
PDFs differently; record the actual outcome rather than assuming every engine
rejects the same malformed file.
