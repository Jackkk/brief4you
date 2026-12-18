from typing import Optional


class AnalysisError(Exception):
    """A problem during the video analysis. The message is shown to the user as-is.

    `code` (optional) is a machine-readable reason used by the chapters API, e.g. "no_captions",
    "provider_unavailable", "provider_timeout", "provider_rate_limited", "provider_rejected",
    "provider_not_configured".
    """

    def __init__(self, message: str, code: Optional[str] = None):
        super().__init__(message)
        self.code = code
