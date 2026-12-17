"""List prices (USD) used to estimate and cap podcast costs. These are app estimates, not invoices.

Sources (checked 2026-12):
- Gemini: https://ai.google.dev/gemini-api/docs/pricing (paid tier, per 1M tokens).
- Fish Audio: https://docs.fish.audio/developer-guide/models-pricing/pricing-and-rate-limits (per 1M UTF-8 bytes).
If a model is not in this table and no PODCAST_PRICE_* override is set, generation is refused (no guessing).
"""
from datetime import date, timedelta
from typing import Optional

from .config import get_price_override

MICROS = 1_000_000

# Gemini text models: (input, output) per 1M tokens. Thinking tokens are billed as output.
SCRIPT_PRICES = {
    "gemini-3.5-flash-lite": (0.30, 2.50),
    "gemini-3.5-flash": (0.50, 3.50),
}

# Gemini TTS: list of (valid from, input per 1M, audio output per 1M). Prices double on 2027-01-01.
TTS_PRICES = {
    "gemini-3.8-flash-tts": [(date(2000, 1, 1), 0.50, 9.0), (date(2027, 1, 1), 1.0, 18.0)],
    "gemini-3.8-flash-lite-tts": [(date(2000, 1, 1), 0.50, 6.0), (date(2027, 1, 1), 1.0, 12.0)],
}

# Fish Audio TTS per 1M UTF-8 bytes of input text.
FISH_PRICES = {
    "s3-pro": 15.0,
    "s3-pro-free": 0.0,
    "s2.1-pro": 15.0,
    "s2-pro": 15.0,
    "drama-3": 50.0,
}


def _today() -> date:
    return date.today()


def script_price(model: str) -> Optional[tuple]:
    i, o = get_price_override("PODCAST_PRICE_SCRIPT_INPUT"), get_price_override("PODCAST_PRICE_SCRIPT_OUTPUT")
    if i is not None and o is not None:
        return (i, o)
    return SCRIPT_PRICES.get(model)


def gemini_tts_price(model: str) -> Optional[tuple]:
    """(input, output) per 1M tokens. Uses the higher of today's price and the price in 2 days, so a job
    running across a price change is never under-reserved."""
    i, o = get_price_override("PODCAST_PRICE_TTS_INPUT"), get_price_override("PODCAST_PRICE_TTS_OUTPUT")
    if i is not None and o is not None:
        return (i, o)
    table = TTS_PRICES.get(model)
    if not table:
        return None

    def at(day: date) -> tuple:
        current = table[0]
        for row in table:
            if row[0] <= day:
                current = row
        return current[1], current[2]

    a, b = at(_today()), at(_today() + timedelta(days=2))
    return (max(a[0], b[0]), max(a[1], b[1]))


def fish_price(model: str) -> Optional[float]:
    override = get_price_override("PODCAST_PRICE_FISH_PER_M_BYTES")
    if override is not None:
        return override
    return FISH_PRICES.get(model)


def micros(tokens_or_bytes: float, usd_per_million: float) -> int:
    """Cost in micro-dollars, rounded up: tokens * (USD / 1M) * 1M micros = tokens * USD."""
    value = tokens_or_bytes * usd_per_million
    return int(value) + (0 if value == int(value) else 1)


def usd(micros_value: Optional[int]) -> Optional[float]:
    if micros_value is None:
        return None
    return round(micros_value / MICROS, 4)
