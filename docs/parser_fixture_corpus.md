# Local pattern-derived PDF fixtures

The Phase 4 real-pattern extraction corpus uses the seven original PDFs below.
They remain local and are not redistributed. `flutter test
test/parser/pdfium_real_pattern_corpus_test.dart` checks inspection and
repeated extraction of pages 0 and 1 on Windows and Linux. Missing local PDFs
are explicitly skipped; the test requires a built release worker. Set
`PDFIUM_PATTERN_FIXTURE_DIR` to use another local directory; an absent or empty
directory skips all seven cases without starting a worker. Page counts and
first-page media and crop boxes were independently read with pypdf 5.9.0.
The test compares extracted text, path commands, image metadata and omissions
across two runs; it does not establish full parsing accuracy or verify every
page. SHA-256 values identify the exact local source files used for this run:

| File | SHA-256 |
| --- | --- |
| bojack-planetarium.pdf | `d653da04fe7e43b60c36c4f01af624a2cd520e3034993d286c1a93a1645ce975` |
| cats-eye.pdf | `171ff7f90ecc9fbf61a64115e2f48764f85b8a28914a39f8390b4d0eac5e878d` |
| christmas-desserts.pdf | `1a5187b939861dc2893c9992717fce8e21baae5673ce081fef231c9e1622c49f` |
| got-stark.pdf | `74ca461c9646464e8e4a2e4a53d0004e75bb0bd43083f8a04228da701f904f64` |
| n-7-logo.pdf | `582d7a28c1f47e8a5d83be217eff331edee857f2fc2b267c52b853913c7deb51` |
| netcracker.pdf | `398e5a31817ae7be4af6cbcadf233dc4fd3ad2532edbf10f6ed0b8b294676253` |
| rainbow-dragon.pdf | `d4d3c23ebf71563a03413421a31c6c0d59db1934c03ad29bfef50e894599d5a9` |

These hashes identify the observed files; the test currently checks expected
page geometry rather than enforcing the hashes. Source rights are not a grant
to redistribute the PDFs, and a free download does not itself establish one.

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
