"""Approve only an independently verified pair of immutable UID and address."""
import ast
from django.core.validators import validate_email
from authentik.providers.oauth2.models import ScopeMapping


def claim_expression(verified):
    if not verified:
        return 'return {"email_verified": False}'
    return f"""address = {verified!r}.get(request.user.uid)
if not address or address != request.user.email:
    return {{"email_verified": False}}
return {{"email": address, "email_verified": True}}"""


def read_claims():
    mapping = ScopeMapping.objects.select_for_update().get(
        name="Arbor verified household email", scope_name="email")
    expression = mapping.expression
    if expression == claim_expression({}):
        return mapping, {}
    first = expression.splitlines()[0]
    try:
        verified = ast.literal_eval(first.removeprefix("address = ").removesuffix(".get(request.user.uid)"))
    except (ValueError, SyntaxError):
        raise RuntimeError("Review the email scope expression") from None
    if not isinstance(verified, dict) or expression != claim_expression(verified):
        raise RuntimeError("Review the email scope expression")
    return mapping, verified


def pinned_web_admin(user):
    if user.username not in ("ash", "akadmin") or user.type != "internal" or not user.is_active:
        return False
    group = user.groups.filter(name="authentik Admins", is_superuser=True).first()
    pin = group and group.attributes.get("arbor/web-admins", {}).get(user.username)
    return bool(pin and pin["uid"] == user.uid and pin["uuid"] == str(user.uuid))


def edit_claim(user, approve):
    mapping, verified = read_claims()
    if approve:
        validate_email(user.email)
        if (not user.is_active or (user.is_superuser and not pinned_web_admin(user))
                or user.email.casefold() == "root@example.com"
                or User.objects.filter(email__iexact=user.email).count() != 1
                or any(value.casefold() == user.email.casefold() and uid != user.uid
                       for uid, value in verified.items())):
            raise RuntimeError("Review identity or address collision")
        verified[user.uid] = user.email
    else:
        verified.pop(user.uid, None)
    mapping.expression = claim_expression(verified)
    mapping.save(update_fields=["expression"])
