"""Read the text of an untrusted PDF safely.

The PDF is parsed by pypdf in a separate, short-lived Python process (this same file run as a script):
- a broken or hostile PDF can't crash or freeze the web server: the process gets a time limit and, on Linux,
  memory and CPU limits;
- pypdf never runs code from a PDF, and the only external program it could call (jbig2dec, for some
  scanned images) is turned off;
- the PDF comes in on stdin and the result goes out as JSON on stdout: no temporary files.

No OCR is done here: pages that are only images (scans) give no text. They are counted, and the analysis
reads them with Gemini instead (see documents.py).
"""
import json
import os
import re
import subprocess
import sys
from dataclasses import dataclass, field
from typing import List, Optional

MAX_TEXT_CHARS = 1_000_000  # text kept for one document
MAX_PAGE_CHARS = 50_000  # text kept for one page
MIN_PAGE_CHARS = 10  # fewer visible characters than this: the page counts as "without text" (image, scan…)
TIMEOUT_SECONDS = 60
MEMORY_LIMIT_BYTES = 400 * 1024 * 1024  # the server has little memory (512 MB on Render's free plan)

CONTROL_CHARS = re.compile(r"[\x00-\x08\x0b-\x1f\x7f\ufffe\uffff]")
SPACES = re.compile(r"[ \t\u00a0]+")
BLANK_LINES = re.compile(r"\n{3,}")


class PdfError(Exception):
    """The PDF can't be imported. `code`: pdf_encrypted, pdf_malformed, pdf_empty or pdf_too_complex."""

    def __init__(self, code: str):
        super().__init__(code)
        self.code = code


@dataclass
class Extraction:
    page_count: int
    pages: List[str] = field(default_factory=list)  # text of each page read ("" for an image page)
    title: Optional[str] = None  # from the PDF's own metadata
    text_truncated: bool = False
    has_images: bool = False

    @property
    def pages_read(self) -> int:
        return len(self.pages)

    @property
    def pages_without_text(self) -> int:
        return sum(1 for page in self.pages if len(re.sub(r"\s", "", page)) < MIN_PAGE_CHARS)

    @property
    def text(self) -> str:
        return "\f".join(self.pages)  # \f separates the pages

    @property
    def markdown(self) -> str:
        """Simple structured Markdown built from extracted page text (free fallback for text-only PDFs)."""
        blocks: List[str] = []
        multi = len(self.pages) > 1
        for i, page in enumerate(self.pages, start=1):
            cleaned = (page or "").strip()
            if not cleaned:
                continue
            if multi:
                blocks.append(f"## Page {i}\n\n{cleaned}")
            else:
                blocks.append(cleaned)
        return "\n\n---\n\n".join(blocks).strip()


def pages_to_markdown(pages: List[str]) -> str:
    """Convert `\f`-separated extracted PDF page strings into clean Markdown."""
    blocks: List[str] = []
    multi = len(pages) > 1
    for i, page in enumerate(pages, start=1):
        cleaned = (page or "").strip()
        if not cleaned:
            continue
        blocks.append(f"## Page {i}\n\n{cleaned}" if multi else cleaned)
    return "\n\n---\n\n".join(blocks).strip()


def clean_text(value: str) -> str:
    """Text safe to store (Postgres refuses \\x00) and compact."""
    value = CONTROL_CHARS.sub(" ", value.replace("\r\n", "\n").replace("\r", "\n"))
    value = SPACES.sub(" ", value)
    value = "\n".join(line.strip() for line in value.split("\n"))
    return BLANK_LINES.sub("\n\n", value).strip()


def extract(data: bytes, max_pages: int, timeout: int = TIMEOUT_SECONDS) -> Extraction:
    """Text of the first `max_pages` pages. Raises PdfError when the PDF can't be read."""
    try:
        result = subprocess.run(
            [sys.executable, "-I", os.path.abspath(__file__), str(max_pages), str(MEMORY_LIMIT_BYTES), str(timeout)],
            input=data, capture_output=True, timeout=timeout + 5,
            env={"PATH": "/usr/bin:/bin", "LANG": "C.UTF-8", "PYTHONIOENCODING": "utf-8"},
        )
    except subprocess.TimeoutExpired:
        raise PdfError("pdf_too_complex") from None
    try:
        out = json.loads(result.stdout or b"{}")
    except ValueError:
        out = {}
    if result.returncode != 0 or not out.get("ok"):
        # A process killed by its limits (memory, CPU) returns no JSON.
        raise PdfError(out.get("error") or "pdf_too_complex")
    return Extraction(page_count=out["page_count"], pages=out["pages"], title=out.get("title"),
                      text_truncated=out["text_truncated"], has_images=bool(out.get("has_images")))


