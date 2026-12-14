"""Verify local PDF derivative checksums and observable transformations."""

from hashlib import sha256
from pathlib import Path
import json

from pypdf import PdfReader


def file_hash(path):
    """Return the SHA-256 of a fixture without exposing its contents."""
    return sha256(path.read_bytes()).hexdigest()


def main():
    """Check the manifest against the original and derived PDF files."""
    root = Path(__file__).resolve().parents[2] / "test/parser/fixtures/derived"
    manifest = json.loads((root / "manifest.json").read_text(encoding="utf-8"))
    for fixture in manifest["fixtures"]:
        source = root / fixture["source"]
        result = root / fixture["path"]
        if file_hash(source) != fixture["sourceSha256"] or file_hash(result) != fixture["sha256"]:
            raise ValueError(f"Checksum mismatch: {fixture['id']}")
        original = PdfReader(source, strict=True)
        if len(original.pages) != fixture["sourcePageCount"]:
            raise ValueError(f"Source page count mismatch: {fixture['id']}")
        if fixture["operation"] == "truncate":
            if result.read_bytes() != source.read_bytes()[:-1024]:
                raise ValueError("Truncated source does not match the planned mutation.")
            print(f"Verified {fixture['id']}")
            continue
        variant = PdfReader(result, strict=True)
        if fixture["operation"] == "encrypted":
            if not variant.is_encrypted or variant.decrypt("incorrect-password") or not variant.decrypt(fixture["testPassword"]):
                raise ValueError("Encrypted fixture did not require the test password.")
        elif variant.is_encrypted:
            raise ValueError(f"Unexpected encryption: {fixture['id']}")
        if len(variant.pages) != len(fixture["sourcePageIndexes"]):
            raise ValueError(f"Derived page count mismatch: {fixture['id']}")
        for output_index, source_index in enumerate(fixture["sourcePageIndexes"]):
            before = original.pages[source_index]
            after = variant.pages[output_index]
            # Compare page content bytes to ensure that reordered pages retain their source content.
            before_content, after_content = before.get_contents(), after.get_contents()
            if (before_content.get_data() if before_content else b"") != (after_content.get_data() if after_content else b""):
                raise ValueError(f"Page content mismatch: {fixture['id']} page {output_index}")
            expected_rotation = (before.rotation + (90 if fixture["operation"] == "rotate" and output_index == 1 else 0)) % 360
            if after.rotation % 360 != expected_rotation:
                raise ValueError(f"Rotation mismatch: {fixture['id']} page {output_index}")
        if fixture["operation"] == "crop":
            before, after = original.pages[0].cropbox, variant.pages[0].cropbox
            expected = [float(before.left) + float(before.width) * 0.05, float(before.bottom) + float(before.height) * 0.05, float(before.right) - float(before.width) * 0.05, float(before.top) - float(before.height) * 0.05]
            if any(abs(float(actual) - wanted) > 0.001 for actual, wanted in zip(after, expected)):
                raise ValueError("Cropped fixture bounds differ from the requested inset.")
        print(f"Verified {fixture['id']}")
    print(f"Verified {len(manifest['fixtures'])} local variants.")


if __name__ == "__main__":
    main()
