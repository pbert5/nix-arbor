"""One-time confidential clients. Only run after verifying both account emails."""
from os import environ

from django.core.validators import validate_email
from django.db import transaction

from authentik.core.models import Application, Group, User
from authentik.crypto.models import CertificateKeyPair
from authentik.flows.models import Flow
from authentik.policies.models import PolicyBinding
from authentik.providers.oauth2.models import OAuth2Provider, ScopeMapping


@transaction.atomic
def configure():
    # Freeze verified claims against immutable identities. Never trust an
    # edited address or another account that later reuses a username.
    verified = {}
    for name in ("ash", "madeline"):
        user = User.objects.select_for_update().get(username=name, type="internal", is_active=True)
        validate_email(user.email)
        if User.objects.filter(email__iexact=user.email).count() != 1:
            raise RuntimeError("Review duplicate account addresses")
        verified[user.uid] = user.email
    mapping_name = "Arbor verified household email"
    if ScopeMapping.objects.filter(name=mapping_name).exists():
        raise RuntimeError("Review existing Arbor OIDC configuration")
    email = ScopeMapping.objects.create(
        name=mapping_name, scope_name="email",
        expression=f"""address = {verified!r}.get(request.user.uid)
if not address or address != request.user.email:
    return {{"email_verified": False}}
return {{"email": address, "email_verified": True}}""")
    for user in User.objects.filter(username__in=["ash", "madeline", "akadmin"]):
        claim = email.evaluate(user, None)
        if claim.get("email_verified") != (user.uid in verified) or claim.get("email") != verified.get(user.uid):
            raise RuntimeError("Unexpected email claim")
    scopes = [ScopeMapping.objects.get(managed="goauthentik.io/providers/oauth2/scope-" + scope)
              for scope in ("openid", "profile")]
    for slug, path in (("romm", "/api/oauth/openid"), ("grafana", "/login/generic_oauth")):
        group = Group.objects.get(name="arbor-" + slug, is_superuser=False)
        provider = OAuth2Provider.objects.create(
            name="Arbor OIDC " + slug, client_id="arbor-" + slug, client_type="confidential",
            grant_types=["authorization_code"],
            authorization_flow=Flow.objects.get(slug="default-provider-authorization-implicit-consent"),
            invalidation_flow=Flow.objects.get(slug="default-provider-invalidation-flow"),
            signing_key=CertificateKeyPair.objects.get(name="authentik Self-signed Certificate"),
            _redirect_uris=[{"matching_mode": "strict", "redirect_uri_type": "authorization",
                             "url": f"https://{slug}.arbor.home.arpa{path}"}],
        )
        if not provider.client_secret:
            raise RuntimeError("Expected a generated client secret")
        provider.property_mappings.set([*scopes, email])
        app = Application.objects.create(name=provider.name, slug=slug, provider=provider,
                                         policy_engine_mode="all", meta_hide=True)
        PolicyBinding.objects.create(target=app, group=group, order=0)
    if environ.get("ARBOR_CREATE_OIDC") != "1":
        transaction.set_rollback(True)
        return "dry run rolled back"
    return "clients created"


print("Arbor OIDC:", configure())
