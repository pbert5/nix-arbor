"""Fixed ak shell -c program. JSON on stdin is data, never Python.

The caller supplies the trusted outpost subject and sid, and owns the single-use
challenge bound to session, operation and parameters. No bearer token is needed.
"""
import json
import re
import sys

from django.db import transaction
from django.utils.timezone import now
from authentik.core.models import AuthenticatedSession, Group, User
from authentik.providers.oauth2.id_token import hash_session_key
from authentik.stages.authenticator_webauthn.models import WebAuthnDevice
from webauthn.authentication.verify_authentication_response import verify_authentication_response
from webauthn.helpers.base64url_to_bytes import base64url_to_bytes
from webauthn.helpers.bytes_to_base64url import bytes_to_base64url
from webauthn.helpers.parse_authentication_credential_json import parse_authentication_credential_json


@transaction.atomic
def check_admin(payload):
    identity = {"username", "uid", "sid"}
    if set(payload) not in (identity, identity | {"challenge", "assertion"}):
        return False
    name = payload["username"]
    if name not in ("ash", "akadmin") or not re.fullmatch("[0-9a-f]{64}", payload["sid"]):
        return False
    admins = Group.objects.get(name="authentik Admins", is_superuser=True)
    user = User.objects.select_for_update().get(username=name, type="internal", is_active=True)
    pin = admins.attributes["arbor/web-admins"].get(name)
    if (not pin or user.uid != payload["uid"] or user.uid != pin["uid"]
            or str(user.uuid) != pin["uuid"] or not user.groups.filter(pk=admins.pk).exists()
            or not user.groups.filter(name="arbor-homepage", is_superuser=False).exists()):
        return False
    sessions = AuthenticatedSession.objects.filter(
        user=user, session__expires__gt=now()).select_related("user_switching_session")
    if not any(s.is_current and hash_session_key(s.session_id) == payload["sid"] for s in sessions):
        return False
    if "assertion" not in payload:
        return True

    challenge = base64url_to_bytes(payload["challenge"])
    if len(challenge) != 32 or bytes_to_base64url(challenge) != payload["challenge"]:
        return False
    credential = parse_authentication_credential_json(payload["assertion"])
    if json.loads(credential.response.client_data_json).get("crossOrigin", False) is not False:
        return False
    # Authentik 2026.11.1's registration UI decodes the UID a second time
    # before passing it to WebAuthn. Match both encodings of this pinned
    # account only. The device must still belong to that account below.
    if credential.response.user_handle not in (None, user.uid.encode("ascii"), base64url_to_bytes(user.uid)):
        return False
    rp = "auth.arbor.home.arpa"
    device = WebAuthnDevice.objects.select_for_update().get(
        user=user, confirmed=True, credential_id=credential.id, rp_id=rp)
    result = verify_authentication_response(
        credential=credential, expected_challenge=challenge,
        expected_rp_id=rp, expected_origin="https://" + rp,
        credential_public_key=base64url_to_bytes(device.public_key),
        credential_current_sign_count=device.sign_count, require_user_verification=True)
    device.set_sign_count(result.new_sign_count)
    return True


def run_check():
    # Neither malformed client data nor exceptions should be printed by ak shell.
    try:
        data = sys.stdin.buffer.read(65537)
        return len(data) <= 65536 and check_admin(json.loads(data))
    except Exception:
        return False


print("ARBOR_ADMIN=yes" if run_check() else "ARBOR_ADMIN=no")
