"""Safe HTML article/blog fetcher and text extractor (no extra dependencies).

Reuses safe_fetch's SSRF guards (public IP check, pinned IP connection, redirect limit, timeout).
"""
import hashlib
import re
import time
from dataclasses import dataclass
from html.parser import HTMLParser
from typing import List, Optional

import httpx

from .errors import AnalysisError
from .safe_fetch import (
    MAX_REDIRECTS,
    REDIRECT_CODES,
    FetchError,
    Resolver,
    _check_url,
    _pick_ip,
    default_resolver,
)

MAX_HTML_BYTES = 2 * 1024 * 1024
MAX_TEXT_CHARS = 120_000
SKIP_TAGS = {
    "script", "style", "noscript", "svg", "nav", "header", "footer", "aside",
    "form", "iframe", "button", "select", "textarea", "canvas", "menu", "dialog",
}
SKIP_ROLES = {"navigation", "banner", "complementary", "contentinfo", "dialog", "search"}
BLOCK_TAGS = {"p", "div", "article", "section", "h1", "h2", "h3", "h4", "h5", "h6", "li", "br", "blockquote", "pre", "tr"}
ARTICLE_USER_AGENT = "Brief4you/1.0 (Article reader)"


def count_words(text: str) -> int:
    return len(text.split()) if text else 0


@dataclass
class ExtractedArticle:
    title: Optional[str]
    text: str
    word_count: int = 0


def url_hash(url: str) -> str:
    return hashlib.sha256(url.strip().encode("utf-8")).hexdigest()


class _ArticleParser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.skip_stack: List[str] = []
        self.in_title = False
        self.title_parts: List[str] = []
        self.og_title: Optional[str] = None
        self.chunks: List[str] = []

    def handle_starttag(self, tag: str, attrs):
        tag = tag.lower()
        attr_map = {k.lower(): (v or "") for k, v in attrs}
        if tag == "meta":
            prop = attr_map.get("property", "").lower() or attr_map.get("name", "").lower()
            if prop in ("og:title", "twitter:title") and attr_map.get("content") and not self.og_title:
                self.og_title = attr_map["content"].strip()
        if self.skip_stack:
            if tag not in ("br", "hr", "img", "input", "meta", "link"):
                self.skip_stack.append(tag)
            return
        role = attr_map.get("role", "").lower().strip()
        aria_hidden = attr_map.get("aria-hidden", "").lower().strip()
        if tag in SKIP_TAGS or role in SKIP_ROLES or aria_hidden == "true":
            self.skip_stack.append(tag)
            return
        if tag == "title":
            self.in_title = True
        if tag in BLOCK_TAGS:
            self.chunks.append("\n")

    def handle_endtag(self, tag: str):
        tag = tag.lower()
        if self.skip_stack:
            if tag in self.skip_stack:
                while self.skip_stack and self.skip_stack.pop() != tag:
                    pass
            return
        if tag == "title":
            self.in_title = False
        if tag in BLOCK_TAGS:
            self.chunks.append("\n")

    def handle_data(self, data: str):
        if self.skip_stack:
            return
        if self.in_title:
            self.title_parts.append(data)
            return
        cleaned = " ".join(data.split())
        if cleaned:
            self.chunks.append(cleaned + " ")


def extract_article(html_bytes: bytes, encoding: Optional[str] = None) -> ExtractedArticle:
    text_html = html_bytes.decode(encoding or "utf-8", errors="replace")
    parser = _ArticleParser()
    parser.feed(text_html)
    raw_title = parser.og_title or " ".join("".join(parser.title_parts).split())
    title = raw_title.strip()[:300] if raw_title and raw_title.strip() else None

    body = "".join(parser.chunks)
    lines = [re.sub(r"\s+", " ", line).strip() for line in body.splitlines()]
    paragraphs = [line for line in lines if len(line) >= 2]
    text = "\n\n".join(paragraphs)[:MAX_TEXT_CHARS].strip()
    return ExtractedArticle(title=title, text=text, word_count=count_words(text))


def fetch_article(
    url: str,
    resolver: Resolver = default_resolver,
    transport: Optional[httpx.BaseTransport] = None,
    total_seconds: float = 20.0,
) -> ExtractedArticle:
    """Safely fetch and extract readable text from a public web page."""
    deadline = time.monotonic() + total_seconds
    try:
        current = httpx.URL(url)
    except (httpx.InvalidURL, ValueError, TypeError):
        raise AnalysisError("This web address is not valid.", code="url_not_allowed") from None
    timeout = httpx.Timeout(10.0, connect=5.0)
    with httpx.Client(trust_env=False, follow_redirects=False, timeout=timeout, transport=transport) as client:
        for _hop in range(MAX_REDIRECTS + 1):
            if time.monotonic() > deadline:
                raise AnalysisError("Timed out while loading the web page.", code="provider_timeout")
            try:
                port = _check_url(current)
                host = current.raw_host.decode("ascii")
                ip = _pick_ip(host, port, resolver)
            except FetchError:
                raise AnalysisError("This web address cannot be fetched by the server.", code="url_not_allowed") from None
            pinned = current.copy_with(host=ip)
            default_port = 443 if current.scheme == "https" else 80
            host_header = host if port == default_port else f"{host}:{port}"
            if ":" in host and not host.startswith("["):
                host_header = f"[{host}]" if port == default_port else f"[{host}]:{port}"
            headers = {
                "Host": host_header,
                "User-Agent": ARTICLE_USER_AGENT,
                "Accept": "text/html,application/xhtml+xml;q=0.9,text/plain;q=0.8,*/*;q=0.1",
            }
            request = client.build_request("GET", pinned, headers=headers, extensions={"sni_hostname": host})
            try:
                response = client.send(request, stream=True)
            except httpx.HTTPError:
                raise AnalysisError("Could not reach this web page.", code="provider_unavailable") from None
            try:
                if response.status_code in REDIRECT_CODES:
                    location = response.headers.get("location")
                    if not location:
                        raise AnalysisError("Invalid redirect from web page.", code="provider_unavailable")
                    try:
                        current = current.join(location)
                    except (httpx.InvalidURL, ValueError):
                        raise AnalysisError("Invalid redirect URL.", code="url_not_allowed") from None
                    continue
                if response.status_code in (401, 403):
                    raise AnalysisError("This web page requires login or blocks automated reading.", code="url_requires_login")
                if response.status_code != 200:
                    raise AnalysisError(f"Could not load the web page (HTTP {response.status_code}).", code="provider_unavailable")
                ctype = response.headers.get("content-type", "").lower()
                if ctype and not any(t in ctype for t in ("text/html", "application/xhtml", "text/plain")):
                    raise AnalysisError("This link does not look like a readable web article.", code="unsupported_content")
                data = bytearray()
                for chunk in response.iter_bytes():
                    data.extend(chunk)
                    if len(data) > MAX_HTML_BYTES:
                        break
                    if time.monotonic() > deadline:
                        raise AnalysisError("Timed out while reading the web page.", code="provider_timeout")
                article = extract_article(bytes(data), encoding=response.encoding)
                if len(article.text) < 40:
                    raise AnalysisError("Not enough readable text found on this page.", code="no_content")
                return article
            finally:
                response.close()
    raise AnalysisError("Too many redirects while loading the web page.", code="too_many_redirects")
