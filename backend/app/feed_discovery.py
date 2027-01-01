"""SSRF-safe RSS / Atom / YouTube-channel discovery and XML parser (no extra dependencies)."""
import re
import time
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from email.utils import parsedate_to_datetime
from html.parser import HTMLParser
from typing import Dict, List, Optional, Tuple
from urllib.parse import parse_qs, urlparse

import httpx

from . import youtube_data_api
from .article import extract_article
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
from .youtube import youtube_video_id as extract_video_id

MAX_FEED_BYTES = 2 * 1024 * 1024
FEED_USER_AGENT = "Brief4you/1.3 (RSS & Podcast Reader)"
COMMON_FEED_PATHS = ("/feed", "/rss.xml", "/feed.xml", "/atom.xml", "/rss", "/index.xml")
YT_HOSTS = {"youtube.com", "www.youtube.com", "m.youtube.com"}
YT_CHANNEL_ID_RE = re.compile(r"\b(UC[\w-]{22})\b")


@dataclass
class ParsedEntry:
    guid: str
    url: str
    title: str
    published_at: Optional[datetime]
    video_id: Optional[str] = None
    content_text: str = ""
    summary_excerpt: str = ""


@dataclass
class ParsedFeed:
    feed_url: str
    site_url: Optional[str]
    title: str
    kind: str  # "rss" | "youtube"
    entries: List[ParsedEntry] = field(default_factory=list)
    week_counts: Dict[str, int] = field(default_factory=dict)


def is_youtube_channel_url(url: str) -> bool:
    """True when `url` points to a YouTube channel/handle/feed (including bare `@handle`) rather than a single video."""
    if not url or extract_video_id(url):
        return False
    stripped = url.strip()
    if stripped.startswith("@") and len(stripped) > 2 and " " not in stripped and "/" not in stripped:
        return True
    try:
        parsed = urlparse(stripped)
    except ValueError:
        return False
    host = (parsed.hostname or "").lower()
    if host not in YT_HOSTS:
        return False
    path = parsed.path or ""
    if path.startswith("/feeds/videos.xml"):
        return True
    if path.startswith("/@") and len(path) > 2:
        return True
    if any(path.startswith(prefix) for prefix in ("/channel/", "/c/", "/user/")):
        return True
    return False


def _safe_get(
    url: str,
    resolver: Resolver = default_resolver,
    transport: Optional[httpx.BaseTransport] = None,
    total_seconds: float = 18.0,
) -> Tuple[str, str, bytes]:
    """Safely GET `url` with SSRF IP pinning, returning (final_url, content_type, body_bytes)."""
    deadline = time.monotonic() + total_seconds
    try:
        current = httpx.URL(url.strip())
    except (httpx.InvalidURL, ValueError, TypeError):
        raise AnalysisError("This web address is not valid.", code="url_not_allowed") from None
    timeout = httpx.Timeout(10.0, connect=5.0)
    with httpx.Client(trust_env=False, follow_redirects=False, timeout=timeout, transport=transport) as client:
        for _hop in range(MAX_REDIRECTS + 1):
            if time.monotonic() > deadline:
                raise AnalysisError("Timed out while contacting the feed.", code="provider_timeout")
            try:
                port = _check_url(current)
                host = current.raw_host.decode("ascii")
                ip = _pick_ip(host, port, resolver)
            except FetchError:
                raise AnalysisError("This address cannot be fetched by the server.", code="url_not_allowed") from None
            pinned = current.copy_with(host=ip)
            default_port = 443 if current.scheme == "https" else 80
            host_header = host if port == default_port else f"{host}:{port}"
            if ":" in host and not host.startswith("["):
                host_header = f"[{host}]" if port == default_port else f"[{host}]:{port}"
            headers = {
                "Host": host_header,
                "User-Agent": FEED_USER_AGENT,
                "Accept": "application/atom+xml,application/rss+xml,application/xml,text/xml,text/html;q=0.9,*/*;q=0.5",
                "Cookie": "CONSENT=YES+cb.20240101-00-p0.en+FX+999",
            }
            req = client.build_request("GET", pinned, headers=headers, extensions={"sni_hostname": host})
            try:
                resp = client.send(req, stream=True)
            except httpx.HTTPError:
                raise AnalysisError("Could not reach this site or feed.", code="provider_unavailable") from None
            try:
                if resp.status_code in REDIRECT_CODES:
                    loc = resp.headers.get("location")
                    if not loc:
                        raise AnalysisError("Invalid redirect from feed.", code="provider_unavailable")
                    try:
                        current = current.join(loc)
                    except (httpx.InvalidURL, ValueError):
                        raise AnalysisError("Invalid redirect URL.", code="url_not_allowed") from None
                    continue
                if resp.status_code != 200:
                    raise AnalysisError(f"Feed returned HTTP {resp.status_code}.", code="provider_unavailable")
                data = bytearray()
                for chunk in resp.iter_bytes():
                    data.extend(chunk)
                    if len(data) > MAX_FEED_BYTES:
                        break
                    if time.monotonic() > deadline:
                        raise AnalysisError("Timed out while downloading feed.", code="provider_timeout")
                ctype = resp.headers.get("content-type", "").lower()
                return str(current), ctype, bytes(data)
            finally:
                resp.close()
    raise AnalysisError("Too many redirects while loading feed.", code="too_many_redirects")


