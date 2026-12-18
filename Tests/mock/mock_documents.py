"""Mock of the PDF endpoints (pdf-api-contract.md v1.1), added on top of mock_podcasts.Handler.

POST /api/documents (raw PDF body), POST /api/documents/from-url, GET /api/links/{id}/document and the
PDF flavour of POST /api/links/{id}/analyze. Test switches, from the file name (or the URL):
- "encrypted" → 422 pdf_encrypted        - "huge"   → 413 pdf_too_large
- "scanned"   → text_layer none           - "mixed"  → text_layer partial
- "long"      → 240 pages: past the page-reading limit (scanned → analysis error, mixed → pages not covered)
- "big"       → the analysis input is shortened (analysis_input_truncated)
URL import: private hosts → 400 url_not_allowed, "404" → 502 download_failed, not ending in .pdf → 422 url_not_pdf.
A byte-identical upload (or the same URL) returns the existing item with 200.
Nothing is stored outside memory and no provider is ever called.
"""
import hashlib
import ipaddress
import time
from urllib.parse import parse_qs, urlparse

import mock_podcasts as podcasts_mock
import mock_server as projects_mock
from mock_server_v2 import LIBRARIES, analysis, ts

MESSAGES = {
    "length_required": ("The file size is missing.", "La taille du fichier est manquante."),
    "pdf_too_large": ("This PDF is larger than 20 MB.", "Ce PDF dépasse 20 Mo."),
    "not_pdf": ("This file isn't a PDF.", "Ce fichier n’est pas un PDF."),
    "pdf_encrypted": ("This PDF is password-protected, so it can't be read.",
                      "Ce PDF est protégé par un mot de passe : il ne peut pas être lu."),
    "url_not_pdf": ("This address doesn't point to a PDF.", "Cette adresse ne mène pas à un PDF."),
    "url_not_allowed": ("This address can't be used.", "Cette adresse ne peut pas être utilisée."),
    "download_failed": ("The PDF couldn't be downloaded from this address.",
                        "Le PDF n’a pas pu être téléchargé depuis cette adresse."),
    "not_found": ("Project not found", "Projet introuvable"),
}


def pdf_bytes(text):
    """A tiny valid one-page PDF showing `text`, so Quick Look can display it."""
    content = f"BT /F1 24 Tf 72 720 Td ({text}) Tj ET".encode()
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R "
        b"/Resources << /Font << /F1 5 0 R >> >> >>",
        b"<< /Length %d >>\nstream\n" % len(content) + content + b"\nendstream",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    out, offsets = bytearray(b"%PDF-1.4\n"), []
    for n, body in enumerate(objects, 1):
        offsets.append(len(out))
        out += b"%d 0 obj\n" % n + body + b"\nendobj\n"
    xref = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objects) + 1)
    out += b"".join(b"%010d 00000 n \n" % o for o in offsets)
    out += b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objects) + 1, xref)
    return bytes(out)


