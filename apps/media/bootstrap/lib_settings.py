"""Server-wide display and playback preferences for the local media libraries."""

import libraries
import requests_stack

SCHEMA = {
    "jellyfin": {
        "EnableFolderView": bool,
        "EnableGroupingMoviesIntoCollections": bool,
        "EnableGroupingShowsIntoCollections": bool,
        "DisplaySpecialsWithinSeasons": bool,
        "MinResumeDurationSeconds": range(0, 86401),
    },
    "kavita": {
        "coverImageSize": range(1, 5),  # Default, medium, large, extra large
        "pdfRenderResolution": range(1, 4),  # Default, high, ultra
    },
    "audiobookshelf": {
        "homeBookshelfView": range(2),  # Standard or detail
        "bookshelfView": range(2),
        "sortingIgnorePrefix": bool,
    },
    "seerr": {
        "hideAvailable": bool,
        "hideBlocklisted": bool,
        "hideRequested": bool,
    },
}


def _settings(app):
    """Read fresh native state and bind the corresponding update to the same session."""
    if app == "seerr":
        cookie = requests_stack._owner()
        current, _ = requests_stack._seerr("GET", "/settings/main", cookie=cookie)
        return current, lambda diff: requests_stack._seerr("POST", "/settings/main", diff, cookie)

    call = libraries.management(app)
    if app == "audiobookshelf":
        # The authorize response includes server settings. GET /api/settings does not.
        current = call("/api/authorize", {})["serverSettings"]
        return current, lambda diff: call("/api/settings", diff, "PATCH")

    # Jellyfin and Kavita accept full documents. Preserve unmanaged fields in
    # memory for the native POST only, never in the exported preferences.
    path = {"jellyfin": "/System/Configuration", "kavita": "/api/settings"}[app]
    current = call(path)
    return current, lambda diff: call(path, {**current, **diff})


def capture():
    result = {}
    for app, fields in SCHEMA.items():
        current, _ = _settings(app)
        result[app] = {key: current[key] for key in fields}
    return result


def apply(desired):
    """Apply the runner's validated preferences only where the live values differ."""
    for app, fields in desired.items():
        current, update = _settings(app)
        diff = {key: fields[key] for key in SCHEMA[app] if current[key] != fields[key]}
        if diff:
            update(diff)
