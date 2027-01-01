"""Run only in a disposable pinned worker via authentik-mfa.sh."""
from secrets import token_urlsafe
from urllib.parse import urlencode, urlsplit, parse_qs
from base64 import b32decode

from django.test import Client
from django.urls import reverse
from authentik.core.models import AuthenticatedSession
from authentik.policies.engine import PolicyEngine
from authentik.stages.authenticator.oath import totp
from authentik.stages.password.models import PasswordDevice


def request(client, slug, data=None, query=""):
    path = reverse("authentik_api:flow-executor", kwargs={"flow_slug": slug})
    if data is None:
        result = client.get(path + "?" + urlencode({"query": query}), follow=True)
    else:
        result = client.post(path, data, content_type="application/json", follow=True)
    assert result.status_code == 200
    answer = result.json()
    assert answer["component"] != "ak-stage-flow-error"
    return answer


def login(user, password, slug="default-authentication-flow"):
    client = Client()
    assert request(client, slug)["component"] == "ak-stage-identification"
    assert request(client, slug, {"uid_field": user.username})["component"] == "ak-stage-password"
    response = request(client, slug, {"password": password})
    assert not AuthenticatedSession.objects.filter(user=user).exists()
    return client, response


def test_flows():
    user = User.objects.get(username="synthetic")
    password = token_urlsafe(30)
    PasswordDevice.set_password(user, password)
    client, answer = login(user, password)
    slug = "default-authentication-flow"
    assert answer["component"] == "ak-stage-authenticator-validate"
    assert len(answer["configuration_stages"]) == 2
    stage = AuthenticatorTOTPStage.objects.get(name="default-authenticator-totp-setup")
    challenge = request(client, slug, {"selected_stage": str(stage.pk)})
    assert challenge["component"] == "ak-stage-authenticator-totp"
    key = b32decode(parse_qs(urlsplit(challenge["config_url"]).query)["secret"][0])
    assert not AuthenticatedSession.objects.filter(user=user).exists()
    request(client, slug, {"code": f"{totp(key):06d}"})
    assert AuthenticatedSession.objects.filter(user=user).exists()
    user.is_active = False
    user.save()
    assert not AuthenticatedSession.objects.filter(user=user).exists()
    assert client.get("/api/v3/core/users/me/").status_code == 403
    try:
        account("invite", user.username)
    except RuntimeError:
        pass
    else:
        raise AssertionError("Inactive account received a link")
    user.is_active = True
    user.save()
    _, answer = login(user, password)
    assert not answer["configuration_stages"] and answer["device_challenges"]
    link = account("invite", user.username)
    replacement = account("invite", user.username)
    assert link != replacement
    assert FlowToken.objects.filter(user=user).count() == 1
    recovery = "arbor-recovery"
    assert request(Client(), recovery)["component"] == "ak-stage-access-denied"
    query = urlsplit(replacement).query
    challenge = request(Client(), recovery, query=query)
    assert challenge["device_challenges"] and not challenge["configuration_stages"]
    assert not FlowToken.objects.filter(user=user).exists()
    assert request(Client(), recovery, query=query)["component"] == "ak-stage-access-denied"
    assert not AuthenticatedSession.objects.filter(user=user).exists()
    user.email = "synthetic@example.invalid"
    user.save()
    account("verify-email", user.username)
    mapping, _ = read_claims()
    assert mapping.evaluate(user, None)["email_verified"]
    user.email = "changed@example.invalid"
    user.save()
    assert mapping.evaluate(user, None) == {"email_verified": False}
    account("revoke-email", user.username)
    assert account("status", user.username).startswith("active=True password=True passkey=False totp=True")
    print("PASS MFA enrollment, challenge, session revocation, link rotation, replay and claims")


