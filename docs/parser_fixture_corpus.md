# Local pattern-derived PDF fixtures

`test/parser/fixtures/patterns/` contains user-supplied pattern PDFs. Their
redistribution rights vary or have not been established. The generated files
in `test/parser/fixtures/derived/` inherit their source terms, stay local and
are ignored by Git. The generator never modifies an original or overwrites an
existing derived file. The existing fixture manifest is left intact; the
derived directory has its own manifest with source and output SHA-256 values,
page mappings, expected handling and provenance.

| Source | Derived case | Expected use |
| --- | --- | --- |
| bojack-planetarium | Rotate page 1 by 90 degrees | Exercise per-page rotation and coordinate handling. |
| cats-eye | Reverse page order | Evaluate joins without assuming source page order. |
| christmas-desserts | Inset page 0 crop box by 5% | Exercise crop-box offsets and clipped content. |
| got-stark | Duplicate source page 1 | Exercise repeated panels and overlap ambiguity. |
| n-7-logo | Encrypt with RC4-128 | Expect an encrypted-source rejection; test password is `fixture-password`. |
| netcracker | Remove the final 1024 bytes | Observe safe rejection or recovery from a damaged trailer. |
| rainbow-dragon | Remove the middle page | Evaluate missing-panel evidence and incomplete layout handling. |

Page indexes are zero-based. Except for encryption, the final parser result is
not predetermined: a pattern's layout and content must be evaluated before
deciding whether a mutation is detectable or review is required. The PDF
writer rewrites the document structure, so the variants also differ in object
and cross-reference layout. Content-stream equality, page mapping, page
rotation and crop checks do not prove equivalent rendering.

The generator and verifier use `pypdf==5.9.0`. Install it locally under
`third_party/pdf_engines/fixture_tools`, set `PYTHONPATH` to that directory,
then run `python tools/pdf_engine_eval/generate_pattern_variants.py` and
`python tools/pdf_engine_eval/verify_pattern_variants.py`. The generator
refuses to overwrite any planned output. Encryption uses random values, so
regeneration need not produce identical bytes; the local manifest records the
actual output hashes.

To include these cases in native inspection tests, set
`PDF_EVAL_PATTERN_MANIFEST` to the derived `manifest.json`, along with the
engine DLL and dependency directory variables documented in
`tools/pdf_engine_eval/native/README.md`. These checks verify inspection and
page counts; they do not yet evaluate legends, grid cells, joins or rendering.
In the initial Windows inspection run, all three pinned engines rejected the
encrypted case and recovered four pages from the truncated case. Recovery does
not establish that the content is complete or suitable for import.
