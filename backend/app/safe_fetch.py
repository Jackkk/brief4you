"""Download a PDF from a user-given web address without letting the server be tricked into reaching
private machines (SSRF).

Rules, applied to the first address and to every redirect:
- http/https only, ports 80/443 only, no "user:password@" part;
- every IP address the host name resolves to must be public (no loopback, private network, link-local such as
  the cloud metadata service 169.254.169.254, carrier NAT, multicast, reserved, IPv6 unique-local, nor IPv6
  forms that wrap an IPv4 address);
- the connection then goes to that same checked IP (the name is only used for the Host header and the TLS
  certificate check), so a DNS answer can't change between the check and the connection ("DNS rebinding");
- proxy settings from the environment are ignored;
- at most MAX_REDIRECTS redirects, a total time limit and a byte limit; only PDF bytes are accepted.
Error messages never contain the resolved IP addresses.
"""
import ipaddress
import re
import socket
import time
from dataclasses import dataclass
from typing import Callable, List, Optional
from urllib.parse import unquote

import httpx

MAX_REDIRECTS = 5
TOTAL_SECONDS = 30
ALLOWED_PORTS = {80, 443}
REDIRECT_CODES = {301, 302, 303, 307, 308}
PDF_SIGNATURE = b"%PDF-"
SIGNATURE_WINDOW = 1024  # the signature may follow a few junk bytes
USER_AGENT = "LinksApp/1.0 (PDF import)"

# IPv6 ranges that carry an IPv4 address or tunnel to one: refused outright.
TRANSLATION_NETWORKS = [ipaddress.ip_network(n) for n in (
    "64:ff9b::/96", "64:ff9b:1::/48",  # NAT64
    "2002::/16",  # 6to4
    "2001::/32",  # Teredo
    "::/96",  # IPv4-compatible (deprecated)
)]

Resolver = Callable[[str, int], List[str]]


class FetchError(Exception):
    """`code`: url_not_allowed, too_many_redirects, pdf_too_large, url_not_pdf or download_failed."""

    def __init__(self, code: str, **params):
        super().__init__(code)
        self.code = code
        self.params = params


@dataclass
class Fetched:
    data: bytes
    final_url: str
    filename: Optional[str]  # from Content-Disposition or the last part of the address


def default_resolver(host: str, port: int) -> List[str]:
    infos = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
    return list(dict.fromkeys(info[4][0] for info in infos))


def is_public_ip(value: str) -> bool:
    try:
        ip = ipaddress.ip_address(value)
    except ValueError:
        return False  # includes IPv6 with a zone id ("fe80::1%eth0")
    if isinstance(ip, ipaddress.IPv6Address):
        if ip.ipv4_mapped is not None:
            return is_public_ip(str(ip.ipv4_mapped))
        if any(ip in net for net in TRANSLATION_NETWORKS):
            return False
    return ip.is_global and not (ip.is_multicast or ip.is_reserved or ip.is_loopback or ip.is_link_local
                                 or ip.is_private or ip.is_unspecified)


def _check_url(url: httpx.URL) -> int:
    """The port, or FetchError when the address itself is not allowed."""
    if url.scheme not in ("http", "https") or not url.host or url.userinfo:
        raise FetchError("url_not_allowed")
    port = url.port or (443 if url.scheme == "https" else 80)
    if port not in ALLOWED_PORTS:
        raise FetchError("url_not_allowed")
    return port


def _pick_ip(host: str, port: int, resolver: Resolver) -> str:
    try:
        ipaddress.ip_address(host)
        ips = [host]  # already an IP: checked like a resolved one
    except ValueError:
        try:
            ips = resolver(host, port)
        except (OSError, UnicodeError):
            raise FetchError("download_failed") from None
    if not ips:
        raise FetchError("download_failed")
    if not all(is_public_ip(ip) for ip in ips):
        raise FetchError("url_not_allowed")
    ipv4 = [ip for ip in ips if ":" not in ip]
    return (ipv4 or ips)[0]