# ---------- Run as a separate process ----------


def _limit_resources(memory_bytes: int, cpu_seconds: int) -> None:
    try:
        import resource

        resource.setrlimit(resource.RLIMIT_AS, (memory_bytes, memory_bytes))
        resource.setrlimit(resource.RLIMIT_CPU, (cpu_seconds, cpu_seconds + 1))
    except (ImportError, ValueError, OSError):
        pass  # not available (e.g. macOS for RLIMIT_AS): the time limit of the parent still applies


def _read(data: bytes, max_pages: int) -> dict:
    import io

    from pypdf import PasswordType, PdfReader
    from pypdf import _configuration
    from pypdf import filters
    from pypdf.errors import DependencyError, FileNotDecryptedError, PdfReadError

    # Never call an external program from a PDF.
    _configuration.overwrite_configuration(jbig2dec_binary=None)
    filters.JBIG2DEC_BINARY = None

    try:
        reader = PdfReader(io.BytesIO(data), strict=False)
        if reader.is_encrypted:
            try:
                # Many PDFs are "encrypted" with an empty password (copy/print restrictions only).
                if reader.decrypt("") == PasswordType.NOT_DECRYPTED:
                    return {"ok": False, "error": "pdf_encrypted"}
            except (DependencyError, NotImplementedError, FileNotDecryptedError):
                return {"ok": False, "error": "pdf_encrypted"}
        page_count = len(reader.pages)
    except FileNotDecryptedError:
        return {"ok": False, "error": "pdf_encrypted"}
    except (PdfReadError, ValueError, KeyError, TypeError, AttributeError, IndexError, AssertionError,
            RecursionError, OSError, UnicodeError):
        return {"ok": False, "error": "pdf_malformed"}
    if page_count == 0:
        return {"ok": False, "error": "pdf_empty"}

    title = None
    try:
        raw_title = reader.metadata.title if reader.metadata else None
        if isinstance(raw_title, str):
            title = clean_text(raw_title)[:300] or None
    except Exception:  # noqa: BLE001 - a broken metadata block only loses the title
        title = None

    pages: List[str] = []
    total = 0
    has_images = False
    truncated = page_count > max_pages
    for index in range(min(page_count, max_pages)):
        page = reader.pages[index]
        if not has_images:
            try:
                if getattr(page, "images", None) and len(page.images) > 0:
                    has_images = True
            except Exception:  # noqa: BLE001 - image inspection is best-effort only
                pass
        try:
            text = clean_text(page.extract_text() or "")
        except MemoryError:
            raise
        except Exception:  # noqa: BLE001 - one unreadable page counts as a page without text
            text = ""
        text = text[:MAX_PAGE_CHARS]
        if total + len(text) > MAX_TEXT_CHARS:
            pages.append(text[: max(0, MAX_TEXT_CHARS - total)])
            truncated = True
            break
        pages.append(text)
        total += len(text)
    return {"ok": True, "page_count": page_count, "pages": pages, "title": title, "text_truncated": truncated,
            "has_images": has_images}


def _main() -> None:
    max_pages, memory_bytes, cpu_seconds = (int(arg) for arg in sys.argv[1:4])
    _limit_resources(memory_bytes, cpu_seconds)
    data = sys.stdin.buffer.read()
    try:
        out = _read(data, max_pages)
    except MemoryError:
        out = {"ok": False, "error": "pdf_too_complex"}
    except RecursionError:
        out = {"ok": False, "error": "pdf_malformed"}
    sys.stdout.write(json.dumps(out, ensure_ascii=True))


if __name__ == "__main__":
    _main()
