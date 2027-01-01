"""Idempotent integration, executed by the pinned worker through ak shell."""
import json
from os import environ
from pathlib import Path
from urllib.parse import urlsplit

from django.db import transaction

from authentik.admin.models import SystemSettings
from authentik.blueprints.v1.importer import Importer
from authentik.core.models import Application, Group, User
from authentik.outposts.apps import MANAGED_OUTPOST
from authentik.outposts.models import Outpost
from authentik.policies.models import PolicyBinding
from authentik.providers.proxy.models import ProxyProvider, _get_callback_url


def bootstrap_web_admins(groups):
    # Only pin independently approved, direct human administrators. A newly
    # seeded household user, a matching email or a renamed user is insufficient.
    admins = Group.objects.select_for_update().get(name="authentik Admins", is_superuser=True)
    key = "arbor/web-admins"
    pins = admins.attributes.get(key, {})
    changed = False
    for name in ("ash", "akadmin"):
        user = User.objects.select_for_update().filter(
            username=name, type="internal", is_active=True).first()
        if not user or not user.groups.filter(pk=admins.pk).exists():
            continue
        if User.objects.filter(username__iexact=name).count() != 1:
            raise RuntimeError("Review ambiguous Arbor administrator name")
        pin = pins.setdefault(name, {"uid": user.uid, "uuid": str(user.uuid), "grants": []})
        if pin["uid"] != user.uid or pin["uuid"] != str(user.uuid):
            raise RuntimeError("Review changed Arbor administrator identity")
        # Both existing owners retain access to all installed gateways.
        # Removing the direct administrator role stops future grants.
        available = set(groups)
        missing = available - set(user.groups.values_list("name", flat=True))
        if missing:
            user.groups.add(*Group.objects.filter(name__in=missing, is_superuser=False))
        if available - set(pin["grants"]):
            pin["grants"] = sorted(set(pin["grants"]) | available)
            changed = True
    if changed:
        admins.attributes[key] = pins
        admins.save(update_fields=["attributes"])