def _filename(response: httpx.Response, url: httpx.URL) -> Optional[str]:
    disposition = response.headers.get("content-disposition", "")
    match = re.search(r"filename\*\s*=\s*[^']*'[^']*'([^;]+)", disposition, re.I) or \
        re.search(r'filename\s*=\s*"?([^";]+)"?', disposition, re.I)
    if match:
        return unquote(match.group(1)).strip() or None
    last = unquote(url.path.rsplit("/", 1)[-1]).strip()
    return last or None


def _bad_content_type(content_type: str) -> bool:
    mime = content_type.split(";", 1)[0].strip().lower()
    return mime.startswith("text/") or any(word in mime for word in ("html", "json", "xml", "javascript"))


def fetch_pdf(url: str, max_bytes: int, resolver: Resolver = default_resolver,
              transport: Optional[httpx.BaseTransport] = None, total_seconds: float = TOTAL_SECONDS) -> Fetched:
    deadline = time.monotonic() + total_seconds
    try:
        current = httpx.URL(url)
    except (httpx.InvalidURL, ValueError, TypeError):
        raise FetchError("url_not_allowed") from None
    timeout = httpx.Timeout(10.0, connect=5.0)
    with httpx.Client(trust_env=False, follow_redirects=False, timeout=timeout, transport=transport) as client:
        for _hop in range(MAX_REDIRECTS + 1):
            if time.monotonic() > deadline:
                raise FetchError("download_failed")
            port = _check_url(current)
            host = current.raw_host.decode("ascii")  # IDNA form ("xn--…") for DNS, Host and TLS
            ip = _pick_ip(host, port, resolver)
            pinned = current.copy_with(host=ip)
            default_port = 443 if current.scheme == "https" else 80
            host_header = host if port == default_port else f"{host}:{port}"
            if ":" in host and not host.startswith("["):
                host_header = f"[{host}]" if port == default_port else f"[{host}]:{port}"
            headers = {"Host": host_header, "User-Agent": USER_AGENT,
                       "Accept": "application/pdf, application/octet-stream;q=0.9, */*;q=0.1"}
            request = client.build_request("GET", pinned, headers=headers, extensions={"sni_hostname": host})
            try:
                response = client.send(request, stream=True)
            except httpx.HTTPError:
                raise FetchError("download_failed") from None
            try:
                if response.status_code in REDIRECT_CODES:
                    location = response.headers.get("location")
                    if not location:
                        raise FetchError("download_failed")
                    try:
                        current = current.join(location)
                    except (httpx.InvalidURL, ValueError):
                        raise FetchError("url_not_allowed") from None
                    continue
                if response.status_code in (401, 403):  # the PDF needs the user's own sign-in on that site
                    raise FetchError("url_requires_login")
                if response.status_code != 200:
                    raise FetchError("download_failed")
                if _bad_content_type(response.headers.get("content-type", "")):
                    raise FetchError("url_not_pdf")
                declared = response.headers.get("content-length", "")
                if declared.isdigit() and int(declared) > max_bytes:
                    raise FetchError("pdf_too_large")
                data = bytearray()
                checked = False
                for chunk in response.iter_bytes():
                    data.extend(chunk)
                    if len(data) > max_bytes:
                        raise FetchError("pdf_too_large")
                    if not checked and len(data) >= SIGNATURE_WINDOW:
                        if PDF_SIGNATURE not in data[:SIGNATURE_WINDOW]:
                            raise FetchError("url_not_pdf")
                        checked = True
                    if time.monotonic() > deadline:
                        raise FetchError("download_failed")
                if PDF_SIGNATURE not in data[:SIGNATURE_WINDOW]:
                    raise FetchError("url_not_pdf")
                return Fetched(data=bytes(data), final_url=str(current), filename=_filename(response, current))
            except httpx.HTTPError:
                raise FetchError("download_failed") from None
            finally:
                response.close()
        raise FetchError("too_many_redirects")
