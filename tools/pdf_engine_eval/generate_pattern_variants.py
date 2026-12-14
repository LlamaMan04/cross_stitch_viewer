"""Create local-only PDF stress fixtures from the user's pattern corpus.

Requires pypdf 5.9.0. Outputs inherit the source PDFs' redistribution terms.
The script refuses to overwrite existing files or modify the input documents.
"""

from hashlib import sha256
from importlib.metadata import version
from pathlib import Path
import json

from pypdf import PdfReader, PdfWriter


def digest(data):
    """Return a stable checksum for provenance and reproducibility checks."""
    return sha256(data).hexdigest()


def render_variant(source, operation):
    """Apply a single controlled document transformation to a copied source."""
    reader = PdfReader(source, strict=True)
    if reader.is_encrypted:
        raise ValueError(f"Input must be unencrypted: {source.name}")
    writer = PdfWriter()
    page_count = len(reader.pages)
    # Preserve original page order unless a case explicitly changes it.
    indexes = list(range(page_count))
    if operation == "reverse":
        indexes.reverse()
    elif operation == "duplicate":
        indexes.insert(2, 1)
    elif operation == "missing":
        indexes.pop(page_count // 2)
    for index in indexes:
        writer.add_page(reader.pages[index])
    # Rotate or crop one page so the rest of the source remains comparable.
    if operation == "rotate":
        writer.pages[1].rotate(90)
    elif operation == "crop":
        page = writer.pages[0]
        box = page.cropbox
        width, height = float(box.width), float(box.height)
        box.lower_left = (float(box.left) + width * 0.05, float(box.bottom) + height * 0.05)
        box.upper_right = (float(box.right) - width * 0.05, float(box.top) - height * 0.05)
    elif operation == "encrypted":
        # This published test password is not a secret and protects no user data.
        writer.encrypt("fixture-password", algorithm="RC4-128")
    return writer, page_count, indexes


def main():
    """Write variants and a local provenance manifest without overwrites."""
    if version("pypdf") != "5.9.0":
        raise RuntimeError("Fixture generation requires pypdf 5.9.0.")
    root = Path(__file__).resolve().parents[2]
    patterns = root / "test/parser/fixtures/patterns"
    output = root / "test/parser/fixtures/derived"
    cases = [
        ("bojack-planetarium.pdf", "rotate", "Rotates source page 1 by 90 degrees."),
        ("cats-eye.pdf", "reverse", "Reverses the page order."),
        ("christmas-desserts.pdf", "crop", "Insets the first page crop box by five percent on each edge."),
        ("got-stark.pdf", "duplicate", "Repeats source page 1 at output page 2."),
        ("n-7-logo.pdf", "encrypted", "Adds a test password and RC4-128 encryption."),
        ("netcracker.pdf", "truncate", "Removes the final 1024 bytes, including the original trailer."),
        ("rainbow-dragon.pdf", "missing", "Removes the middle source page."),
    ]
    # Fail before writing if input or output state differs from expectations.
    destinations = [output / f"{Path(name).stem}-{kind}.pdf" for name, kind, _ in cases]
    destinations.append(output / "manifest.json")
    if any(path.exists() for path in destinations):
        raise FileExistsError("A derived output already exists; preserve or move it before regenerating.")
    for name, _, _ in cases:
        if not (patterns / name).is_file():
            raise FileNotFoundError(patterns / name)
    output.mkdir(parents=True, exist_ok=True)
    records = []
    for (name, operation, description), destination in zip(cases, destinations):
        source = patterns / name
        source_bytes = source.read_bytes()
        if operation == "truncate":
            if len(source_bytes) <= 1024:
                raise ValueError("Truncation source is too small.")
            original_count = len(PdfReader(source, strict=True).pages)
            with destination.open("xb") as output_file:
                output_file.write(source_bytes[:-1024])
            indexes = None
        else:
            writer, original_count, indexes = render_variant(source, operation)
            with destination.open("xb") as output_file:
                writer.write(output_file)
        # Keep only source facts, transformations and checksums in the manifest.
        record = {
            "id": destination.stem,
            "path": destination.name,
            "source": f"../patterns/{name}",
            "sourceSha256": digest(source_bytes),
            "sha256": digest(destination.read_bytes()),
            "license": "Local test derivative; inherits source terms. Redistribution not established.",
            "sourceModality": "unknown",
            "operation": operation,
            "description": description,
            "sourcePageCount": original_count,
            "sourcePageIndexes": indexes,
            "expectedProfileSupport": "rejected" if operation == "encrypted" else "undetermined",
            "expectedReason": "password required" if operation == "encrypted" else "possible malformed or recoverable truncation" if operation == "truncate" else "mutation outcome requires evaluation",
            "dimensions": None,
            "legendMappings": [],
            "joins": [],
            "selectedCells": [],
            "expectedDiagnostics": [],
        }
        if operation == "encrypted":
            record["testPassword"] = "fixture-password"
        records.append(record)
    # Record exactly which pypdf release created the derivatives.
    manifest = {"schemaVersion": 1, "generator": "pypdf 5.9.0", "fixtures": records}
    with (output / "manifest.json").open("x", encoding="utf-8", newline="\n") as manifest_file:
        json.dump(manifest, manifest_file, indent=2)
        manifest_file.write("\n")


if __name__ == "__main__":
    main()