def test_invitation(personal_admin=False):
    def denied(user, action="enroll-admin"):
        try:
            account(action, user.username)
        except RuntimeError:
            return
        raise AssertionError("Unexpected privileged enrollment")

    action = "enroll-admin" if personal_admin else "invite"
    new = User.objects.create_user(username="local-" + action, name="New person",
                                   email=action + "@example.invalid")
    denied(new)
    if personal_admin:
        denied(User.objects.get(username="akadmin"))
        group = Group.objects.create(name="personal-admin", is_superuser=True)
        new.groups.add(group)
        denied(new)
        new.groups.remove(group)
        account("verify-email", new.username)
        new.groups.add(group)
        denied(new, "invite")
        incomplete = TOTPDevice.objects.create(user=new, confirmed=False)
        denied(new)
        incomplete.delete()
        new.is_active = False
        new.save()
        denied(new)
        new.is_active = True
        new.save()
    link = account(action, new.username)
    denied(new)
    client = Client()
    slug = "arbor-recovery"
    challenge = request(client, slug, query=urlsplit(link).query)
    assert len(challenge["configuration_stages"]) == 2
    stage = AuthenticatorTOTPStage.objects.get(name="default-authenticator-totp-setup")
    setup = request(client, slug, {"selected_stage": str(stage.pk)})
    key = b32decode(parse_qs(urlsplit(setup["config_url"]).query)["secret"][0])
    prompt = request(client, slug, {"code": f"{totp(key):06d}"})
    assert prompt["component"] == "ak-stage-prompt"
    password = token_urlsafe(30)
    request(client, slug, {"password": password, "password_repeat": password})
    new.refresh_from_db()
    assert new.check_password(password)
    assert not AuthenticatedSession.objects.filter(user=new).exists()
    _, answer = login(new, password)
    assert answer["device_challenges"] and not answer["configuration_stages"]
    if personal_admin:
        assert new.is_superuser
        denied(new)
        denied(new, "invite")
    print("PASS", action, "enrolls MFA and sets password without a session")


def admin_client():
    from rest_framework.test import APIClient

    admin = APIClient()
    admin.force_authenticate(user=User.objects.get(username="akadmin"))
    return admin


def test_admin_audit():
    from authentik.events.models import Event, EventAction

    actor = User.objects.get(username="akadmin")
    admin = admin_client()
    user = User.objects.create_user(username="session-test", name="Test",
                                    email="session-test@example.invalid")
    group = Group.objects.get(name="arbor-gaming")
    for operation, member in (("add", True), ("remove", False)):
        path = reverse(f"authentik_api:group-{operation}-user", kwargs={"pk": group.pk})
        events = Event.objects.filter(
            action=EventAction.MODEL_UPDATED, user__pk=actor.pk, user__username=actor.username,
            context__model__model_name="group", context__model__pk=group.pk.hex,
            context__http_request__path=path, context__http_request__method="POST")
        before = events.count()
        assert admin.post(path, {"pk": user.pk}, content_type="application/json").status_code == 204
        assert group.users.filter(pk=user.pk).exists() == member
        assert events.count() == before + 1
    print("PASS API membership grant and removal record the administrator, operation and group")

    mapping, _ = read_claims()
    changes = Event.objects.filter(
        action=EventAction.MODEL_UPDATED, user__username="authentik-shell",
        context__model__model_name=mapping._meta.model_name, context__model__pk=mapping.pk.hex)
    for operation, approved in (("verify-email", True), ("revoke-email", False)):
        before = changes.count()
        account(operation, user.username)
        mapping.refresh_from_db()
        assert mapping.evaluate(user, None)["email_verified"] == approved
        assert changes.count() == before + 1
    print("PASS Arbor email approval and revocation record shell updates to the scope mapping")


def test_access():
    grants = {
        "annex": {"arbor-t320-0"},
        "homepage": {"arbor-home", "arbor-r640-0"},
        "warhammer": {"arbor-depot", "arbor-launcher", "arbor-munda"},
        "grafana": {"arbor-grafana", "grafana"},
        "romm": {"arbor-romm", "romm"},
    }
    for name, group in json.loads(environ["ARBOR_MEDIA_APPS"]).items():
        grants.setdefault(group, set()).add("arbor-" + name)
    admin = User.objects.get(username="akadmin")
    assert {"arbor-" + name for name in grants} <= set(admin.groups.values_list("name", flat=True))
    applications = [Application.objects.get(slug=slug)
                    for slug in sorted(set.union(*grants.values()))]

    def check(user, expected):
        if expected & {"romm", "grafana"}:
            user.email = f"{user.username}@example.invalid"
            user.save(update_fields=["email"])
            edit_claim(user, True)
        user = User.objects.get(pk=user.pk)
        allowed = set()
        for app in applications:
            engine = PolicyEngine(app, user)
            # Match PolicyAccessView.user_has_access across a grant change.
            engine.use_cache = False
            if engine.build().passing:
                allowed.add(app.slug)
        assert allowed == expected, (user.username, allowed, expected)

    check(User.objects.get(username="synthetic"), grants["homepage"])
    for name, allowed in grants.items():
        user = User.objects.create_user(username="access-" + name, name="Test")
        group = Group.objects.get(name="arbor-" + name)
        user.groups.add(group)
        check(user, allowed)
        user.groups.remove(group)
        check(user, set())

    for name in ("family", "friends", "gaming", "administrators"):
        cohort = Group.objects.get(name="arbor-" + name)
        user = User.objects.create_user(username="access-" + name, name="Test")
        user.groups.add(cohort)
        check(user, set())
    cohort = Group.objects.get(name="arbor-gaming")
    user = User.objects.get(username="access-gaming")
    group = Group.objects.get(name="arbor-romm")
    cohort.parents.add(group)
    bootstrap()
    check(user, grants["romm"])
    cohort.parents.remove(group)
    check(user, set())
    print("PASS akadmin grants, all Arbor gateways and two OIDC clients, direct and inherited grants and removal")


