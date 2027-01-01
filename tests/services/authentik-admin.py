"""Exercise the deployed identities and native APIs inside the disposable worker."""
from os import urandom
from django.conf import settings as django_settings
from authentik.core.models import UserSwitchingSession
from authentik.core.user_switching import activate_session
from authentik.root.middleware import SessionMiddleware
from authentik.providers.oauth2.id_token import hash_session_key
from authentik.stages.authenticator_webauthn.tests.credentials import SoftwareCredential
from webauthn.helpers.cose import COSEAlgorithmIdentifier
from webauthn.helpers.exceptions import WebAuthnException


def test_web_admins():
    admins = Group.objects.get(name="authentik Admins")
    ash = User.objects.get(username="ash")
    emergency = User.objects.get(username="akadmin")
    assert not ash.is_superuser and not pinned_web_admin(ash)
    ash.groups.add(admins)  # Pre-existing personal administrator on an upgrade.
    bootstrap()
    bootstrap()
    gates = list(Application.objects.filter(slug__startswith="arbor-"))
    expected = {"arbor-home", "arbor-r640-0"}
    for batch in ("ARBOR_WEB_APPS", "ARBOR_MEDIA_APPS"):
        expected.update("arbor-" + name for name in json.loads(environ.get(batch, "{}")))
    assert {gate.slug for gate in gates} == expected
    origin = "https://auth.arbor.home.arpa"
    req = RequestFactory().get("/", secure=True, HTTP_HOST="auth.arbor.home.arpa")
    req.brand = Brand.objects.get()
    req.session = {}
    req._messages = FallbackStorage(req)

    def native(user, expected):
        req.user = user
        for slug in ("grafana", "romm"):
            app = Application.objects.get(slug=slug)
            engine = PolicyEngine(app, user, req)
            engine.use_cache = False
            assert engine.build().passing == expected
            provider = OAuth2Provider.objects.get(pk=app.provider_id)
            token = AccessToken(provider=provider, user=user, auth_time=now())
            token.scope = ["openid", "profile", "email"]
            token.id_token = IDToken.new(provider, token, req)
            view = UserInfoView()
            view.request = req
            view.token = token
            for result in [token.id_token.to_dict(), json.loads(view.get(req).content)]:
                assert result.get("arbor_web_admin", False) == (slug == "grafana" and expected)
                assert result["email_verified"] == expected

    for user in (ash, emergency):
        user = User.objects.get(pk=user.pk)
        assert user.is_superuser and pinned_web_admin(user)
        for app in gates:
            assert PolicyEngine(app, user).build().passing
        native(user, False)
        user.email = user.username + "@example.invalid"
        user.save(update_fields=["email"])
        account("verify-email", user.username)
        native(user, True)
        account("revoke-email", user.username)
        native(user, False)
    print("PASS ash and akadmin all gateways, verified native sign-in, Grafana role and revocation")

    def asserted(data):
        try:
            return check_admin(data)
        except (WebAuthnException, User.DoesNotExist, WebAuthnDevice.DoesNotExist):
            return False

    def session_for(user):
        browser = Client()
        browser.force_login(user)
        session, _ = AuthenticatedSession.objects.get_or_create(
            user=user, session_id=browser.session.session_key)
        return session, dict(username=user.username, uid=user.uid, sid=hash_session_key(session.session_id))

    session, data = session_for(ash)
    other, admin_data = session_for(emergency)
    assert asserted(data) and asserted(admin_data)
    with transaction.atomic():
        switching = UserSwitchingSession.objects.create(token=token_urlsafe(24))
        activate_session(session.session_id, switching.token)
        assert asserted(data)
        activate_session(other.session_id, switching.token)
        assert not asserted(data) and asserted(admin_data)
        transaction.set_rollback(True)
    with transaction.atomic():
        session.session.expires = now() - timedelta(seconds=1)
        session.session.save(update_fields=["expires"])
        assert not asserted(data)
        transaction.set_rollback(True)
    assert not asserted({**data, "uid": emergency.uid})
    assert not asserted({**data, "sid": admin_data["sid"]})
    assert not asserted({**data, "username": "ASH"})
    assert not asserted({**data, "challenge": "invalid"})
    assert not asserted({**data, "assertion": {}})
    ash.groups.remove(admins)
    bootstrap()
    assert not asserted(data)
    ash.groups.add(admins)
    home = Group.objects.get(name="arbor-homepage")
    ash.groups.remove(home)
    assert not asserted(data)
    bootstrap()
    assert ash.groups.filter(pk=home.pk).exists()
    assert asserted(data)
    print("PASS switched or expired session, wrong account and incomplete proof denied, grants stay revoked")

    def enroll(owner):
        key = SoftwareCredential("auth.arbor.home.arpa", origin, COSEAlgorithmIdentifier.EDDSA)
        browser = Client(HTTP_HOST=key.rp_id)
        browser.force_login(owner)
        # force_login writes Django's raw test cookie. This worker runs the
        # production middleware, which requires its own signed cookie.
        browser.cookies[django_settings.SESSION_COOKIE_NAME] = SessionMiddleware.encode_session(
            browser.session.session_key, owner)
        path = reverse("authentik_api:flow-executor",
                       kwargs={"flow_slug": "default-authenticator-webauthn-setup"})
        options = browser.get(path, secure=True).json()["registration"]
        assert options["authenticatorSelection"]["userVerification"] == "required"
        assert options["authenticatorSelection"]["residentKey"] == "required"
        registration = key.registration_response(base64url_to_bytes(options["challenge"]))
        response = browser.post(path, {"response": registration}, secure=True,
                                content_type="application/json")
        assert response.status_code == 200
        device = WebAuthnDevice.objects.get(
            user=owner, confirmed=True, rp_id=key.rp_id, credential_id=bytes_to_base64url(key.credential_id))
        return key, device

    def approve(key):
        challenge = urandom(32)
        return dict(challenge=bytes_to_base64url(challenge), assertion=key.assertion_response(challenge))

    first, lost = enroll(ash)
    second, backup = enroll(ash)
    assert lost.pk != backup.pk
    proof = approve(first)
    assert not asserted({**admin_data, **proof})
    assert not asserted({**data, **proof, "challenge": bytes_to_base64url(urandom(32))})
    assert asserted({**data, **proof})
    assert not asserted({**data, **proof})

    # Authentik 2026.11.1's browser decodes the registration UID twice.
    # WebAuthn then returns that handle base64url-encoded on the wire.
    # The software authenticator normally omits this field.
    for owner, session_data, key, wrong_owner in (
        (ash, data, first, emergency), (emergency, admin_data, enroll(emergency)[0], ash)
    ):
        for encode in (lambda uid: uid, lambda uid: bytes_to_base64url(uid.encode("ascii"))):
            proof = approve(key)
            response = proof["assertion"]["response"]
            response["userHandle"] = encode(wrong_owner.uid)
            assert not asserted({**session_data, **proof})
            response["userHandle"] = encode(owner.uid)
            assert asserted({**session_data, **proof})
            assert not asserted({**session_data, **proof})
    print("PASS ash and akadmin accept their browser and ASCII handles and reject swapped handles and replay")

    first.origin = "https://arbor.home.arpa"
    assert not asserted({**data, **approve(first)})
    first.origin = origin
    api = admin_client()
    path = reverse("authentik_api:admin-webauthndevice-detail", kwargs={"pk": lost.pk})
    assert api.get(path).status_code == 200
    assert api.patch(path, {"name": "Lost"}, format="json").status_code == 200
    assert api.delete(path).status_code == 204
    assert not asserted({**data, **approve(first)})
    assert asserted({**data, **approve(second)})
    assert AuthenticatedSession.objects.filter(user=ash).exists()
    api.force_authenticate(user=User.objects.get(pk=ash.pk))
    path = reverse("authentik_api:authenticatedsession-detail", kwargs={"uuid": session.uuid})
    assert api.delete(path).status_code == 204
    assert not asserted(data) and asserted(admin_data)
    print("PASS same-user passkey, challenge, counter, origin, removal, backup and session revocation")

    ash.username = "former-ash"
    ash.save(update_fields=["username"])
    impostor = User.objects.create_user(username="ash", name="Replacement")
    _, reused = session_for(impostor)
    assert not asserted(reused)
    impostor.groups.add(admins, home)
    assert not asserted(reused)
    try:
        bootstrap()
    except RuntimeError as error:
        assert "changed Arbor administrator identity" in str(error)
    else:
        raise AssertionError("Reassigned an existing administrator pin")
    emergency.is_active = False
    emergency.save(update_fields=["is_active"])
    assert not asserted(admin_data)
    print("PASS UID replacement and deactivation denied")


with transaction.atomic():
    test_web_admins()
    transaction.set_rollback(True)
