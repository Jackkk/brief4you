"""Turns raw speech (16-bit mono PCM) into MP3: plays everywhere, including iPhone and every browser."""
import re

import lameenc

SAMPLE_RATE = 24000
BITRATE_KBPS = 64
PAUSE_SECONDS = 0.35  # short silence after each chunk so the joins sound natural


def pcm_rate(mime_type: str, default: int = SAMPLE_RATE) -> int:
    match = re.search(r"rate=(\d+)", mime_type or "")
    return int(match.group(1)) if match else default


def strip_wav_header(data: bytes) -> bytes:
    """Fish may send a WAV container even for PCM; keep only the samples."""
    if data[:4] == b"RIFF" and data[8:12] == b"WAVE":
        pos = 12
        while pos + 8 <= len(data):
            size = int.from_bytes(data[pos + 4:pos + 8], "little")
            if data[pos:pos + 4] == b"data":
                return data[pos + 8:pos + 8 + size]
            pos += 8 + size + (size % 2)
    return data


def pcm_to_mp3(pcm: bytes, rate: int = SAMPLE_RATE) -> tuple:
    """Returns (mp3 bytes, duration in seconds). Constant bitrate, no header frame: chunks can be joined."""
    if len(pcm) % 2:
        pcm = pcm[:-1]
    pcm += b"\x00\x00" * int(rate * PAUSE_SECONDS)
    encoder = lameenc.Encoder()
    encoder.set_bit_rate(BITRATE_KBPS)
    encoder.set_in_sample_rate(rate)
    encoder.set_channels(1)
    encoder.set_quality(2)
    mp3 = bytes(encoder.encode(pcm) + encoder.flush())
    return mp3, round(len(pcm) / 2 / rate, 3)
