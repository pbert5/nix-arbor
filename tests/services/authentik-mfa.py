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
    login(user, password, "arbor-passkey")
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


def test_invitation():
    new = User.objects.create_user(username="local-invitation", name="New person")
    link = account("invite", new.username)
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
    print("PASS local invitation enrolls MFA and sets password without a session")


def test_access():
    grants = {
        "homepage": {"arbor-home", "arbor-r640-0"},
        "warhammer": {"arbor-depot", "arbor-launcher", "arbor-munda"},
        "grafana": {"arbor-grafana", "grafana"},
        "romm": {"arbor-romm", "romm"},
    }
    applications = [Application.objects.get(slug=slug)
                    for slug in sorted(set.union(*grants.values()))]

    def check(user, expected):
        user = User.objects.get(pk=user.pk)
        allowed = {app.slug for app in applications if PolicyEngine(app, user).build().passing}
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
    print("PASS all seven gateways and two OIDC clients, direct and inherited grants and removal")


with transaction.atomic():
    test_access()
    test_flows()
    test_invitation()
    transaction.set_rollback(True)
