"""Run once after confirming the addresses against the external accounts."""
from django.core.validators import validate_email
from django.db import transaction
from authentik.core.models import User
from authentik.providers.oauth2.models import ScopeMapping


@transaction.atomic
def verify():
    email = ScopeMapping.objects.select_for_update().get(
        name="Arbor verified household email", scope_name="email",
        expression='return {"email_verified": False}')
    # Freeze verified claims against immutable identities. Never trust an
    # edited address or another account that later reuses a username.
    verified = {}
    for name in ("ash", "madeline"):
        user = User.objects.select_for_update().get(username=name, type="internal", is_active=True)
        validate_email(user.email)
        if User.objects.filter(email__iexact=user.email).count() != 1:
            raise RuntimeError("Review duplicate account addresses")
        verified[user.uid] = user.email
    email.expression = f"""address = {verified!r}.get(request.user.uid)
if not address or address != request.user.email:
    return {{"email_verified": False}}
return {{"email": address, "email_verified": True}}"""
    for user in User.objects.filter(username__in=["ash", "madeline", "akadmin"]):
        claim = email.evaluate(user, None)
        if claim.get("email_verified") != (user.uid in verified) or claim.get("email") != verified.get(user.uid):
            raise RuntimeError("Unexpected email claim")
    email.save(update_fields=["expression"])


verify()