def document_for(name, size, source_url):
    lower = name.lower()
    pages = 240 if "long" in lower else 12
    layer = "none" if "scanned" in lower else "partial" if "mixed" in lower else "full"
    without_text = pages if layer == "none" else (pages // 3 if layer == "partial" else 0)
    return {"filename": name if name.lower().endswith(".pdf") else name + ".pdf", "source_url": source_url,
            "size_bytes": size, "page_count": pages, "pages_read": pages, "pages_without_text": without_text,
            "text_chars": 0 if layer == "none" else 1800 * (pages - without_text), "text_truncated": False,
            "analysis_input_truncated": False, "text_layer": layer, "analysis_mode": None,
            "analysis_pages_not_covered": 0}


def usable(link):
    return bool(link.get("analysis")) or (link.get("document") or {}).get("text_chars", 0) > 0


def source_type(link):
    return link.get("source_type") or ("youtube" if link.get("video_id") else "web")


# The podcast mock checks sources through these hooks.
podcasts_mock.usable = usable
podcasts_mock.source_kind = lambda l: {"youtube": "video", "pdf": "pdf"}.get(source_type(l), "web")


class Handler(podcasts_mock.Handler):
    def _error(self, status, code, fr):
        en_text, fr_text = MESSAGES[code]
        return self._send(status, {"detail": fr_text if fr else en_text, "code": code})

    def _send_pdf(self, data):
        self.send_response(200)
        self.send_header("Content-Type", "application/pdf")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "private, no-store")
        self.end_headers()
        self.wfile.write(data)

    def _route(self, method):
        parsed = urlparse(self.path)
        parts = parsed.path.strip("/").split("/")
        is_import = parts[:2] == ["api", "documents"] and method == "POST"
        is_link_pdf = parts[:2] == ["api", "links"] and len(parts) == 4 and parts[3] in ("document", "analyze")
        if not (is_import or is_link_pdf):
            return super()._route(method)
        user = self._user()
        if user is None:
            return self._send(401, {"detail": "Not authenticated"})
        fr = user["language"] == "fr"
        library = LIBRARIES[user["id"]]
        projects = projects_mock.PROJECTS[user["id"]]

        if is_link_pdf:
            link = next((l for l in library if str(l["id"]) == parts[2]), None)
            if parts[3] == "analyze" and (link is None or link.get("source_type") != "pdf"):
                return super()._route(method)
            if link is None or link.get("source_type") != "pdf":
                return self._send(404, {"detail": "Not found", "code": "not_found"})
            if parts[3] == "document" and method == "GET":
                return self._send_pdf(link["_bytes"])
            if parts[3] == "analyze" and method == "POST":
                return self._analyze(user, link)
            return self._send(405, {"detail": "Method not allowed"})

        # Imports
        query = parse_qs(parsed.query)
        if parts == ["api", "documents"]:
            raw_ids = query.get("project_ids", [])
            name = (query.get("filename") or ["document.pdf"])[0]
            title = (query.get("title") or [None])[0]
            if self.headers.get("Content-Length") is None:
                return self._error(411, "length_required", fr)
            data = self.rfile.read(int(self.headers["Content-Length"]))
            if self.headers.get("Content-Type") not in ("application/pdf", "application/octet-stream") \
                    or not data.startswith(b"%PDF-"):
                return self._error(415, "not_pdf", fr)
            source_url = None
            key = hashlib.sha256(data).hexdigest()
        elif parts == ["api", "documents", "from-url"]:
            body = self._body()
            address, title, raw_ids = body.get("url") or "", body.get("title"), body.get("project_ids") or []
            url = urlparse(address)
            if url.scheme not in ("http", "https") or not url.hostname:
                return self._error(400, "url_not_allowed", fr)
            try:
                private = not ipaddress.ip_address(url.hostname).is_global
            except ValueError:
                private = url.hostname == "localhost"
            if private:
                return self._error(400, "url_not_allowed", fr)
            time.sleep(1.5)
            if "404" in address:
                return self._error(502, "download_failed", fr)
            if not url.path.lower().endswith(".pdf"):
                return self._error(422, "url_not_pdf", fr)
            name = url.path.rsplit("/", 1)[-1]
            data, source_url, key = None, address, "url:" + address
        else:
            return self._send(404, {"detail": "Not found"})

        pids = projects_mock.ids(raw_ids)
        if pids is None or any(not any(p["id"] == pid for p in projects) for pid in pids):
            return self._error(404, "not_found", fr)
        lower = name.lower()
        if "encrypted" in lower:
            return self._error(422, "pdf_encrypted", fr)
        if "huge" in lower:
            return self._error(413, "pdf_too_large", fr)

        existing = next((l for l in library if l.get("_key") == key), None)
        if existing:
            existing["project_ids"] = sorted(set(existing["project_ids"]) | set(pids))
            return self._send(200, self._out(existing))
        time.sleep(1.0)
        stem = name.rsplit(".", 1)[0].replace("-", " ").replace("_", " ").strip()
        link = projects_mock.make_link(source_url or "", title or stem.capitalize(), user["language"], "none")
        if data is None:
            data = pdf_bytes(stem)
        link.update(url=source_url or f"/api/links/{link['id']}/document", video_id=None, source_type="pdf",
                    document=document_for(name, len(data), source_url), project_ids=sorted(pids),
                    _key=key, _bytes=data)
        library.insert(0, link)
        return self._send(201, self._out(link))

    def _analyze(self, user, link):
        time.sleep(3)
        doc, lower = link["document"], link["document"]["filename"].lower()
        too_long = doc["page_count"] > 100
        if doc["text_layer"] == "none" and too_long:
            link.update(analysis_status="error", updated_at=ts(), analysis_error=(
                "Ce PDF scanné est trop long pour être lu page par page (plus de 100 pages)."
                if user["language"] == "fr" else
                "This scanned PDF is too long to be read page by page (over 100 pages)."))
            return self._send(200, self._out(link))
        pages_mode = doc["text_layer"] != "full" and not too_long
        doc.update(analysis_mode="pages" if pages_mode else "text",
                   analysis_pages_not_covered=0 if pages_mode else doc["pages_without_text"],
                   analysis_input_truncated="big" in lower)
        link.update(analysis_status="done", analysis_error=None, analysis=analysis(user["language"]),
                    language=user["language"], updated_at=ts())
        return self._send(200, self._out(link))

    @staticmethod
    def _out(link):
        return {k: v for k, v in link.items() if not k.startswith("_")}


# Hide the private fields everywhere the library is listed.
_base_send = Handler._send


def _send(self, status, body=None, headers=None):
    def clean(value):
        if isinstance(value, list):
            return [clean(v) for v in value]
        if isinstance(value, dict):
            return {k: clean(v) for k, v in value.items() if not k.startswith("_")}
        return value
    return _base_send(self, status, clean(body), headers)


Handler._send = _send


if __name__ == "__main__":
    import sys
    from mock_server_v2 import ThreadingHTTPServer
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8766
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
