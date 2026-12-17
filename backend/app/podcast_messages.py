"""Podcast error messages (English / French) and the ApiError that sends them with a machine code."""
from typing import Optional

MESSAGES = {
    "not_found": {
        "en": "Not found.",
        "fr": "Introuvable.",
    },
    "forbidden": {
        "en": "This audio link is not valid.",
        "fr": "Ce lien audio n'est pas valide.",
    },
    "link_expired": {
        "en": "This audio link has expired. Open the podcast again to get a new one.",
        "fr": "Ce lien audio a expiré. Rouvrez le podcast pour en obtenir un nouveau.",
    },
    "podcast_in_progress": {
        "en": "You already have a podcast being generated. Wait until it is finished.",
        "fr": "Un de vos podcasts est déjà en cours de création. Attendez qu'il soit terminé.",
    },
    "not_retryable": {
        "en": "This podcast can't be retried.",
        "fr": "Ce podcast ne peut pas être relancé.",
    },
    "confirmation_required": {
        "en": "The last provider request may have been billed even though no audio came back. "
              "Retrying sends it again and may be billed again: please confirm.",
        "fr": "La dernière requête au fournisseur a peut-être été facturée sans que l'audio soit revenu. "
              "Relancer la renvoie et peut être facturé à nouveau : merci de confirmer.",
    },
    "podcast_busy": {
        "en": "This podcast is being generated. Wait until it is finished to delete it.",
        "fr": "Ce podcast est en cours de création. Attendez la fin pour le supprimer.",
    },
    "audio_not_ready": {
        "en": "The audio is not ready yet.",
        "fr": "L'audio n'est pas encore prêt.",
    },
    "script_not_ready": {
        "en": "The script is not ready yet.",
        "fr": "Le script n'est pas encore prêt.",
    },
    "budget_exhausted": {
        "en": "The shared podcast budget for this month can't cover this podcast "
              "(estimated max ${needed}, ${remaining} left). Try a shorter podcast or wait until next month.",
        "fr": "Le budget podcast partagé de ce mois ne couvre pas ce podcast "
              "(maximum estimé {needed} $, il reste {remaining} $). Essayez plus court ou attendez le mois prochain.",
    },
    "missing_sources": {
        "en": "Some selected videos have no saved analysis or transcript yet: analyse them first or unselect them.",
        "fr": "Certaines vidéos choisies n'ont pas encore d'analyse ni de transcription : analysez-les "
              "d'abord ou décochez-les.",
    },
    "not_in_project": {
        "en": "Some selected videos are not in this project.",
        "fr": "Certaines vidéos choisies ne sont pas dans ce projet.",
    },
    "daily_limit": {
        "en": "Daily limit of {limit} new podcasts reached. Try again tomorrow.",
        "fr": "Limite quotidienne de {limit} nouveaux podcasts atteinte. Réessayez demain.",
    },
    "provider_not_configured": {
        "en": "{provider} is not set up on the server yet (missing API key).",
        "fr": "{provider} n'est pas encore configuré sur le serveur (clé API manquante).",
    },
    "storage_not_configured": {
        "en": "Podcast storage is not set up on the server yet.",
        "fr": "Le stockage des podcasts n'est pas encore configuré sur le serveur.",
    },
    "pricing_unknown": {
        "en": "The price of model {model} is unknown, so the cost can't be estimated safely. "
              "An admin must set its price.",
        "fr": "Le prix du modèle {model} est inconnu : impossible d'estimer le coût en sécurité. "
              "Un admin doit renseigner son prix.",
    },
    "queue_full": {
        "en": "Too many podcasts are waiting. Try again in a few minutes.",
        "fr": "Trop de podcasts sont en attente. Réessayez dans quelques minutes.",
    },
    # Errors of a running job (podcast.error)
    "provider_unavailable": {
        "en": "{provider} is temporarily unavailable. Try again later.",
        "fr": "{provider} est temporairement indisponible. Réessayez plus tard.",
    },
    "provider_timeout": {
        "en": "{provider} did not answer in time. The request may have been billed.",
        "fr": "{provider} n'a pas répondu à temps. La requête a peut-être été facturée.",
    },
    "provider_rate_limited": {
        "en": "{provider} rate limit or quota reached. Try again in a few minutes.",
        "fr": "Limite ou quota de {provider} atteint. Réessayez dans quelques minutes.",
    },
    "provider_rejected": {
        "en": "{provider} refused the request (API key, credit or settings). An admin must check it.",
        "fr": "{provider} a refusé la requête (clé API, crédit ou réglages). Un admin doit vérifier.",
    },
    "script_failed": {
        "en": "The podcast script could not be written. Try again.",
        "fr": "Le script du podcast n'a pas pu être écrit. Réessayez.",
    },
    "storage_failed": {
        "en": "The audio could not be saved. Try again.",
        "fr": "L'audio n'a pas pu être enregistré. Réessayez.",
    },
    "interrupted": {
        "en": "The server restarted while this podcast was being made. Retry to continue where it stopped.",
        "fr": "Le serveur a redémarré pendant la création. Relancez pour reprendre où il s'est arrêté.",
    },
    "internal_error": {
        "en": "Something went wrong while making this podcast. Try again.",
        "fr": "Un problème est survenu pendant la création du podcast. Réessayez.",
    },
    "invalid_voice": {
        "en": "{provider} doesn't know this voice id: {voice_id}.",
        "fr": "{provider} ne connaît pas cet identifiant de voix : {voice_id}.",
    },
    "voice_unverified": {
        "en": "Saved, but {provider} could not be reached to check the voice id.",
        "fr": "Enregistré, mais {provider} n'a pas pu être joint pour vérifier l'identifiant de voix.",
    },
    "thin_sources": {
        "en": "The selected videos give about {source_words} words of material for a script of about "
              "{target_words} words. Nothing is invented, so the episode will probably be shorter than requested.",
        "fr": "Les vidéos choisies fournissent environ {source_words} mots de matière pour un script d'environ "
              "{target_words} mots. Rien n'est inventé : l'épisode sera probablement plus court que demandé.",
    },
    "length_short": {
        "en": "Shorter than requested ({percent} % of the target): {reasons}.",
        "fr": "Plus court que demandé ({percent} % de la cible) : {reasons}.",
    },
    "length_long": {
        "en": "Longer than requested ({percent} % of the target): {reasons}.",
        "fr": "Plus long que demandé ({percent} % de la cible) : {reasons}.",
    },
    "reason_script_short": {
        "en": "the script has fewer words than planned",
        "fr": "le script contient moins de mots que prévu",
    },
    "reason_fast_speech": {
        "en": "the voice spoke faster than planned",
        "fr": "la voix a parlé plus vite que prévu",
    },
    "reason_slow_speech": {
        "en": "the voice spoke more slowly than planned",
        "fr": "la voix a parlé plus lentement que prévu",
    },
    "reason_thin_sources": {
        "en": "the sources were too short to reach this length without inventing",
        "fr": "les sources étaient trop courtes pour atteindre cette durée sans inventer",
    },
    "reason_unknown": {
        "en": "no single cause identified",
        "fr": "aucune cause unique identifiée",
    },
    "budget_note": {
        "en": "App estimates at list prices, not an invoice. Set budget alerts with Google and Fish Audio too.",
        "fr": "Estimations de l'app aux prix publics, pas une facture. Réglez aussi des alertes budget "
              "chez Google et Fish Audio.",
    },
}

PROVIDER_NAMES = {"google": "Google Gemini", "fish": "Fish Audio"}


def message(code: str, language: Optional[str] = "en", **params) -> str:
    texts = MESSAGES.get(code) or MESSAGES["internal_error"]
    text = texts.get(language or "en") or texts["en"]
    if "provider" in params:
        params["provider"] = PROVIDER_NAMES.get(params["provider"], params["provider"])
    try:
        return text.format(**params)
    except (KeyError, IndexError):
        return text


class ApiError(Exception):
    """An error sent as {"detail": localized message, "code": code, ...extra} with this HTTP status."""

    def __init__(self, status_code: int, code: str, language: Optional[str] = "en", params: Optional[dict] = None,
                 **extra):
        super().__init__(code)
        self.status_code = status_code
        self.code = code
        self.detail = message(code, language, **(params or {}))
        self.extra = extra

    def body(self) -> dict:
        return {"detail": self.detail, "code": self.code, **self.extra}


class JobError(Exception):
    """A failure while making a podcast. `uncertain`: the provider may have done (and billed) the work
    even though no answer came back, so a retry may be billed again."""

    def __init__(self, code: str, uncertain: bool = False):
        super().__init__(code)
        self.code = code
        self.uncertain = uncertain
