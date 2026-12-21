"""Follow Omarchy's language setting, falling back to the session locale."""
import os
from pathlib import Path


def language():
    config = Path(os.getenv("XDG_CONFIG_HOME") or Path.home() / ".config")
    path = Path(os.getenv("OMARCHY_LANGUAGE_FILE") or config / "omarchy/language")
    try:
        value = path.read_text(encoding="utf-8").strip()
    except (OSError, UnicodeError):
        value = ""
    if not value:
        value = os.getenv("LC_ALL") or os.getenv("LC_MESSAGES") or os.getenv("LANG", "en")
    return "ru" if value.lower().replace("-", "_").split(".")[0].split("_")[0] == "ru" else "en"


LANGUAGE = language()


def tr(en, ru):
    return ru if LANGUAGE == "ru" else en
