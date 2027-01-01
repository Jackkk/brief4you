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
    "admin_only": {
        "en": "Only an admin can do this.",
        "fr": "Seul un admin peut faire cela.",
    },
    # Chapters
    "not_a_video": {
        "en": "Chapters are only available for YouTube videos.",
        "fr": "Les chapitres ne sont disponibles que pour les vidéos YouTube.",
    },
    "chapters_pending": {
        "en": "Chapters are being prepared…",
        "fr": "Chapitres en cours de préparation…",
    },
    "chapters_daily_limit": {
        "en": "Daily limit of {limit} new chapter lists reached. Try again tomorrow.",
        "fr": "Limite quotidienne de {limit} nouvelles listes de chapitres atteinte. Réessayez demain.",
    },
    "no_captions": {
        "en": "This video has no captions, so chapters can't be made.",
        "fr": "Cette vidéo n'a pas de sous-titres : impossible de créer des chapitres.",
    },
    "video_unavailable": {
        "en": "This video is private, deleted or restricted, so chapters can't be made.",
        "fr": "Cette vidéo est privée, supprimée ou restreinte : impossible de créer des chapitres.",
    },
    "too_short": {
        "en": "This video is too short for chapters.",
        "fr": "Cette vidéo est trop courte pour des chapitres.",
    },
    "chapters_failed": {
        "en": "Something went wrong while making the chapters. Try again.",
        "fr": "Un problème est survenu pendant la création des chapitres. Réessayez.",
    },
    "no_reliable_chapters": {
        "en": "No reliable chapters could be found for this video.",
        "fr": "Aucun chapitre fiable n'a pu être trouvé pour cette vidéo.",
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
        "en": "Some selected sources have no saved analysis, transcript or readable text yet: analyse them first or unselect them.",
        "fr": "Certaines sources choisies n'ont pas encore d'analyse, de transcription ni de texte lisible : "
              "analysez-les d'abord ou décochez-les.",
    },
    "podcast_queue_full": {
        "en": "Your podcast list is full ({max} items). Create a podcast or remove some items first.",
        "fr": "Votre liste pour podcast est pleine ({max} éléments). Créez un podcast ou retirez-en d'abord.",
    },
    "selection_name": {
        "en": "My selection",
        "fr": "Ma sélection",
    },
    "topic_name": {
        "en": "On-the-fly topic",
        "fr": "Sujet libre",
    },
    "not_in_project": {
        "en": "Some selected items are not in this project.",
        "fr": "Certains éléments choisis ne sont pas dans ce projet.",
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
        "en": "The selected sources give about {source_words} words of material for a script of about "
              "{target_words} words. Nothing is invented, so the episode will probably be shorter than requested.",
        "fr": "Les sources choisies fournissent environ {source_words} mots de matière pour un script d'environ "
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

    # ---------- PDF documents ----------
    "url_not_allowed": {
        "en": "This address can't be downloaded: use a public http(s) web address (no private or local server).",
        "fr": "Cette adresse ne peut pas être téléchargée : utilisez une adresse web publique http(s) "
              "(pas de serveur privé ou local).",
    },
    "too_many_redirects": {
        "en": "This address redirects too many times.",
        "fr": "Cette adresse redirige trop de fois.",
    },
    "length_required": {
        "en": "The file size is missing from the upload.",
        "fr": "La taille du fichier manque dans l'envoi.",
    },
    "pdf_too_large": {
        "en": "This PDF is too large (maximum {max_mb} MB).",
        "fr": "Ce PDF est trop volumineux (maximum {max_mb} Mo).",
    },
    "not_pdf": {
        "en": "This file is not a PDF.",
        "fr": "Ce fichier n'est pas un PDF.",
    },
    "url_not_pdf": {
        "en": "This address doesn't lead to a PDF file (it may be a web page). Use the direct link to the PDF.",
        "fr": "Cette adresse ne mène pas à un fichier PDF (c'est peut-être une page web). "
              "Utilisez le lien direct vers le PDF.",
    },
    "pdf_encrypted": {
        "en": "This PDF is password-protected. Remove the password (for example \"Print > Save as PDF\") "
              "and import it again.",
        "fr": "Ce PDF est protégé par un mot de passe. Retirez le mot de passe (par exemple « Imprimer > "
              "Enregistrer en PDF ») puis importez-le à nouveau.",
    },
    "pdf_malformed": {
        "en": "This PDF is damaged or invalid and can't be read.",
        "fr": "Ce PDF est endommagé ou invalide et ne peut pas être lu.",
    },
    "pdf_empty": {
        "en": "This PDF has no pages.",
        "fr": "Ce PDF ne contient aucune page.",
    },
    "pdf_too_complex": {
        "en": "This PDF is too complex to read (it took too long or used too much memory).",
        "fr": "Ce PDF est trop complexe à lire (trop long ou trop de mémoire).",
    },
    "url_requires_login": {
        "en": "This PDF is only available after signing in on its website, so the server can't download it. "
              "Download it yourself and import the file.",
        "fr": "Ce PDF n'est accessible qu'après connexion sur son site : le serveur ne peut pas le télécharger. "
              "Téléchargez-le vous-même puis importez le fichier.",
    },
    "download_failed": {
        "en": "The PDF could not be downloaded from this address (the server refused, did not answer or "
              "the page does not exist).",
        "fr": "Le PDF n'a pas pu être téléchargé depuis cette adresse (le serveur a refusé, n'a pas répondu "
              "ou la page n'existe pas).",
    },
    "doc_storage_not_configured": {
        "en": "File storage is not set up on the server yet, so PDFs can't be imported.",
        "fr": "Le stockage de fichiers n'est pas encore configuré sur le serveur : impossible d'importer des PDF.",
    },
    "doc_storage_failed": {
        "en": "The PDF could not be saved. Nothing was imported; try again.",
        "fr": "Le PDF n'a pas pu être enregistré. Rien n'a été importé ; réessayez.",
    },
    "doc_file_unavailable": {
        "en": "The PDF file can't be read from storage right now. Try again later.",
        "fr": "Le fichier PDF ne peut pas être lu depuis le stockage pour le moment. Réessayez plus tard.",
    },
    "pdf_url_readonly": {
        "en": "The address of an imported PDF can't be changed. Import the new PDF instead.",
        "fr": "L'adresse d'un PDF importé ne peut pas être modifiée. Importez plutôt le nouveau PDF.",
    },
    # Analysis errors of a PDF (shown as analysis_error)
    "pdf_scan_too_long": {
        "en": "This PDF is scanned (no text) and too long to be read page by page ({pages} pages, {mb} MB; "
              "maximum {max_pages} pages and {max_mb} MB). The file is saved: split it, or export a "
              "PDF with selectable text.",
        "fr": "Ce PDF est scanné (sans texte) et trop long pour être lu page par page ({pages} pages, {mb} Mo ; "
              "maximum {max_pages} pages et {max_mb} Mo). Le fichier est conservé : découpez-le, ou exportez "
              "un PDF avec du texte sélectionnable.",
    },
    "pdf_scan_disabled": {
        "en": "This PDF is scanned (no text) and reading scanned pages is turned off on this server. "
              "The file is saved: export a PDF with selectable text.",
        "fr": "Ce PDF est scanné (sans texte) et la lecture des pages scannées est désactivée sur ce serveur. "
              "Le fichier est conservé : exportez un PDF avec du texte sélectionnable.",
    },
}

PROVIDER_NAMES = {"google": "Google Gemini", "fish": "Fish Audio", "transcriptapi": "TranscriptAPI"}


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
                 message_key: Optional[str] = None, **extra):
        super().__init__(code)
        self.status_code = status_code
        self.code = code
        self.detail = message(message_key or code, language, **(params or {}))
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
