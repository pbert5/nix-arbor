"""Initialize the local account graph once, then validate the OIDC bindings."""
from authentik.providers.oauth2.models import OAuth2Provider, ScopeMapping
from authentik.crypto.models import CertificateKeyPair


def bootstrap_accounts():
    clients = {"romm": "/api/oauth/openid", "grafana": "/login/generic_oauth"}
    mapping_name = "Arbor verified household email"
    email = ScopeMapping.objects.filter(name=mapping_name, scope_name="email").first()
    if email is None:
        if Application.objects.filter(slug__in=clients).exists() or OAuth2Provider.objects.filter(
                client_id__in=["arbor-" + slug for slug in clients]).exists():
            raise RuntimeError("Review incomplete Arbor OIDC configuration")
        seed(json.loads(environ["ARBOR_USERS"]))
        # Never infer mailbox ownership from an editable user attribute.
        email = ScopeMapping.objects.create(
            name=mapping_name, scope_name="email", expression='return {"email_verified": False}')
        create_clients(clients, email)

    scopes = {ScopeMapping.objects.get(managed="goauthentik.io/providers/oauth2/scope-" + scope).pk
              for scope in ("openid", "profile")}
    for slug, path in clients.items():
        app = Application.objects.get(slug=slug, policy_engine_mode="all")
        PolicyBinding.objects.get(target=app, group__name="arbor-" + slug, enabled=True,
                                  negate=False, dry_run=False, failure_result=False, expiring=False,
                                  group__is_superuser=False)
        provider = OAuth2Provider.objects.get(
            pk=app.provider_id, name="Arbor OIDC " + slug, client_id="arbor-" + slug,
            client_type="confidential", grant_types=["authorization_code"],
            authorization_flow__slug="default-provider-authorization-implicit-consent",
            invalidation_flow__slug="default-provider-invalidation-flow")
        if (provider._redirect_uris != [redirect(slug, path)] or not provider.signing_key_id
                or not provider.client_secret
                or set(provider.property_mappings.values_list("pk", flat=True)) != scopes | {email.pk}):
            raise RuntimeError("Review Arbor OIDC redirect, signing key and email scope")


def redirect(slug, path):
    return {"matching_mode": "strict", "redirect_uri_type": "authorization",
            "url": f"https://{slug}.arbor.home.arpa{path}"}


def create_clients(clients, email):
    scopes = [ScopeMapping.objects.get(managed="goauthentik.io/providers/oauth2/scope-" + scope)
              for scope in ("openid", "profile")]
    for slug, path in clients.items():
        group = Group.objects.get(name="arbor-" + slug, is_superuser=False)
        provider = OAuth2Provider.objects.create(
            name="Arbor OIDC " + slug, client_id="arbor-" + slug, client_type="confidential",
            grant_types=["authorization_code"],
            authorization_flow=Flow.objects.get(slug="default-provider-authorization-implicit-consent"),
            invalidation_flow=Flow.objects.get(slug="default-provider-invalidation-flow"),
            signing_key=CertificateKeyPair.objects.get(name="authentik Self-signed Certificate"),
            _redirect_uris=[redirect(slug, path)],
        )
        if not provider.client_secret:
            raise RuntimeError("Expected a generated client secret")
        provider.property_mappings.set([*scopes, email])
        app = Application.objects.create(name=provider.name, slug=slug, provider=provider,
                                         policy_engine_mode="all", meta_hide=True)
        PolicyBinding.objects.create(target=app, group=group, order=0)
