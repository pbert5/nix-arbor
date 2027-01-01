"""Test-only OAuth fixture for the embedded outpost. Never print the bearer token."""
import json
from base64 import urlsafe_b64decode
from datetime import timedelta
from os import environ
from urllib.parse import parse_qs, urlsplit
from uuid import uuid4

import requests
from django.test import Client
from django.utils.timezone import now
from authentik.core.models import User, AuthenticatedSession
from authentik.providers.oauth2.id_token import hash_session_key
from authentik.providers.oauth2.models import AuthorizationCode
from authentik.providers.proxy.models import ProxyProvider


def test_outpost():
    host = "arbor.home.arpa"
    server = "http://" + environ["LAB"] + "-server:9000/outpost.goauthentik.io/"
    headers = {"Host": host, "X-Forwarded-Host": host, "X-Forwarded-Proto": "https",
               "X-Original-URL": "https://" + host + "/"}

    def visit(path, params=None):
        response = requests.get(server + path, params=params, headers=headers,
                                allow_redirects=False, timeout=10)
        # Keep the HTTPS cookies within the synthetic browser on the isolated network.
        headers["Cookie"] = "; ".join(f"{k}={v}" for k, v in response.cookies.items())
        return response

    start = visit("start")
    assert start.status_code == 302
    params = parse_qs(urlsplit(start.headers["Location"]).query)
    user = User.objects.get(username="akadmin")
    browser = Client()
    browser.force_login(user)
    login, _ = AuthenticatedSession.objects.get_or_create(user=user, session_id=browser.session.session_key)
    provider = ProxyProvider.objects.get(name="arbor-home", client_id=params["client_id"][0])
    code = AuthorizationCode.objects.create(
        user=user, provider=provider, auth_time=now(), code=uuid4().hex,
        expires=now() + timedelta(minutes=1), scope=params["scope"][0].split(),
        session=login, nonce=params.get("nonce", [None])[0])
    assert visit("callback", {"code": code.code, "state": params["state"][0]}).status_code == 302
    auth = visit("auth/nginx")
    assert auth.status_code == 200
    token = auth.headers["X-Authentik-Jwt"]
    data = json.loads(urlsafe_b64decode(token.split(".")[1] + "=="))
    assert auth.headers["X-Authentik-Uid"] == data["sub"] == user.uid
    assert data["sid"] == hash_session_key(login.session_id)
    assert "authentik Admins" in auth.headers["X-Authentik-Groups"].split("|")
    print("OUTPOST=" + json.dumps(dict(
        username=auth.headers["X-Authentik-Username"], uid=data["sub"], sid=data["sid"])))


test_outpost()
