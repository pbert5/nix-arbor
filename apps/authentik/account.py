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
    FlowToken.objects.including_expired().filter(
        identifier=identifier, user=user, flow=flow, revoke_on_execution=True).delete()
    token = FlowToken.objects.create(
        identifier=identifier, user=user, flow=flow, expires=now() + timedelta(minutes=10),
        revoke_on_execution=True, _plan=FlowToken.pickle(plan))
    return f"{origin}/if/flow/{flow.slug}/?flow_token={token.key}"


HOUSEHOLD = ("ash", "madeline")


class EnrollmentError(RuntimeError):
    """Fixed, non-sensitive diagnostics safe for the operator terminal."""


def first_use_blocker(user, *, lock=False):
    if not user or not user.is_active or user.type != "internal":
        return "Expected an active internal account."
    if user.username.casefold() == "akadmin":
        return "Use the separate emergency administrator procedure for akadmin."
    if (user.last_login or hasattr(user, "password_device")
            or AuthenticatedSession.objects.filter(user=user).exists()
            or any(devices_for_user(user, confirmed=None, for_verify=lock))):
        return "Existing sign-in or enrollment found. Use normal sign-in or supervised recovery."
    if FlowToken.objects.filter(user=user).exists():
        return "An enrollment or recovery link is pending. Check its expiry before retrying. Cancel any unfinished flow first."
    return None


def enrollment_blocker(user, verified, *, lock=False):
    blocker = first_use_blocker(user, lock=lock)
    if blocker:
        return blocker
    if (not user.email or verified.get(user.uid) != user.email
            or User.objects.filter(email__iexact=user.email).count() != 1):
        return "Review the approved identity and unique address with the operator."
    return None


def readiness():
    summary = []
    pending = False
    for name in HOUSEHOLD:
        user = User.objects.filter(username=name, type="internal", is_active=True).first()
        state = "operator review"
        if not first_use_blocker(user):
            state = "pending"
            pending = True
        elif user and (WebAuthnDevice.objects.filter(user=user, confirmed=True).exists()
                       or (user.has_usable_password() and not user.password_device.locked_at
                           and TOTPDevice.objects.filter(user=user, confirmed=True).exists())):
            state = "enrolled"
        elif (user and user.has_usable_password() and not user.password_device.locked_at
              and not user.last_login and not FlowToken.objects.filter(user=user).exists()
              and not any(devices_for_user(user, confirmed=None))):
            state = "password set (enroll MFA at sign-in)"
        summary.append(f"{name} {state}")
    result = "Arbor enrollment — " + ", ".join(summary)
    if pending:
        result += (". For pending accounts, open Authentik Admin → Directory → Users → username "
                   "→ Overview → Set password or Create recovery link.")
    return result


@transaction.atomic
def account(action, username):
    if action == "readiness":
        return readiness()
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
    user = User.objects.select_for_update().filter(username=username, type="internal").first()
    if not user:
        raise EnrollmentError("No matching internal account. Review Directory → Users.")
    if action in ("invite", "enroll-admin", "enroll-self"):
        origin = settings.base_url.rstrip("/")
        if (origin != "https://auth.arbor.home.arpa"
                or not Brand.objects.filter(flow_recovery__slug="arbor-recovery").exists()):
            raise EnrollmentError("Check the Arbor recovery flow and run the R640 bootstrap.")
        if not user.is_active or user.username.casefold() == "akadmin":
            raise EnrollmentError("Inactive and emergency accounts cannot receive invitations.")
        if action == "enroll-self" and username not in HOUSEHOLD:
            raise EnrollmentError("Use your own household account.")
        if action == "enroll-admin" and not user.is_superuser:
            raise EnrollmentError("Use the ordinary invite command for non-administrators.")
        if user.is_superuser or action == "enroll-self":
            _, verified = read_claims()
            blocker = enrollment_blocker(user, verified, lock=True)
            if blocker:
                raise EnrollmentError(blocker)
            if action == "invite":
                target = username if username in HOUSEHOLD else "USERNAME"
                raise EnrollmentError(
                    f"Verified personal administrator. Use apps/authentik/account enroll-admin {target} "
                    "in a private terminal for first enrollment.")
        flow = configure_recovery(*configure_passkeys())
        return issue_link(user, flow, origin)
    if action not in ("verify-email", "revoke-email"):
        raise RuntimeError("Unknown account operation")
    edit_claim(user, action == "verify-email")
    return "Email claim updated"


if "ARBOR_ACTION" in environ:
    try:
        print("ARBOR:", account(environ["ARBOR_ACTION"], environ["ARBOR_USERNAME"]))
    except EnrollmentError as error:
        print("ARBOR:", error)
        raise SystemExit(3) from None
