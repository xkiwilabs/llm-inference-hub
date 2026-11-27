"""Deprecation headers for the retired small/large model names. Pure stdlib, so it can be unit-tested without LiteLLM.

legacy-aliases.json (written by scripts/render-config.sh) looks like:
    {"sunset": "2027-02-27", "aliases": {"small": "gemma-4-12b", "large": "gemma-4-26b-a4b"}}
"""
import json
from datetime import datetime, timezone

# RFC 9745: the names were deprecated as of 2026-11-27 00:00:00 UTC.
DEPRECATED_SINCE = "@1795737600"

EMPTY = {"sunset": "", "aliases": {}}


def load_aliases(path: str) -> dict:
    try:
        with open(path) as f:
            data = json.load(f)
        if isinstance(data.get("sunset"), str) and isinstance(data.get("aliases"), dict):
            return data
    except (OSError, ValueError, AttributeError):
        pass
    return dict(EMPTY)


def legacy_alias(requested, aliases: dict):
    """The retired name the client asked for, or None. Exact, case-sensitive match on small/large."""
    if requested in ("small", "large") and requested in aliases.get("aliases", {}):
        return requested
    return None


def deprecation_headers(alias: str, target: str, sunset: str) -> dict:
    day = datetime.strptime(sunset, "%Y-%m-%d").replace(tzinfo=timezone.utc)
    return {
        "Deprecation": DEPRECATED_SINCE,
        "Sunset": day.strftime("%a, %d %b %Y %H:%M:%S GMT"),  # RFC 8594 / RFC 7231 HTTP-date
        "X-Hub-Deprecation": f'model "{alias}" is retired on {sunset}; use "{target}"',
    }


def headers_for_request(requested, aliases: dict) -> dict:
    alias = legacy_alias(requested, aliases)
    if not alias or not aliases.get("sunset"):
        return {}
    return deprecation_headers(alias, aliases["aliases"][alias], aliases["sunset"])
