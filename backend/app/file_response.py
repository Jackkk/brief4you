"""Stream a private stored file to its owner, with HTTP Range support (players and viewers can seek)."""
import re

from fastapi import Request
from fastapi.responses import Response, StreamingResponse

PRIVATE_HEADERS = {"Accept-Ranges": "bytes", "Cache-Control": "private, no-store", "Referrer-Policy": "no-referrer",
                   "X-Content-Type-Options": "nosniff"}


def ranged_file_response(request: Request, store, key: str, size: int, media_type: str,
                         headers: dict) -> Response:
    headers = {**PRIVATE_HEADERS, **headers}
    start, end, code = 0, size - 1, 200
    range_header = request.headers.get("range")
    if range_header:
        match = re.fullmatch(r"bytes=(\d*)-(\d*)", range_header.strip())
        if not match or (not match.group(1) and not match.group(2)):
            return Response(status_code=416, headers={"Content-Range": f"bytes */{size}"})
        if match.group(1):
            start = int(match.group(1))
            end = min(int(match.group(2)), size - 1) if match.group(2) else size - 1
        else:  # last N bytes
            start = max(0, size - int(match.group(2)))
        if start >= size or start > end:
            return Response(status_code=416, headers={"Content-Range": f"bytes */{size}"})
        code = 206
        headers["Content-Range"] = f"bytes {start}-{end}/{size}"
    headers["Content-Length"] = str(end - start + 1)
    return StreamingResponse(store.iter_range(key, start, end), status_code=code, media_type=media_type,
                             headers=headers)
