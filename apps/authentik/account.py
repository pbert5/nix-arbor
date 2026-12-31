"""Operator commands run inside the pinned worker. Never print stored credentials."""
from datetime import timedelta
from django.contrib.auth.models import AnonymousUser
from django.test import RequestFactory
from django.utils.timezone import now
from authentik.admin.models import SystemSettings
from authentik.core.models import AuthenticatedSession
from authentik.stages.authenticator import devices_for_user
from authentik.flows.models import FlowToken
from authentik.flows.planner import FlowPlanner, PLAN_CONTEXT_PENDING_USER
from authentik.stages.authenticator_static.models import StaticToken
from authentik.stages.authenticator_totp.models import TOTPDevice
from authentik.stages.authenticator_webauthn.models import WebAuthnDevice


def issue_link(user, flow, origin):
    # Mirror the pinned admin recovery endpoint. Rotate on reissue instead
    # of renewing the previous key. The grant cannot create a login session.
    request = RequestFactory().get("/", secure=True, HTTP_HOST=origin.split("//")[1])
    request.user = AnonymousUser()
    request.brand = Brand.objects.get()
    request.session = {}
    plan = FlowPlanner(flow).plan(request, {PLAN_CONTEXT_PENDING_USER: user})
    identifier = f"{user.uid}-password-reset"
    FlowToken.objects.filter(identifier=identifier).delete()
    token = FlowToken.objects.create(
        identifier=identifier, user=user, flow=flow, expires=now() + timedelta(minutes=10),
        revoke_on_execution=True, _plan=FlowToken.pickle(plan))
    return f"{origin}/if/flow/{flow.slug}/?flow_token={token.key}"


@transaction.atomic
def account(action, username):
    if action == "status":
        user = User.objects.get(username=username)
        return " ".join(f"{key}={bool(value)}" for key, value in {
            "active": user.is_active,
            "password": user.has_usable_password() and not user.password_device.locked_at,
            "passkey": WebAuthnDevice.objects.filter(user=user, confirmed=True).exists(),
            "totp": TOTPDevice.objects.filter(user=user, confirmed=True).exists(),
            "codes": StaticToken.objects.filter(device__user=user, device__confirmed=True).exists(),
        }.items())
    settings = SystemSettings.objects.select_for_update().get(pk=True)
    user = User.objects.select_for_update().get(username=username, type="internal")
    if action in ("invite", "enroll-admin"):
        origin = settings.base_url.rstrip("/")
        if (origin != "https://auth.arbor.home.arpa" or not user.is_active
                or user.username.casefold() == "akadmin"
                or user.is_superuser != (action == "enroll-admin")
                or not Brand.objects.filter(flow_recovery__slug="arbor-recovery").exists()):
            raise RuntimeError("Check account or recovery flow")
        if action == "enroll-admin":
            _, verified = read_claims()
            if (not user.email or verified.get(user.uid) != user.email
                    or User.objects.filter(email__iexact=user.email).count() != 1
                    or user.last_login or hasattr(user, "password_device")
                    or AuthenticatedSession.objects.filter(user=user).exists()
                    or FlowToken.objects.filter(user=user).exists()
                    or any(devices_for_user(user, confirmed=None, for_verify=True))):
                raise RuntimeError("Expected an unused, independently verified personal administrator")
        flow = configure_recovery(*configure_passkeys())
        return issue_link(user, flow, origin)
    if action not in ("verify-email", "revoke-email"):
        raise RuntimeError("Unknown account operation")
    edit_claim(user, action == "verify-email")
    return "Email claim updated"


if "ARBOR_ACTION" in environ:
    print("ARBOR:", account(environ["ARBOR_ACTION"], environ["ARBOR_USERNAME"]))