def _local_name(tag: str) -> str:
    return tag.rsplit("}", 1)[-1].lower() if "}" in tag else tag.lower()


def _parse_date(raw: Optional[str]) -> Optional[datetime]:
    if not raw or not raw.strip():
        return None
    val = raw.strip()
    try:
        dt = parsedate_to_datetime(val)
        if dt is not None:
            return dt.astimezone(timezone.utc) if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
    except (TypeError, ValueError):
        pass
    iso = val.replace("Z", "+00:00")
    try:
        dt = datetime.fromisoformat(iso)
        return dt.astimezone(timezone.utc) if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
    except ValueError:
        pass
    m = re.match(r"^(\d{4}-\d{2}-\d{2})", val)
    if m:
        try:
            return datetime.strptime(m.group(1), "%Y-%m-%d").replace(tzinfo=timezone.utc)
        except ValueError:
            return None
    return None


def _html_snippet_to_text(raw: str) -> str:
    if not raw:
        return ""
    if "<" not in raw and "&" not in raw:
        return re.sub(r"\s+", " ", raw).strip()
    art = extract_article(f"<html><body>{raw}</body></html>".encode("utf-8"))
    return art.text.strip()


def _compute_week_counts(entries: List[ParsedEntry], now: Optional[datetime] = None) -> Dict[str, int]:
    ref = (now or datetime.now(timezone.utc)).astimezone(timezone.utc).date()
    days = {(ref - timedelta(days=offset)).isoformat(): 0 for offset in range(7)}
    for e in entries:
        if e.published_at is not None:
            key = e.published_at.astimezone(timezone.utc).date().isoformat()
            if key in days:
                days[key] += 1
    return days


def looks_like_xml_feed(data: bytes) -> bool:
    head = data[:2048].lstrip().lower()
    if head.startswith(b"<!doctype html") or head.startswith(b"<html"):
        return False
    return any(tok in head for tok in (b"<rss", b"<feed", b"<rdf:rdf", b"xmlns=\"http://www.w3.org/2005/atom\""))


