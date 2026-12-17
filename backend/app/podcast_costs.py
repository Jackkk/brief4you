"""Maximum-cost estimates for each paid step of a podcast (script + one request per audio chunk).

Every estimate is an upper bound at list prices, so the budget reservation can only be too high, never
too low. None = the price of that model is unknown: generation is then refused.
"""
import math
from typing import List, Optional

from .pricing import fish_price, gemini_tts_price, micros, script_price
from .podcast_script import CHUNK_MAX_WORDS, SYSTEM_RULES, WORDS_PER_MINUTE, target_words
from .tts import chunk_text_bytes

# Upper bounds used before the script exists (it is checked again, exactly, once it is written).
SCRIPT_WORD_MARGIN = 1.3
FISH_BYTES_PER_WORD = 8  # UTF-8 bytes incl. space and accents (French ≈ 6.5)
GEMINI_TTS_MAX_OUTPUT_TOKENS = 16_384  # hard limit of one Gemini TTS answer
GEMINI_TTS_PROMPT_OVERHEAD_TOKENS = 300
WORDS_PER_TURN = 20  # shortest average speaking turn assumed for two hosts (one direction/tag per turn)
WORDS_PER_PARAGRAPH = 60  # narrator: one direction per paragraph
EXTEND_DRAFT_CHARS_PER_TOKEN = 6  # the draft repeated in the extend request is at most the first answer


def script_step_max(model: str, request_chars: int, max_output_tokens: int) -> Optional[int]:
    price = script_price(model)
    if price is None:
        return None
    input_tokens = (request_chars + len(SYSTEM_RULES)) / 2  # real ratio is ~4 chars per token
    # Thinking tokens are billed as output: allow twice the visible output limit.
    return micros(input_tokens, price[0]) + micros(2 * max_output_tokens, price[1])


def extend_step_max(model: str, request_chars: int, max_output_tokens: int) -> Optional[int]:
    """The optional second script call (the request plus the short draft)."""
    return script_step_max(model, request_chars + EXTEND_DRAFT_CHARS_PER_TOKEN * max_output_tokens, max_output_tokens)


def _style_chars(voices: Optional[dict]) -> int:
    return max((len(r.get("style") or "") for r in (voices or {}).get("roles") or []), default=0)


def chunk_max(provider: str, model: str, segments: List[dict], style: str, voices: dict) -> Optional[int]:
    if provider == "fish":
        price = fish_price(model)
        return None if price is None else micros(chunk_text_bytes(segments, style, voices), price)
    price = gemini_tts_price(model)
    if price is None:
        return None
    chars = sum(len(s["text"]) for s in segments) + len(segments) * (_style_chars(voices) + 20)
    return micros(chars / 2 + GEMINI_TTS_PROMPT_OVERHEAD_TOKENS, price[0]) + micros(GEMINI_TTS_MAX_OUTPUT_TOKENS, price[1])


def chunk_usage(provider: str, model: str, segments: List[dict], style: str, voices: dict,
                input_tokens: Optional[int], output_tokens: Optional[int]) -> Optional[int]:
    """Cost from measured usage (Gemini: tokens reported by Google; Fish: the bytes we sent)."""
    if provider == "fish":
        price = fish_price(model)
        return None if price is None else micros(chunk_text_bytes(segments, style, voices), price)
    price = gemini_tts_price(model)
    if price is None or input_tokens is None or output_tokens is None:
        return None
    return micros(input_tokens, price[0]) + micros(output_tokens, price[1])


def script_usage(model: str, input_tokens: Optional[int], output_tokens: Optional[int]) -> Optional[int]:
    price = script_price(model)
    if price is None or input_tokens is None or output_tokens is None:
        return None
    return micros(input_tokens, price[0]) + micros(output_tokens, price[1])


def audio_pre_max(provider: str, model: str, style: str, duration_minutes: int, wpm: int = WORDS_PER_MINUTE,
                  voices: Optional[dict] = None) -> Optional[int]:
    """Before the script exists: assumes a script 30 % longer than the target."""
    words = math.ceil(target_words(duration_minutes, wpm) * SCRIPT_WORD_MARGIN)
    chunks = math.ceil(words / CHUNK_MAX_WORDS) + 1
    turn_words = WORDS_PER_TURN if style == "two_hosts" else WORDS_PER_PARAGRAPH
    direction = _style_chars(voices) * 2 + 3 if _style_chars(voices) else 0  # "[...] " in UTF-8 (accents)
    if provider == "fish":
        price = fish_price(model)
        tags = 16 if style == "two_hosts" else 0  # "<|speaker:0|>" before each turn
        per_turn = tags + direction
        return None if price is None else micros(words * FISH_BYTES_PER_WORD + per_turn * words // turn_words, price)
    price = gemini_tts_price(model)
    if price is None:
        return None
    chars_per_chunk = CHUNK_MAX_WORDS * 7 + (CHUNK_MAX_WORDS // turn_words) * (_style_chars(voices) + 20)
    per_chunk = micros(chars_per_chunk / 2 + GEMINI_TTS_PROMPT_OVERHEAD_TOKENS, price[0]) + micros(
        GEMINI_TTS_MAX_OUTPUT_TOKENS, price[1])
    return chunks * per_chunk


def audio_remaining_max(provider: str, model: str, style: str, chunks: List[List[dict]], done: set,
                        voices: dict) -> Optional[int]:
    total = 0
    for index, segments in enumerate(chunks):
        if index in done:
            continue
        value = chunk_max(provider, model, segments, style, voices)
        if value is None:
            return None
        total += value
    return total