@transaction.atomic
def bootstrap():
    settings = SystemSettings.objects.select_for_update().get(pk=True)
    origin = settings.base_url.rstrip("/")
    if origin != environ["AUTHENTIK_WEB__BASE_URL"].rstrip("/"):
        raise RuntimeError("Awaiting the Authentik HTTPS base URL")
    zone = urlsplit(origin).hostname.removeprefix("auth.")
    names = {"arbor-home": zone, "arbor-r640-0": f"r640-0.{zone}"}
    outpost = Outpost.objects.select_for_update().get(managed=MANAGED_OUTPOST)
    if outpost.config.authentik_host.rstrip("/") != origin:
        raise RuntimeError("Check the embedded outpost's Authentik host")
    providers = []
    web = json.loads(environ.get("ARBOR_WEB_APPS") or "{}")
    media = json.loads(environ.get("ARBOR_MEDIA_APPS") or "{}")
    web.update(media)
    groups = {slug: "arbor-homepage" for slug in names}
    for name, group in web.items():
        slug = f"arbor-{name}"
        names[slug] = (
            urlsplit(homelable_origin()).netloc if name == "homelable" else f"{name}.{zone}"
        )
        groups[slug] = f"arbor-{group}"

    # Apply only absent batches. Never reapply the Homepage blueprint during an upgrade.
    batches = {"arbor.yaml": {}, "arbor-web.yaml": {}, "arbor-annex.yaml": {}, "arbor-media.yaml": {},
               "arbor-homelable.yaml": {}}
    for slug, group in groups.items():
        file = {"arbor-homepage": "arbor.yaml", "arbor-annex": "arbor-annex.yaml"}.get(
            group, "arbor-web.yaml")
        if slug.removeprefix("arbor-") in media:
            file = "arbor-media.yaml"
        if slug == "arbor-homelable":
            file = "arbor-homelable.yaml"
        batches[file][slug] = group
    for file, batch in batches.items():
        if not batch or Application.objects.filter(slug__in=batch).exists():
            continue
        if Group.objects.filter(name__in=batch.values()).exists() or ProxyProvider.objects.filter(
            name__in=batch
        ).exists():
            raise RuntimeError("Existing Arbor objects require operator review")
        inline = environ.get("ARBOR_MEDIA_BLUEPRINT") if file == "arbor-media.yaml" else None
        importer = Importer.from_string(inline or (Path("/blueprints") / file).read_text())
        if not importer.validate()[0] or not importer.apply():
            raise RuntimeError(f"{file} failed. Check default flows and run a dry run.")
    for slug, host in names.items():
        app = Application.objects.get(slug=slug, policy_engine_mode="all")
        provider = ProxyProvider.objects.select_for_update().get(
            pk=app.provider_id, name=slug, mode="forward_single",
            skip_path_regex="", intercept_header_auth=False,
        )
        expected = groups[slug]
        constraints = dict(enabled=True, negate=False, dry_run=False, failure_result=False,
                           expiring=False, group__is_superuser=False)
        if (slug == "arbor-t320-0" and expected == "arbor-annex"
                and not Group.objects.filter(name=expected).exists()):
            # Before Homepage moved to R640, this exact proxy belonged to
            # Homepage. Never carry its membership over to the annex webapp.
            binding = PolicyBinding.objects.select_for_update().get(target=app)
            if (app.name != "Arbor t320-0" or not PolicyBinding.objects.filter(
                    pk=binding.pk, group__name="arbor-homepage", order=0,
                    user__isnull=True, policy__isnull=True, **constraints).exists()):
                raise RuntimeError("Review unexpected legacy T320 access policy")
            binding.group = Group.objects.create(name=expected)
            binding.save(update_fields=["group"])
        PolicyBinding.objects.get(target=app, group__name=expected, **constraints)
        external_host = f"https://{host}"
        if slug == "arbor-homelable":
            callbacks = _get_callback_url(external_host)
            if (provider.external_host == LEGACY_HOMELABLE_ORIGIN
                    and provider.external_host != external_host
                    and provider.redirect_uris == _get_callback_url(LEGACY_HOMELABLE_ORIGIN)):
                provider.external_host = external_host
                provider.redirect_uris = callbacks
                provider.save(update_fields=["external_host", "_redirect_uris"])
            if provider.redirect_uris != callbacks:
                raise RuntimeError("Review the Homelable forward-auth callbacks")
        if provider.external_host != external_host:
            raise RuntimeError(f"Review the external origin for {slug}")
        providers.append(provider)
    if web:
        if any(group.roles.exists() or group.parents.exists()
               for group in Group.objects.filter(name__in=set(groups.values()))):
            raise RuntimeError("Review nested or privileged application groups")
        if media and Group.objects.filter(parents__name="arbor-whisparr").exists():
            raise RuntimeError("Whisparr requires direct membership in its dedicated group")
        configure_recovery(*configure_passkeys())
        for group in ("family", "friends", "gaming", "administrators"):
            cohort, _ = Group.objects.get_or_create(name="arbor-" + group)
            if (cohort.is_superuser or cohort.roles.exists()
                    or cohort.parents.exclude(name__in=set(groups.values())).exists()):
                raise RuntimeError("Review elevated Arbor access groups")
        # Preserve the built-in administrator recovery grant. Validate the
        # pinned identity inside this transaction before any changes commit.
        admin = User.objects.select_for_update().get(username="akadmin", type="internal", is_active=True)
        if not admin.groups.filter(name="authentik Admins", is_superuser=True).exists():
            raise RuntimeError("Review built-in administrator identity")
        bootstrap_accounts("homelable" in web)
        read_claims()
        bootstrap_web_admins(groups.values())
    outpost.providers.add(*providers)
    href = origin + "/trust/"
    if not any(link.get("href") == href for link in settings.footer_links):
        settings.footer_links.append({"name": "Trust Arbor on this device", "href": href})
        settings.save(update_fields=["footer_links"])


bootstrap()
