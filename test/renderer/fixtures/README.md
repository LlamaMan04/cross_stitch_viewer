# Local renderer fixtures

Place normalized `PatternDocumentJsonCodec` files ending in `.pattern.json` in
`test/renderer/fixtures/local/`. The local folder is ignored by Git because
fixtures may contain user-supplied pattern data. In Settings, use **Local
renderer patterns** to import the files into the library, then open a pattern
from the library to view it. The default folder is resolved from the app's
working directory; enter an absolute folder path if launching elsewhere.

The import skips existing document IDs and reports invalid files individually.
Only files directly inside the selected folder are imported.
