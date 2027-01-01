"""First-run libraries and native logins for the three offline library servers."""
import hashlib
from urllib.parse import parse_qs, urlencode, urlsplit
from uuid import uuid4

from common import request, secret

JELLYFIN = "jellyfin"
ABS = "audiobookshelf"
KAVITA = "kavita"


def api(app, method, path, data=None, headers=None):
    status, body, _ = request(app, method, path, data, headers)
    if not 200 <= status < 300:
        raise RuntimeError(f"{app} {method} {path.split('?')[0]} returned {status}")
    return body


def login(app, name, device="arbor-provision"):
    password = secret(app + ("-admin" if name == "arbor" else "-" + name))
    credentials = {"username": name, "password": password}
    if app == JELLYFIN:
        auth = f'MediaBrowser Client="Arbor", Device="Browser", DeviceId="{device}", Version="1"'
        return api(app, "POST", "/Users/AuthenticateByName",
                   {"Username": name, "Pw": password}, {"Authorization": auth})
    if app == ABS:
        return api(app, "POST", "/login", credentials, {"X-Return-Tokens": "true"})["user"]
    return api(app, "POST", "/api/account/login", credentials)


def management(app):
    user = login(app, "arbor")
    if app == JELLYFIN:
        headers = {"Authorization": 'MediaBrowser Token="' + user["AccessToken"] + '"'}
    else:
        token = user["accessToken" if app == ABS else "token"]
        headers = {"Authorization": "Bearer " + token}

    def call(path, data=None, method=None):
        return api(app, method or ("GET" if data is None else "POST"), path, data, headers)

    return call


def provision_jellyfin():
    if not api(JELLYFIN, "GET", "/System/Info/Public")["StartupWizardCompleted"]:
        api(JELLYFIN, "POST", "/Startup/Configuration", {
            "ServerName": "Arbor", "UICulture": "en-US",
            "MetadataCountryCode": "US", "PreferredMetadataLanguage": "en",
        })
        # GET creates the initial local administrator in the pinned server.
        api(JELLYFIN, "GET", "/Startup/User")
        api(JELLYFIN, "POST", "/Startup/User", {
            "Name": "arbor", "Password": secret("jellyfin-admin"),
        })
        api(JELLYFIN, "POST", "/Startup/Complete")
    call = management(JELLYFIN)
    folders = call("/Library/VirtualFolders")
    for name, directory, kind in (("Movies", "movies", "movies"),
                                  ("TV", "tv", "tvshows"), ("Music", "music", "music")):
        path = "/data/library/" + directory
        if not any(path in folder["Locations"] for folder in folders):
            params = urlencode({"name": name, "collectionType": kind, "paths": path,
                                "refreshLibrary": "false"})
            call("/Library/VirtualFolders?" + params, {})


def provision_abs():
    if not api(ABS, "GET", "/status")["isInit"]:
        api(ABS, "POST", "/init", {"newRoot": {
            "username": "arbor", "password": secret("audiobookshelf-admin"),
        }})
    call = management(ABS)
    libraries = call("/api/libraries")["libraries"]
    for name, kind in (("Audiobooks", "book"), ("Podcasts", "podcast")):
        path = "/" + name.lower()
        if not any(path in (f.get("fullPath"), f.get("path"))
                   for lib in libraries for f in lib["folders"]):
            call("/api/libraries", {"name": name, "mediaType": kind,
                                    "folders": [{"fullPath": path}]})


def provision_kavita():
    if api(KAVITA, "GET", "/api/admin/exists") is False:
        api(KAVITA, "POST", "/api/account/register", {
            "username": "arbor", "email": "arbor@example.invalid",
            "password": secret("kavita-admin"),
        })
    call = management(KAVITA)
    if not any("/books" in lib["folders"] for lib in call("/api/library/libraries")):
        # Kavita Book library, ePub and PDF. Keep provider matching offline.
        call("/api/library/create", {
            "name": "Books", "type": 2, "folders": ["/books"], "fileGroupTypes": [2, 3],
            "metadataProvider": 2, "allowMetadataMatching": False, "excludePatterns": [],
            "includeInSearch": True, "includeInDashboard": True, "includeInRecommended": True,
        })