def parse_feed_xml(xml_bytes: bytes, feed_url: str, fallback_site_url: Optional[str] = None) -> ParsedFeed:
    """Parse RSS 2.0, RSS 1.0/RDF, or Atom XML bytes into a structured ParsedFeed."""
    cleaned = xml_bytes.lstrip(b"\xef\xbb\xbf \t\r\n")
    try:
        root = ET.fromstring(cleaned)
    except ET.ParseError as exc:
        raise AnalysisError("This address did not return a valid RSS or Atom XML feed.", code="invalid_feed") from exc

    rname = _local_name(root.tag)
    is_yt = "youtube.com/feeds/videos.xml" in feed_url.lower()
    feed_title = ""
    site_url = fallback_site_url
    entries: List[ParsedEntry] = []

    if rname == "rss" or rname == "rdf":
        channel = next((c for c in root if _local_name(c.tag) == "channel"), root)
        for child in channel:
            cname = _local_name(child.tag)
            if cname == "title" and child.text and not feed_title:
                feed_title = child.text.strip()
            elif cname == "link" and child.text and not child.attrib:
                site_url = child.text.strip()
        item_nodes = [c for c in channel if _local_name(c.tag) == "item"]
        if not item_nodes and rname == "rdf":
            item_nodes = [c for c in root if _local_name(c.tag) == "item"]
        for item in item_nodes:
            title = ""
            link = ""
            guid = ""
            pub_raw = None
            desc = ""
            encoded = ""
            for ch in item:
                cn = _local_name(ch.tag)
                txt = (ch.text or "").strip()
                if cn == "title" and txt:
                    title = txt
                elif cn == "link" and txt and not link:
                    link = txt
                elif cn == "guid" and txt:
                    guid = txt
                elif cn in ("pubdate", "date", "published", "updated") and txt and not pub_raw:
                    pub_raw = txt
                elif cn == "encoded" and txt:
                    encoded = txt
                elif cn in ("description", "summary") and txt and not desc:
                    desc = txt
            url = link or (guid if guid.startswith("http") else "")
            if not url and not title:
                continue
            vid = extract_video_id(url) if url else None
            if vid:
                is_yt = True
            raw_body = encoded or desc
            text_body = _html_snippet_to_text(raw_body)
            excerpt = re.sub(r"\s+", " ", text_body)[:260].strip()
            entries.append(
                ParsedEntry(
                    guid=(guid or url or title)[:500],
                    url=url or site_url or feed_url,
                    title=(title or url or "Untitled")[:500],
                    published_at=_parse_date(pub_raw),
                    video_id=vid,
                    content_text=text_body,
                    summary_excerpt=excerpt,
                )
            )
    elif rname == "feed":
        for child in root:
            cname = _local_name(child.tag)
            if cname == "title" and child.text and not feed_title:
                feed_title = child.text.strip()
            elif cname == "link":
                rel = (child.attrib.get("rel") or "alternate").lower()
                href = (child.attrib.get("href") or "").strip()
                if rel == "alternate" and href:
                    site_url = href
        for entry in (c for c in root if _local_name(c.tag) == "entry"):
            title = ""
            link = ""
            guid = ""
            pub_raw = None
            content_raw = ""
            summary_raw = ""
            vid = None
            for ch in entry:
                cn = _local_name(ch.tag)
                txt = (ch.text or "").strip()
                if cn == "title" and txt:
                    title = txt
                elif cn == "id" and txt:
                    guid = txt
                elif cn == "videoid" and txt:
                    vid = txt
                    is_yt = True
                elif cn == "link":
                    rel = (ch.attrib.get("rel") or "alternate").lower()
                    href = (ch.attrib.get("href") or "").strip()
                    if href and (rel == "alternate" or not link):
                        link = href
                elif cn in ("published", "updated") and txt and not pub_raw:
                    pub_raw = txt
                elif cn == "content" and txt:
                    content_raw = txt
                elif cn == "summary" and txt:
                    summary_raw = txt
                elif cn == "group":  # media:group in YouTube Atom feeds
                    for sub in ch:
                        if _local_name(sub.tag) == "description" and sub.text:
                            summary_raw = sub.text.strip()
            if not vid and link:
                vid = extract_video_id(link)
            if vid and not link:
                link = f"https://www.youtube.com/watch?v={vid}"
            if not link and not title:
                continue
            text_body = _html_snippet_to_text(content_raw or summary_raw)
            excerpt = re.sub(r"\s+", " ", text_body)[:260].strip()
            entries.append(
                ParsedEntry(
                    guid=(guid or (f"yt:video:{vid}" if vid else link) or title)[:500],
                    url=link or site_url or feed_url,
                    title=(title or link or "Untitled")[:500],
                    published_at=_parse_date(pub_raw),
                    video_id=vid,
                    content_text=text_body,
                    summary_excerpt=excerpt,
                )
            )
    else:
        raise AnalysisError("Unsupported XML format (expected RSS or Atom feed).", code="invalid_feed")

    if not feed_title:
        parsed_u = urlparse(site_url or feed_url)
        feed_title = parsed_u.hostname or "RSS Feed"

    return ParsedFeed(
        feed_url=feed_url,
        site_url=site_url,
        title=feed_title[:250],
        kind="youtube" if is_yt else "rss",
        entries=entries,
        week_counts=_compute_week_counts(entries),
    )


