"""Exercise fresh and legacy Homelable provider reconciliation in a disposable database."""
from hashlib import sha256
from hmac import compare_digest


def provider_identity(proxy, native):
    return sha256(repr((
        proxy.pk, proxy.client_id, proxy.client_secret, proxy.cookie_secret,
        native.pk, native.client_id, native.client_secret,
    )).encode()).digest()


def check_homelable_commissioning():
    environ["ARBOR_WEB_APPS"] = json.dumps({**json.loads(environ["ARBOR_WEB_APPS"]), "homelable": "homelable"})
    bootstrap()
    proxy = ProxyProvider.objects.get(name="arbor-homelable")
    native = OAuth2Provider.objects.get(client_id="arbor-homelable")
    identity = provider_identity(proxy, native)
    expected = homelable_origin()
    expected_native = redirect("homelable", "/api/v1/auth/oidc/callback")
    assert proxy.external_host == expected
    assert proxy.redirect_uris == _get_callback_url(expected)
    assert native._redirect_uris == [expected_native]

    proxy.external_host = LEGACY_HOMELABLE_ORIGIN
    proxy.redirect_uris = _get_callback_url(LEGACY_HOMELABLE_ORIGIN)
    proxy.save(update_fields=["external_host", "_redirect_uris"])
    native._redirect_uris = [redirect("homelable", "/api/v1/auth/oidc/callback", LEGACY_HOMELABLE_ORIGIN)]
    native.save(update_fields=["_redirect_uris"])

    bootstrap()
    bootstrap()
    proxy.refresh_from_db()
    native.refresh_from_db()
    assert proxy.external_host == expected
    assert proxy.redirect_uris == _get_callback_url(expected)
    assert native._redirect_uris == [expected_native]
    assert compare_digest(identity, provider_identity(proxy, native))
    print("PASS Homelable commissions fresh and migrates legacy providers in place")


check_homelable_commissioning()