def provision():
    provision_jellyfin()
    provision_abs()
    provision_kavita()


def jellyfin(call, name, admin, device):
    if not any(user["Name"] == name for user in call("/Users")):
        call("/Users/New", {"Name": name, "Password": secret("jellyfin-" + name)})
    # Authenticate before changing roles. Never promote a name collision.
    result = login(JELLYFIN, name, device)
    user = result["User"]
    if user["Policy"]["IsAdministrator"] != admin:
        call(f'/Users/{user["Id"]}/Policy', {
            **user["Policy"], "IsAdministrator": admin,
            "EnableRemoteControlOfOtherUsers": admin, "EnableContentDeletion": admin,
        })
    return {"Id": result["ServerId"], "UserId": user["Id"], "AccessToken": result["AccessToken"]}


def audiobookshelf(call, name, admin):
    role = "admin" if admin else "user"
    if not any(user["username"] == name for user in call("/api/users")["users"]):
        call("/api/users", {"username": name, "password": secret("audiobookshelf-" + name),
                            "type": role, "isActive": True})
    user = login(ABS, name)
    if user["type"] != role:
        # Changing the account type alone leaves the old type's grants in place.
        call("/api/users/" + user["id"], {
            "type": role,
            "permissions": {"update": admin, "upload": admin, "createEreader": admin,
                            "accessExplicitContent": admin},
        }, "PATCH")
        user = login(ABS, name)
        if user["type"] != role:
            raise RuntimeError("Audiobookshelf role update failed")
    # The broker turns these into HttpOnly same-origin cookies.
    return {"id": user["id"], "_access_cookie": user["accessToken"],
            "_refresh_cookie": user["refreshToken"]}


def kavita(call, name, admin):
    email = name + "@example.invalid"
    roles = ["Admin", "Login"] if admin else ["Login", "Bookmark", "Download"]
    members = call("/api/users?includePending=true")
    member = next((m for m in members if m["username"] == name or m["email"] == email), None)
    if not member or member["isPending"]:
        if member:
            link = call(f'/api/account/invite-url?userId={member["id"]}&withBaseUrl=true')
        else:
            link = call("/api/account/invite", {
                "email": email, "roles": roles,
                "libraries": [lib["id"] for lib in call("/api/library/libraries")],
                "ageRestriction": {"ageRating": -1, "includeUnknowns": True},
            })["emailLink"]
        # Use only the local invitation token. Never navigate to a returned URL.
        token = parse_qs(urlsplit(link).query)["token"][0]
        call("/api/account/confirm-email", {
            "token": token, "email": email, "username": name,
            "password": secret("kavita-" + name),
        })
    user = login(KAVITA, name)
    if ("Admin" in user["roles"]) != admin:
        call("/api/account/update", {
            "userId": user["id"], "username": name, "email": email, "roles": roles,
            "libraries": [lib["id"] for lib in call("/api/library/libraries")],
            "ageRestriction": user["ageRestriction"], "identityProvider": user["identityProvider"],
        })
        user = login(KAVITA, name)
        if ("Admin" in user["roles"]) != admin:
            raise RuntimeError("Kavita role update failed")
    user.pop("authKeys", None)
    return {"user": user}


def session(app, subject, username, admin, device=""):
    if app not in (JELLYFIN, ABS, KAVITA) or not subject:
        raise ValueError("invalid library identity")
    # A rename or reuse of an Authentik username must never transfer a library.
    name = "arbor" + hashlib.sha256(subject.encode()).hexdigest()[:24]
    call = management(app)
    if app == JELLYFIN:
        return jellyfin(call, name, admin, device or str(uuid4()))
    if app == ABS:
        return audiobookshelf(call, name, admin)
    return kavita(call, name, admin)