class _FeedLinkParser(HTMLParser):
    """Extracts <link rel="alternate" type="application/rss+xml|atom+xml"> and YouTube channel metadata."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.feeds: List[Tuple[str, str]] = []  # (href, title)
        self.meta_channel_id: Optional[str] = None

    def handle_starttag(self, tag: str, attrs):
        t = tag.lower()
        amap = {k.lower(): (v or "").strip() for k, v in attrs}
        if t == "link":
            rel = amap.get("rel", "").lower()
            ltype = amap.get("type", "").lower()
            href = amap.get("href", "")
            if "alternate" in rel and href and any(x in ltype for x in ("rss", "atom", "xml")):
                self.feeds.append((href, amap.get("title", "")))
        elif t == "meta":
            if amap.get("itemprop", "").lower() in ("identifier", "channelid"):
                val = amap.get("content", "")
                if YT_CHANNEL_ID_RE.fullmatch(val):
                    self.meta_channel_id = val


def _extract_youtube_channel_id(url: str, html_text: str = "") -> Optional[str]:
    parsed = urlparse(url)
    if parsed.path.startswith("/feeds/videos.xml"):
        cid = parse_qs(parsed.query).get("channel_id", [None])[0]
        if cid and YT_CHANNEL_ID_RE.fullmatch(cid):
            return cid
    m = re.match(r"^/channel/(UC[\w-]{22})", parsed.path or "")
    if m:
        return m.group(1)
    if html_text:
        parser = _FeedLinkParser()
        parser.feed(html_text[:600_000])
        for href, _ in parser.feeds:
            if "channel_id=UC" in href:
                hm = YT_CHANNEL_ID_RE.search(href)
                if hm:
                    return hm.group(1)
        if parser.meta_channel_id:
            return parser.meta_channel_id
        for pat in (r'"externalId"\s*:\s*"(UC[\w-]{22})"', r'"browseId"\s*:\s*"(UC[\w-]{22})"', r'"channelId"\s*:\s*"(UC[\w-]{22})"'):
            jm = re.search(pat, html_text)
            if jm:
                return jm.group(1)
    return None


def discover_feeds(
    url: str,
    resolver: Resolver = default_resolver,
    transport: Optional[httpx.BaseTransport] = None,
) -> List[ParsedFeed]:
    """Discover one or more RSS/Atom/YouTube feeds from any channel URL, website URL, or direct XML URL."""
    cleaned = (url or "").strip()
    if not cleaned:
        raise AnalysisError("Please enter a URL.", code="url_not_allowed")
    if cleaned.startswith("@") and is_youtube_channel_url(cleaned):
        cleaned = f"https://www.youtube.com/{cleaned}"
    elif not cleaned.startswith(("http://", "https://")):
        cleaned = "https://" + cleaned

    # Hybrid YouTube channel path: prefer official YouTube Data API v3 when configured, fallback to RSS XML
    if is_youtube_channel_url(cleaned):
        if youtube_data_api.is_configured():
            api_feed = youtube_data_api.fetch_channel_feed(cleaned)
            if api_feed is not None:
                return [api_feed]
        # Fast path: direct YouTube /channel/UC... or /feeds/videos.xml?channel_id=UC...
        direct_cid = _extract_youtube_channel_id(cleaned)
        if direct_cid:
            yt_feed_url = f"https://www.youtube.com/feeds/videos.xml?channel_id={direct_cid}"
            final_url, _, xml_bytes = _safe_get(yt_feed_url, resolver=resolver, transport=transport)
            site = f"https://www.youtube.com/channel/{direct_cid}"
            return [parse_feed_xml(xml_bytes, final_url, fallback_site_url=site)]

    final_url, ctype, data = _safe_get(cleaned, resolver=resolver, transport=transport)
    if looks_like_xml_feed(data):
        return [parse_feed_xml(data, final_url)]

    html_text = data.decode("utf-8", errors="replace")

    # YouTube @handle / /c/ / /user/ channel HTML
    if is_youtube_channel_url(final_url) or is_youtube_channel_url(cleaned):
        cid = _extract_youtube_channel_id(final_url, html_text)
        if not cid:
            raise AnalysisError("Could not locate the YouTube channel RSS feed for this page.", code="invalid_feed")
        yt_feed_url = f"https://www.youtube.com/feeds/videos.xml?channel_id={cid}"
        _, _, xml_bytes = _safe_get(yt_feed_url, resolver=resolver, transport=transport)
        return [parse_feed_xml(xml_bytes, yt_feed_url, fallback_site_url=final_url)]

    # Standard website HTML: check <link rel="alternate"> tags first
    parser = _FeedLinkParser()
    parser.feed(html_text[:500_000])
    base = httpx.URL(final_url)
    candidate_urls: List[str] = []
    seen = set()
    for href, _title in parser.feeds:
        try:
            resolved = str(base.join(href))
        except (httpx.InvalidURL, ValueError):
            continue
        if resolved not in seen:
            seen.add(resolved)
            candidate_urls.append(resolved)

    # Probe common feed paths if the HTML didn't advertise <link rel="alternate">
    if not candidate_urls:
        origin = f"{base.scheme}://{base.host}" + (f":{base.port}" if base.port not in (None, 80, 443) else "")
        for suffix in COMMON_FEED_PATHS:
            cand = origin + suffix
            if cand not in seen:
                seen.add(cand)
                candidate_urls.append(cand)

    found: List[ParsedFeed] = []
    for cand in candidate_urls[:6]:
        try:
            f_url, _, f_bytes = _safe_get(cand, resolver=resolver, transport=transport, total_seconds=8.0)
            if looks_like_xml_feed(f_bytes):
                found.append(parse_feed_xml(f_bytes, f_url, fallback_site_url=final_url))
                if not parser.feeds:
                    break  # Stop probing common paths once one succeeds
        except AnalysisError:
            continue

    if not found:
        raise AnalysisError("No RSS or Atom feed was found at this address.", code="invalid_feed")
    return found
