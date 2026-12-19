"""Generate original, deterministic PDFs for native engine evaluation."""

from pathlib import Path


def pdf_document(objects):
    """Write ASCII PDF objects and a byte-accurate cross-reference table."""
    data = bytearray(b"%PDF-1.4\n")
    offsets = [0]
    for index, contents in enumerate(objects, 1):
        offsets.append(len(data))
        data.extend(f"{index} 0 obj\n{contents}\nendobj\n".encode("ascii"))
    startxref = len(data)
    data.extend(f"xref\n0 {len(offsets)}\n0000000000 65535 f \n".encode("ascii"))
    for offset in offsets[1:]:
        data.extend(f"{offset:010d} 00000 n \n".encode("ascii"))
    data.extend(
        f"trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\n"
        f"startxref\n{startxref}\n%%EOF\n".encode("ascii")
    )
    return bytes(data)


def stream(contents):
    """Encode an uncompressed content stream with the exact byte length."""
    return f"<< /Length {len(contents.encode('ascii'))} >>\nstream\n{contents}endstream"


def main():
    """Write reproducible policy, text, vector, form, and image fixtures."""
    destination = Path(__file__).resolve().parents[2] / "test/parser/engine_fixtures"
    destination.mkdir(parents=True, exist_ok=True)
    catalog = "<< /Type /Catalog /Pages 2 0 R >>"
    pages = "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"
    rotated = pdf_document([
        catalog, pages,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 120] "
        "/CropBox [10 20 190 110] /Rotate 90 /Resources << >> /Contents 4 0 R >>",
        stream("0 0 0 rg 10 20 10 10 re f\n"),
    ])
    grid = "0 0 0 RG 1 w\n10 10 m 70 10 l S\n10 30 m 70 30 l S\n10 50 m 70 50 l S\n10 10 m 10 50 l S\n40 10 m 40 50 l S\n70 10 m 70 50 l S\nBT /F1 10 Tf 20 17 Td (A) Tj ET\n"
    vectors = pdf_document([
        catalog, pages,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] "
        "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
        stream(grid),
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ])
    cubic_path = pdf_document([
        catalog, pages,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] "
        "/Resources << >> /Contents 4 0 R >>",
        stream("10 20 m 20 30 40 50 60 70 c S\n"),
    ])
    nested_forms = pdf_document([
        catalog, pages,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] "
        "/Resources << /XObject << /Outer 5 0 R >> >> /Contents 4 0 R >>",
        stream("/Outer Do\n"),
        "<< /Type /XObject /Subtype /Form /BBox [0 0 40 40] "
        "/Matrix [1 0 0 1 10 5] /Resources << /XObject << /Inner 6 0 R >> >> "
        + stream("/Inner Do\n"),
        "<< /Type /XObject /Subtype /Form /BBox [0 0 20 20] "
        "/Matrix [0 1 -1 0 20 0] /Resources << >> "
        + stream("0 0 m 10 10 l S\n"),
    ])
    image_metadata = pdf_document([
        catalog, pages,
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] "
        "/Resources << /XObject << /Im0 5 0 R >> >> /Contents 4 0 R >>",
        stream("q 20 0 0 10 30 40 cm /Im0 Do Q\n"),
        "<< /Type /XObject /Subtype /Image /Width 2 /Height 1 "
        "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /ASCIIHexDecode "
        + stream("00ff0000ff00>"),
    ])
    # An incomplete page object and absent trailer leave no recoverable page tree.
    malformed = b"%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids ["
    for name, data in (
        ("rotated_crop.pdf", rotated),
        ("vector_grid_text.pdf", vectors),
        ("cubic_path.pdf", cubic_path),
        ("nested_forms.pdf", nested_forms),
        ("image_metadata.pdf", image_metadata),
        ("truncated_page_tree.pdf", malformed),
    ):
        (destination / name).write_bytes(data)


if __name__ == "__main__":
    main()
