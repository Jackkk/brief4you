"""Private storage for podcast audio: any S3-compatible bucket (Cloudflare R2, Backblaze B2, AWS S3...).

Render's disk is wiped on every restart and Neon is not meant for big audio files, so the audio lives in a
private bucket. Nothing is ever public: the API streams the file to its owner.
For local development (and tests) PODCAST_LOCAL_STORAGE_DIR keeps the files in a folder instead.
"""
from functools import lru_cache
from pathlib import Path
from typing import Iterator, Optional

from .config import get_local_storage_dir, get_s3_settings

READ_BLOCK = 64 * 1024


class StorageError(Exception):
    pass


class LocalStorage:
    def __init__(self, folder: str):
        self.base = Path(folder).resolve()
        self.base.mkdir(parents=True, exist_ok=True)

    def _path(self, key: str) -> Path:
        path = (self.base / key).resolve()
        if self.base not in path.parents:
            raise StorageError("invalid key")
        return path

    def put(self, key: str, data: bytes, content_type: str) -> None:
        path = self._path(key)
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(path.suffix + ".tmp")
        tmp.write_bytes(data)
        tmp.replace(path)

    def get(self, key: str) -> bytes:
        try:
            return self._path(key).read_bytes()
        except OSError as exc:
            raise StorageError(type(exc).__name__) from None

    def iter_range(self, key: str, start: int, end: int) -> Iterator[bytes]:
        """Bytes start..end (both included)."""
        with open(self._path(key), "rb") as f:
            f.seek(start)
            left = end - start + 1
            while left > 0:
                block = f.read(min(READ_BLOCK, left))
                if not block:
                    break
                left -= len(block)
                yield block

    def delete_prefix(self, prefix: str) -> None:
        folder = self._path(prefix)
        if folder.is_dir():
            for path in sorted(folder.rglob("*"), reverse=True):
                path.unlink() if path.is_file() else path.rmdir()
            folder.rmdir()


class S3Storage:
    def __init__(self, settings: dict):
        import boto3
        from botocore.config import Config

        self.bucket = settings["bucket"]
        self.client = boto3.client(
            "s3",
            endpoint_url=settings["endpoint_url"] or None,
            aws_access_key_id=settings["access_key"],
            aws_secret_access_key=settings["secret_key"],
            region_name=settings["region"],
            config=Config(signature_version="s3v4", connect_timeout=10, read_timeout=60,
                          retries={"max_attempts": 3, "mode": "standard"}),
        )

    def _call(self, name: str, **kwargs):
        from botocore.exceptions import BotoCoreError, ClientError

        try:
            return getattr(self.client, name)(Bucket=self.bucket, **kwargs)
        except ClientError as exc:
            raise StorageError(exc.response.get("Error", {}).get("Code", "ClientError")) from None
        except BotoCoreError as exc:
            raise StorageError(type(exc).__name__) from None

    def put(self, key: str, data: bytes, content_type: str) -> None:
        self._call("put_object", Key=key, Body=data, ContentType=content_type)

    def get(self, key: str) -> bytes:
        return self._call("get_object", Key=key)["Body"].read()

    def iter_range(self, key: str, start: int, end: int) -> Iterator[bytes]:
        body = self._call("get_object", Key=key, Range=f"bytes={start}-{end}")["Body"]
        try:
            yield from body.iter_chunks(READ_BLOCK)
        finally:
            body.close()

    def delete_prefix(self, prefix: str) -> None:
        while True:
            found = self._call("list_objects_v2", Prefix=prefix.rstrip("/") + "/").get("Contents", [])
            if not found:
                return
            self._call("delete_objects", Delete={"Objects": [{"Key": o["Key"]} for o in found], "Quiet": True})


def s3_configured() -> bool:
    s = get_s3_settings()
    return bool(s["bucket"] and s["access_key"] and s["secret_key"])


@lru_cache(maxsize=4)
def _make(kind: str, value: str):
    return LocalStorage(value) if kind == "local" else S3Storage(get_s3_settings())


def get_storage() -> Optional[object]:
    """The configured storage, or None when podcasts can't be stored (generation is then refused)."""
    if s3_configured():
        s = get_s3_settings()
        return _make("s3", f"{s['endpoint_url']}|{s['bucket']}|{s['access_key']}")
    folder = get_local_storage_dir()
    if folder:
        return _make("local", folder)
    return None