def test_passkey():
    from hashlib import sha256
    from webauthn.helpers.base64url_to_bytes import base64url_to_bytes
    from webauthn.helpers.bytes_to_base64url import bytes_to_base64url
    from webauthn.helpers.cose import COSEAlgorithmIdentifier
    from authentik.stages.authenticator_webauthn.tests.credentials import SoftwareCredential

    slug = "arbor-passkey"
    flow = Flow.objects.get(slug=slug)
    login_stage = IdentificationStage.objects.get(name="default-authentication-identification")
    assert login_stage.passwordless_flow_id == flow.pk
    # Reconstruct the previous deployment and upgrade twice.
    login_stage.passwordless_flow = None
    login_stage.save()
    FlowStageBinding.objects.create(target=flow, stage=login_stage, order=0)
    FlowStageBinding.objects.create(target=flow, stage=PasswordStage.objects.get(
        name="default-authentication-password"), order=5)
    bootstrap()
    bootstrap()
    assert stages(flow) == ["arbor-passkey-validation", "default-authentication-login"]
    initial = request(Client(), "default-authentication-flow")
    assert "/if/flow/arbor-passkey/" in initial["passwordless_url"]
    assert "passkey" in initial["flow_info"]["title"].lower()

    user = User.objects.create_user(username="key-only", name="Passkey test")
    assert not user.has_usable_password()
    credential = SoftwareCredential("testserver", "http://testserver", COSEAlgorithmIdentifier.EDDSA)
    WebAuthnDevice.objects.create(
        user=user, confirmed=True, sign_count=0, rp_id="testserver",
        public_key=bytes_to_base64url(credential.cose_public_key),
        credential_id=bytes_to_base64url(credential.credential_id))
    browsers = []
    sessions = AuthenticatedSession.objects.filter(user=user)
    for verified in (False, True, True):
        client = Client()
        start = request(client, slug)
        assert start["component"] == "ak-stage-authenticator-validate"
        assert not start["configuration_stages"]
        device, = start["device_challenges"]
        options = device["challenge"]
        assert device["device_class"] == "webauthn"
        assert not options.get("allowCredentials") and options["userVerification"] == "required"
        assertion = credential.assertion_response(base64url_to_bytes(options["challenge"]))
        if not verified:
            # Sign a presence-only response with the same valid test key.
            response = assertion["response"]
            data = bytearray(base64url_to_bytes(response["authenticatorData"]))
            data[32] = 1
            digest = sha256(base64url_to_bytes(response["clientDataJSON"])).digest()
            response["authenticatorData"] = bytes_to_base64url(bytes(data))
            response["signature"] = bytes_to_base64url(credential.private_key.sign(bytes(data) + digest))
        reply = request(client, slug, {"webauthn": assertion})
        assert AuthenticatedSession.objects.filter(user=user).exists() == verified
        if not verified:
            assert reply["component"] == "ak-stage-authenticator-validate"
        else:
            if not browsers:
                target = sessions.get()
                bootstrap()
            browsers.append(client)
            assert WebAuthnDevice.objects.filter(user=user, confirmed=True).exists()
            assert client.get("/api/v3/core/users/me/").json()["user"]["username"] == user.username
    print("PASS discoverable passkey login, verified assertion required, strict mode upgraded twice")

    first, second = browsers
    me = "/api/v3/core/users/me/"
    assert sessions.count() == 2
    assert first.get(me).json()["user"]["username"] == user.username
    path = reverse("authentik_api:authenticatedsession-detail", kwargs={"uuid": target.uuid})
    assert admin_client().delete(path).status_code == 204
    assert sessions.count() == 1 and not sessions.filter(uuid=target.uuid).exists()
    assert first.get(me).status_code == 403
    assert second.get(me).json()["user"]["username"] == user.username
    print("PASS admin API revokes one passkey session and preserves the same user's other session")


