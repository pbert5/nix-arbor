"""Initialize the local account graph once, then validate the OIDC bindings."""
from authentik.providers.oauth2.models import OAuth2Provider, ScopeMapping
from authentik.crypto.models import CertificateKeyPair


LEGACY_HOMELABLE_ORIGIN = "https://homelable.arbor.home.arpa"


def homelable_origin():
    return environ.get("ARBOR_HOMELABLE_URL") or LEGACY_HOMELABLE_ORIGIN


def bootstrap_accounts(homelable=False):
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

    if homelable:
        path = "/api/v1/auth/oidc/callback"
        if not Application.objects.filter(slug="homelable").exists():
            if OAuth2Provider.objects.filter(client_id="arbor-homelable").exists():
                raise RuntimeError("Review incomplete Homelable OIDC configuration")
            create_clients({"homelable": path}, email)
        clients["homelable"] = path

    scopes = {ScopeMapping.objects.get(managed="goauthentik.io/providers/oauth2/scope-" + scope).pk
              for scope in ("openid", "profile")}
    for slug, path in clients.items():
        app = Application.objects.get(slug=slug, policy_engine_mode="all")
        PolicyBinding.objects.get(target=app, group__name="arbor-" + slug, enabled=True,
                                  negate=False, dry_run=False, failure_result=False, expiring=False,
                                  group__is_superuser=False)
        provider = OAuth2Provider.objects.select_for_update().get(
            pk=app.provider_id, name="Arbor OIDC " + slug, client_id="arbor-" + slug,
            client_type="confidential", grant_types=["authorization_code"],
            authorization_flow__slug="default-provider-authorization-implicit-consent",
            invalidation_flow__slug="default-provider-invalidation-flow")
        expected = scopes | {email.pk}
        if app.slug == "grafana":
            role = grafana_role()
            provider.property_mappings.add(role)
            expected.add(role.pk)
        if (not provider.signing_key_id or not provider.include_claims_in_id_token
                or not provider.client_secret
                or set(provider.property_mappings.values_list("pk", flat=True)) != expected):
            raise RuntimeError("Review Arbor OIDC signing key and email scope")
        expected_redirects = [redirect(slug, path)]
        if (slug == "homelable" and provider._redirect_uris != expected_redirects
                and provider._redirect_uris == [redirect(slug, path, LEGACY_HOMELABLE_ORIGIN)]):
            provider._redirect_uris = expected_redirects
            provider.save(update_fields=["_redirect_uris"])
        if provider._redirect_uris != expected_redirects:
            raise RuntimeError("Review Arbor OIDC redirect")
        require_verified_identity(app)


def redirect(slug, path, origin=None):
    if origin is None:
        origin = homelable_origin() if slug == "homelable" else f"https://{slug}.arbor.home.arpa"
    return {"matching_mode": "strict", "redirect_uri_type": "authorization",
            "url": origin + path}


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


ADMIN_EXPRESSION = """user = request.user
admins = user.groups.filter(name="authentik Admins", is_superuser=True).first()
pin = admins and admins.attributes.get("arbor/web-admins", {}).get(user.username)
managed = (user.is_active and user.type == "internal" and user.username in ("ash", "akadmin")
           and pin and pin["uid"] == user.uid and pin["uuid"] == str(user.uuid))
"""


def grafana_role():
    # The existing profile still supplies names and groups. Only the exact
    # verified principals with a current grant receive the privilege claim.
    expression = ADMIN_EXPRESSION + """from authentik.providers.oauth2.models import ScopeMapping
mapping = ScopeMapping.objects.get(name="Arbor verified household email", scope_name="email")
claim = mapping.evaluate(user, request)
return {"arbor_web_admin": bool(managed and user.groups.filter(name="arbor-grafana").exists()
        and user.email and claim.get("email_verified") is True and claim.get("email") == user.email)}"""
    role, _ = ScopeMapping.objects.get_or_create(
        name="Arbor Grafana administration",
        defaults={"scope_name": "profile", "expression": expression})
    if role.scope_name != "profile" or role.expression != expression:
        raise RuntimeError("Review Grafana administrator mapping")
    return role


def require_verified_identity(app):
    # Evaluate the actual mapping so approval and revocation take effect
    # without a second list of addresses or another system switch.
    name = "Arbor native sign-in requires a verified email"
    previous = """from authentik.providers.oauth2.models import ScopeMapping
mapping = ScopeMapping.objects.get(name="Arbor verified household email", scope_name="email")
claim = mapping.evaluate(request.user, request.http_request)
if (request.user.is_active and request.user.username.casefold() != 'akadmin' and request.user.email
        and claim.get("email_verified") is True and claim.get("email") == request.user.email):
    return True
ak_message("This app needs a verified personal account. Open the app in a private window "
           "and sign in with your personal Arbor account. If you need setup or email "
           "verification, contact your Arbor administrator.")
return False"""
    guard = "request.user.username.casefold() != 'akadmin'"
    expression = ADMIN_EXPRESSION + previous.replace(guard, f"({guard} or managed)")
    policy, _ = ExpressionPolicy.objects.get_or_create(name=name, defaults={"expression": expression})
    # An already approved personal account may also administer Authentik.
    # Upgrade only the exact previous policy, preserving all external edits.
    if policy.expression in (previous, previous.replace(guard, "not request.user.is_superuser")):
        policy.expression = expression
        policy.save(update_fields=["expression"])
    if policy.expression != expression:
        raise RuntimeError("Review native sign-in policy")
    binding, _ = PolicyBinding.objects.get_or_create(target=app, policy=policy, defaults={"order": 10})
    if (not binding.enabled or binding.negate or binding.failure_result or binding.dry_run
            or binding.expiring or binding.group_id or binding.user_id):
        raise RuntimeError("Review native sign-in policy binding")
