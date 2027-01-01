"""Provision only the developer application grants and export runtime credentials."""

import json
import re
from os import environ
from secrets import token_urlsafe

from django.db import transaction

from authentik.admin.models import SystemSettings
from authentik.core.models import Application, Group, User
from authentik.crypto.models import CertificateKeyPair
from authentik.flows.models import Flow
from authentik.policies.expression.models import ExpressionPolicy
from authentik.policies.models import PolicyBinding
from authentik.providers.oauth2.models import OAuth2Provider


class DeveloperAppProvisionError(RuntimeError):
    """An expected provisioning problem that is safe to include in logs."""


def legacy_developer_policy(owner_uid, group_name, owner_only):
    # Only Gitea needs a first-login gate: its first user is automatically an admin.
    owner_check = f" and request.user.uid == {owner_uid!r}" if owner_only else ""
    return f"""# Bootstrap owner: {owner_uid}
from authentik.providers.oauth2.models import ScopeMapping
mapping = ScopeMapping.objects.get(name="Arbor verified household email", scope_name="email")
claim = mapping.evaluate(request.user, request.http_request)
return (request.user.is_active and request.user.username.casefold() != "akadmin"
        and request.user.groups.filter(name={group_name!r}).exists()
        and claim.get("email_verified") is True and claim.get("email") == request.user.email{owner_check})"""


def developer_roles(group_name):
    # Use a dedicated claim. A group with the same name in the ordinary
    # profile must never grant either application administrative privileges.
    expression = f"""from authentik.providers.oauth2.models import ScopeMapping
user = request.user
admins = user.groups.filter(name="authentik Admins", is_superuser=True).first()
pin = admins and admins.attributes.get("arbor/web-admins", {{}}).get(user.username)
mapping = ScopeMapping.objects.get(name="Arbor verified household email", scope_name="email")
claim = mapping.evaluate(user, request)
managed = (user.is_active and user.type == "internal" and user.username in ("ash", "akadmin")
           and pin and pin["uid"] == user.uid and pin["uuid"] == str(user.uuid)
           and user.groups.filter(name={group_name!r}).exists()
           and user.email and user.email.casefold() != "root@example.com"
           and claim.get("email_verified") is True and claim.get("email") == user.email)
return {{"arbor_developer_roles": ["arbor-developer-admin"] if managed else []}}"""
    role, _ = ScopeMapping.objects.get_or_create(
        name=f"Arbor developer roles {group_name}",
        defaults={"scope_name": "profile", "expression": expression})
    if role.scope_name != "profile" or role.expression != expression:
        raise DeveloperAppProvisionError(f"Review the {group_name} OIDC role mapping")
    return role


def developer_app_policy(owner_uid, admin_uid, group_name, owner_only):
    owner_check = f" and request.user.uid == {owner_uid!r}" if owner_only else ""
    return f"""# Bootstrap owner: {owner_uid}
from authentik.providers.oauth2.models import ScopeMapping
mapping = ScopeMapping.objects.get(name="Arbor verified household email", scope_name="email")
claim = mapping.evaluate(request.user, request.http_request)
if (request.user.username.casefold() in ("ash", "akadmin")
        or request.user.uid in ({owner_uid!r}, {admin_uid!r})):
    role = ScopeMapping.objects.get(name="Arbor developer roles {group_name}", scope_name="profile")
    if role.evaluate(request.user, request.http_request).get("arbor_developer_roles") != ["arbor-developer-admin"]:
        return False
return (request.user.is_active and request.user.groups.filter(name={group_name!r}).exists()
        and claim.get("email_verified") is True and claim.get("email") == request.user.email{owner_check})"""


