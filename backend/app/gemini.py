"""Ask Gemini to answer every enabled prompt about a transcript, in a single call."""
import json
from dataclasses import dataclass
from typing import List, Optional, Tuple

import httpx
from google import genai
from google.genai import errors, types

from .config import get_gemini_api_key, get_gemini_model
from .errors import AnalysisError

TIMEOUT_SECONDS = 60

SYSTEM_INSTRUCTION = (
    "You analyse the transcript of a YouTube video. "
    "Complete each numbered task using only the transcript. "
    "Write every answer in the output language given in the request, even if the video uses another language. "
    "Format answers in Markdown: short paragraphs or bullet lists, no headings, no preamble. Be concise."
)

# Structured output: {"sections": [{"prompt_id": 1, "content": "..."}, ...]}
RESPONSE_SCHEMA = {
    "type": "object",
    "properties": {
        "sections": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "prompt_id": {"type": "integer"},
                    "content": {"type": "string"},
                },
                "required": ["prompt_id", "content"],
            },
        }
    },
    "required": ["sections"],
}


@dataclass
class PromptSpec:
    id: int
    title: str
    instruction: str


LANGUAGE_NAMES = {"en": "English", "fr": "French"}


def build_request(transcript: str, video_title: Optional[str], prompts: List[PromptSpec], language: str = "en") -> str:
    tasks = "\n".join(f"- prompt_id {p.id} ({p.title}): {p.instruction}" for p in prompts)
    return (
        f"Output language: {LANGUAGE_NAMES.get(language, language)}\n"
        f"Video title: {video_title or 'unknown'}\n\n"
        f"Tasks (return exactly one section per prompt_id):\n{tasks}\n\n"
        f"Transcript:\n\"\"\"\n{transcript}\n\"\"\""
    )


def _api_error_message(exc: errors.APIError) -> str:
    code = exc.code
    text = str(exc)
    if (code == 400 and "API key" in text) or code in (401, 403):
        return "Google Gemini rejected the API key. Check GEMINI_API_KEY in Render → Environment."
    if code == 404:
        return f"Gemini model '{get_gemini_model()}' was not found. Check GEMINI_MODEL in Render → Environment."
    if code == 429:
        return "Google Gemini quota or rate limit reached. Wait a minute and try again."
    if code and code >= 500:
        return f"Google Gemini is temporarily unavailable (HTTP {code}). Try again in a minute."
    return f"Google Gemini error (HTTP {code}): {getattr(exc, 'message', None) or text}"


def call_gemini(request: str, system_instruction: str = SYSTEM_INSTRUCTION, schema: Optional[dict] = None) -> str:
    """Send the request and return the raw JSON text. Kept separate so tests can replace it."""
    client = genai.Client(
        api_key=get_gemini_api_key(),
        http_options=types.HttpOptions(
            timeout=TIMEOUT_SECONDS * 1000,  # milliseconds
            retry_options=types.HttpRetryOptions(attempts=1),  # fail fast: the user can press Re-analyze
        ),
    )
    response = client.models.generate_content(
        model=get_gemini_model(),
        contents=request,
        config=types.GenerateContentConfig(
            system_instruction=system_instruction,
            response_mime_type="application/json",
            response_json_schema=schema or RESPONSE_SCHEMA,
            temperature=0.3,
        ),
    )
    return response.text or ""


def _ask(request: str, **options) -> str:
    """call_gemini with clear error messages. Raises AnalysisError."""
    if not get_gemini_api_key():
        raise AnalysisError("GEMINI_API_KEY is not set on the server (Render → Environment).")
    try:
        return call_gemini(request, **options)
    except errors.APIError as exc:
        raise AnalysisError(_api_error_message(exc)) from None
    except httpx.TimeoutException:
        raise AnalysisError(f"Google Gemini did not answer within {TIMEOUT_SECONDS} s. Try again.") from None
    except httpx.HTTPError as exc:
        raise AnalysisError(f"Could not reach Google Gemini ({type(exc).__name__}).") from None


def generate_sections(
    transcript: str, video_title: Optional[str], prompts: List[PromptSpec], language: str = "en"
) -> List[dict]:
    """Return [{"prompt_id", "title", "content"}] in the order of `prompts`. Raises AnalysisError."""
    raw = _ask(build_request(transcript, video_title, prompts, language))

    try:
        items = json.loads(raw)["sections"]
        answers = {int(item["prompt_id"]): str(item["content"]).strip() for item in items}
    except (ValueError, KeyError, TypeError):
        raise AnalysisError("Google Gemini returned an unexpected answer. Try Re-analyze.") from None

    # If the ids got mixed up but the count matches, fall back to the order of the answers.
    if not all(p.id in answers for p in prompts) and len(items) == len(prompts):
        answers = {p.id: str(item.get("content", "")).strip() for p, item in zip(prompts, items)}
    missing = [p.title for p in prompts if not answers.get(p.id)]
    if missing:
        raise AnalysisError(f"Google Gemini gave no answer for: {', '.join(missing)}. Try Re-analyze.")
    return [{"prompt_id": p.id, "title": p.title, "content": answers[p.id]} for p in prompts]


# ---------- Project summary: one text combining the saved analyses of a project's videos ----------

PROJECT_SYSTEM_INSTRUCTION = (
    "You combine the AI summaries of several YouTube videos saved in the same project into one overview. "
    "Use only the information given. Start with a short overview paragraph, then the main shared themes "
    "and insights as bullet lists, then points where the videos differ or complement each other (if any), "
    "then a short conclusion. Mention video titles when useful. "
    "Write in the output language given in the request, even if the videos use another language. "
    "Format in Markdown: short paragraphs, bullet lists and bold labels, no headings, no preamble."
)
PROJECT_SCHEMA = {"type": "object", "properties": {"summary": {"type": "string"}}, "required": ["summary"]}
# The videos' analyses sent in one request are capped (about 75k tokens): beyond that each one is shortened.
MAX_PROJECT_INPUT_CHARS = 300_000


@dataclass
class ProjectItem:
    title: str
    text: str  # the video's saved analysis, as Markdown


def build_project_request(project_name: str, items: List[ProjectItem], language: str = "en") -> Tuple[str, bool]:
    """Returns (request, truncated). Every item gets an equal share of the budget when it is too long."""
    share = MAX_PROJECT_INPUT_CHARS // max(len(items), 1)
    truncated = sum(len(item.text) for item in items) > MAX_PROJECT_INPUT_CHARS
    parts = []
    for number, item in enumerate(items, start=1):
        text = item.text
        if truncated and len(text) > share:
            text = text[:share].rstrip() + "\n[…shortened]"
        parts.append(f"## Video {number}: {item.title}\n{text}")
    request = (
        f"Output language: {LANGUAGE_NAMES.get(language, language)}\n"
        f"Project: {project_name}\n"
        f"Number of videos: {len(items)}\n\n" + "\n\n".join(parts)
    )
    return request, truncated


def generate_project_summary(project_name: str, items: List[ProjectItem], language: str = "en") -> Tuple[str, bool]:
    """Returns (Markdown summary, input_truncated). Raises AnalysisError."""
    request, truncated = build_project_request(project_name, items, language)
    raw = _ask(request, system_instruction=PROJECT_SYSTEM_INSTRUCTION, schema=PROJECT_SCHEMA)
    try:
        summary = str(json.loads(raw)["summary"]).strip()
    except (ValueError, KeyError, TypeError):
        summary = ""
    if not summary:
        raise AnalysisError("Google Gemini returned an unexpected answer. Try again.")
    return summary, truncated