def test_admin_setup():
    admin = admin_client()
    ash, madeline = [User.objects.get(username=name) for name in HOUSEHOLD]
    for user in (ash, madeline):
        assert user.type == "internal" and user.is_active and not user.is_superuser
        assert not user.has_usable_password() and not user.check_password("")
        assert not PasswordDevice.objects.filter(user=user).exists()
        assert not FlowToken.objects.filter(user=user).exists()
        assert list(user.groups.values_list("name", flat=True)) == ["arbor-homepage"]
        _, blocked = login(user, "")
        assert blocked["component"] == "ak-stage-password"
    password = token_urlsafe(30)
    path = reverse("authentik_api:user-set-password", kwargs={"pk": ash.pk})
    assert admin.post(path, {"password": ""}, content_type="application/json").status_code == 400
    assert admin.post(path, {"password": password}, content_type="application/json").status_code == 204
    bootstrap()
    ash.refresh_from_db()
    assert ash.check_password(password)
    assert "ash password set" in readiness()
    _, challenge = login(ash, password)
    assert len(challenge["configuration_stages"]) == 2

    path = reverse("authentik_api:user-recovery", kwargs={"pk": madeline.pk})
    assert Client().post(path, {}, content_type="application/json").status_code in (401, 403)
    response = admin.post(path, {"token_duration": "minutes=10"}, content_type="application/json")
    assert response.status_code == 200
    query = urlsplit(response.json()["link"]).query
    bootstrap()
    challenge = request(Client(), "arbor-recovery", query=query)
    assert len(challenge["configuration_stages"]) == 2
    assert request(Client(), "arbor-recovery", query=query)["component"] == "ak-stage-access-denied"
    assert not AuthenticatedSession.objects.filter(user=madeline).exists()
    print("PASS fresh switch without passwords, admin Set password and Create recovery link require MFA")


with transaction.atomic():
    test_admin_setup()
    transaction.set_rollback(True)


def test_household():
    def denied(name, action="enroll-self"):
        try:
            account(action, name)
        except EnrollmentError as error:
            return str(error)
        raise AssertionError("Unexpected household enrollment")

    def report():
        return account("readiness", "")

    assert "Set password or Create recovery link" in report()
    denied("akadmin")
    denied("synthetic")
    admin = Group.objects.create(name="household-test-admin", is_superuser=True)
    for name in HOUSEHOLD:
        user = User.objects.get(username=name)
        user.email = name + "@example.invalid"
        user.save()
        denied(name)
        account("verify-email", name)
        if name == "ash":
            user.groups.add(admin)
            assert "enroll-admin ash" in denied(name, "invite")
        assert f"{name} pending" in report()
        user.is_active = False
        user.save()
        bootstrap()
        assert f"{name} operator review" in report()
        denied(name)
        user.is_active = True
        user.email = "changed@example.invalid"
        user.save()
        denied(name)
        user.email = name + "@example.invalid"
        user.save()
        assert account("enroll-self", name).startswith("https://auth.arbor.home.arpa/if/flow/arbor-recovery/")
        assert "pending" in denied(name)
        bootstrap()
        assert FlowToken.objects.filter(user=user).count() == 1
        # The default manager hides expired tokens before the cleanup job runs.
        old = FlowToken.objects.get(user=user)
        old.expires = now() - timedelta(seconds=1)
        old.save()
        assert not FlowToken.objects.filter(user=user).exists()
        assert FlowToken.objects.including_expired().filter(pk=old.pk).exists()
        action = "enroll-admin" if name == "ash" else "enroll-self"
        account(action, name)
        assert FlowToken.objects.get(user=user).pk != old.pk
        assert "pending" in denied(name, action)
        FlowToken.objects.filter(user=user).delete()
        PasswordDevice.set_password(user, token_urlsafe(30))
        denied(name)
        TOTPDevice.objects.create(user=user, confirmed=True)
        assert f"{name} enrolled" in report()
        denied(name)
        user.username = "renamed-" + name
        user.save()
        bootstrap()
        assert not User.objects.filter(username=name).exists()
        denied(name)
        user.delete()
        bootstrap()
        assert not User.objects.filter(username=name).exists()
    print("PASS household first use, changed or disabled identities, no repeats or reseeding")


with transaction.atomic():
    test_admin_audit()
    test_access()
    test_flows()
    test_invitation()
    test_invitation(True)
    test_passkey()
    test_household()
    transaction.set_rollback(True)