@transaction.atomic
def provision_developer_apps():
    SystemSettings.objects.select_for_update().get(pk=True)
    clients = json.loads(environ["ARBOR_DEVELOPER_APPS"])
    if not clients or set(clients) - {"gitea", "jenkins"}:
        raise DeveloperAppProvisionError("Unexpected developer OIDC clients")

    email, verified = read_claims()
    owner = User.objects.get(username="ash", is_active=True, type="internal")
    admin = User.objects.get(username="akadmin", is_active=True, type="internal")
    if not pinned_web_admin(owner) or not pinned_web_admin(admin):
        raise DeveloperAppProvisionError("Review pinned developer administrator identities")
    if (not owner.email or verified.get(owner.uid) != owner.email
            or User.objects.filter(email__iexact=owner.email).count() != 1):
        raise DeveloperAppProvisionError("A unique, verified personal Authentik ash account is required")

    scopes = [ScopeMapping.objects.get(managed=f"goauthentik.io/providers/oauth2/scope-{name}")
              for name in ("openid", "profile")]
    credentials = {}
    for slug, callback in clients.items():
        name = f"Arbor developer OIDC {slug}"
        client_id = f"arbor-{slug}"
        app = Application.objects.filter(slug=slug).first()
        group_name = f"arbor-{slug}"
        owner_only = slug == "gitea"
        initial_policy = developer_app_policy(owner.uid, admin.uid, group_name, owner_only)
        verified_policy = developer_app_policy(owner.uid, admin.uid, group_name, False)
        role = developer_roles(group_name)
        mappings = [*scopes, email]
        redirect = [{"matching_mode": "strict", "redirect_uri_type": "authorization", "url": callback}]

        if app is None:
            if (Group.objects.filter(name=group_name).exists()
                    or ExpressionPolicy.objects.filter(name=name).exists()
                    or OAuth2Provider.objects.filter(client_id=client_id).exists()):
                raise DeveloperAppProvisionError(f"Unexpected existing Authentik objects for {slug}")
            group = Group.objects.create(name=group_name)
            owner.groups.add(group)
            policy = ExpressionPolicy.objects.create(name=name, expression=initial_policy)
            provider = OAuth2Provider.objects.create(
                name=name, client_id=client_id, client_type="confidential",
                client_secret=token_urlsafe(48), grant_types=["authorization_code"],
                sub_mode="hashed_user_id", include_claims_in_id_token=True,
                authorization_flow=Flow.objects.get(slug="default-provider-authorization-implicit-consent"),
                invalidation_flow=Flow.objects.get(slug="default-provider-invalidation-flow"),
                signing_key=CertificateKeyPair.objects.get(name="authentik Self-signed Certificate"),
                _redirect_uris=redirect,
            )
            provider.property_mappings.set([*mappings, role])
            app = Application.objects.create(name=name, slug=slug, provider=provider,
                                             policy_engine_mode="all", meta_hide=True)
            PolicyBinding.objects.create(target=app, group=group, order=0)
            PolicyBinding.objects.create(target=app, policy=policy, order=10)

        group = Group.objects.get(name=group_name, is_superuser=False)
        policy = ExpressionPolicy.objects.get(name=name)
        # Keep the first-ash-only gate on upgrade until the original owner
        # has been confirmed in Gitea. Never relax a custom policy.
        legacy = {
            legacy_developer_policy(owner.uid, group_name, owner_only): initial_policy,
            legacy_developer_policy(owner.uid, group_name, False): verified_policy,
        }
        upgrade = policy.expression in legacy
        if upgrade:
            policy.expression = legacy[policy.expression]
            policy.save(update_fields=["expression"])
        if (group.roles.exists() or group.parents.exists() or group.children.exists() or policy.expression not in
                {initial_policy, verified_policy} or app.policy_engine_mode != "all"):
            raise DeveloperAppProvisionError(f"Review the {slug} application grant")
        bindings = PolicyBinding.objects.filter(target=app)
        if (bindings.count() != 2
                or not bindings.filter(group=group, policy=None, user=None, enabled=True,
                                       negate=False, dry_run=False, expiring=False, failure_result=False).exists()
                or not bindings.filter(policy=policy, group=None, user=None, enabled=True,
                                       negate=False, dry_run=False, expiring=False, failure_result=False).exists()):
            raise DeveloperAppProvisionError(f"Review the {slug} application policy bindings")
        provider = OAuth2Provider.objects.get(
            pk=app.provider_id, name=name, client_id=client_id, client_type="confidential",
            grant_types=["authorization_code"], sub_mode="hashed_user_id",
            include_claims_in_id_token=True,
            authorization_flow__slug="default-provider-authorization-implicit-consent",
            invalidation_flow__slug="default-provider-invalidation-flow",
            signing_key__name="authentik Self-signed Certificate",
        )
        if not upgrade:
            mappings.append(role)
        if (provider._redirect_uris != redirect
                or set(provider.property_mappings.values_list("pk", flat=True)) != {scope.pk for scope in mappings}
                or not re.fullmatch(r"[A-Za-z0-9_-]{64}", provider.client_secret)):
            raise DeveloperAppProvisionError(f"Review the {slug} provider")
        if upgrade:
            provider.property_mappings.add(role)
        admin.groups.add(group)
        credentials[slug] = {"secret": provider.client_secret, "owner": owner.uid}
    return credentials


try:
    print("ARBOR_DEVELOPER_OIDC=" + json.dumps(provision_developer_apps()))
except DeveloperAppProvisionError as error:
    raise SystemExit(str(error)) from None
except Exception as error:
    raise SystemExit(f"Developer app provisioning failed: {type(error).__name__}") from None
