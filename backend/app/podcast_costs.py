"""Maximum-cost estimates for each paid step of a podcast (script + one request per audio chunk).

Every estimate is an upper bound at list prices, so the budget reservation can only be too high, never
too low. None = the price of that model is unknown: generation is then refused.
"""
import math
from typing import List, Optional

from .pricing import fish_price, gemini_tts_price, micros, script_price
from .podcast_script import CHUNK_MAX_WORDS, SYSTEM_RULES, target_words
from .tts import chunk_text_bytes

# Upper bounds used before the script exists (it is checked again, exactly, once it is written).
SCRIPT_WORD_MARGIN = 1.3
FISH_BYTES_PER_WORD = 8  # UTF-8 bytes incl. space and accents (French ≈ 6.5)
GEMINI_TTS_MAX_OUTPUT_TOKENS = 16_384  # hard limit of one Gemini TTS answer
GEMINI_TTS_PROMPT_OVERHEAD_TOKENS = 300


def script_step_max(model: str, request_chars: int, max_output_tokens: int) -> Optional[int]:
    price = script_price(model)
    if price is None:
        return None
    input_tokens = (request_chars + len(SYSTEM_RULES)) / 2  # real ratio is ~4 chars per token
    # Thinking tokens are billed as output: allow twice the visible output limit.
    return micros(input_tokens, price[0]) + micros(2 * max_output_tokens, price[1])


def chunk_max(provider: str, model: str, segments: List[dict], style: str) -> Optional[int]:
    if provider == "fish":
        price = fish_price(model)
        return None if price is None else micros(chunk_text_bytes(segments, style), price)
    price = gemini_tts_price(model)
    if price is None:
        return None
    chars = sum(len(s["text"]) for s in segments)
    return micros(chars / 2 + GEMINI_TTS_PROMPT_OVERHEAD_TOKENS, price[0]) + micros(GEMINI_TTS_MAX_OUTPUT_TOKENS, price[1])


def chunk_usage(provider: str, model: str, segments: List[dict], style: str, input_tokens: Optional[int],
                output_tokens: Optional[int]) -> Optional[int]:
    """Cost from measured usage (Gemini: tokens reported by Google; Fish: the bytes we sent)."""
    if provider == "fish":
        price = fish_price(model)
        return None if price is None else micros(chunk_text_bytes(segments, style), price)
    price = gemini_tts_price(model)
    if price is None or input_tokens is None or output_tokens is None:
        return None
    return micros(input_tokens, price[0]) + micros(output_tokens, price[1])


def script_usage(model: str, input_tokens: Optional[int], output_tokens: Optional[int]) -> Optional[int]:
    price = script_price(model)
    if price is None or input_tokens is None or output_tokens is None:
        return None
    return micros(input_tokens, price[0]) + micros(output_tokens, price[1])


def audio_pre_max(provider: str, model: str, style: str, duration_minutes: int) -> Optional[int]:
    """Before the script exists: assumes a script 30 % longer than the target."""
    words = math.ceil(target_words(duration_minutes) * SCRIPT_WORD_MARGIN)
    chunks = math.ceil(words / CHUNK_MAX_WORDS) + 1
    if provider == "fish":
        price = fish_price(model)
        tags = 16 * words // 20 if style == "two_hosts" else 0  # "<|speaker:0|>" about every 20 words
        return None if price is None else micros(words * FISH_BYTES_PER_WORD + tags, price)
    price = gemini_tts_price(model)
    if price is None:
        return None
    chars_per_chunk = CHUNK_MAX_WORDS * 7
    per_chunk = micros(chars_per_chunk / 2 + GEMINI_TTS_PROMPT_OVERHEAD_TOKENS, price[0]) + micros(
        GEMINI_TTS_MAX_OUTPUT_TOKENS, price[1])
    return chunks * per_chunk


def audio_remaining_max(provider: str, model: str, style: str, chunks: List[List[dict]], done: set) -> Optional[int]:
    total = 0
    for index, segments in enumerate(chunks):
        if index in done:
            continue
        value = chunk_max(provider, model, segments, style)
        if value is None:
            return None
        total += value
    return total
