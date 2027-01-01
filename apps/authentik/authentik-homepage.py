"""Idempotent integration, executed by the pinned worker through ak shell."""
import json
from os import environ
from pathlib import Path
from urllib.parse import urlsplit

from django.db import transaction

from authentik.admin.models import SystemSettings
from authentik.blueprints.v1.importer import Importer
from authentik.core.models import Application, Group
from authentik.outposts.apps import MANAGED_OUTPOST
from authentik.outposts.models import Outpost
from authentik.policies.models import PolicyBinding
from authentik.providers.proxy.models import ProxyProvider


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
        # Each newly installed gate gets one grant. A later manual removal
        # must survive reboots, repeated provisioning and application releases.
        added = set(groups) - set(pin["grants"])
        if added:
            user.groups.add(*Group.objects.filter(name__in=added, is_superuser=False))
            pin["grants"].extend(sorted(added))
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
    groups = {slug: "arbor-homepage" for slug in names}
    for name, group in web.items():
        slug = f"arbor-{name}"
        names[slug] = f"{name}.{zone}"
        groups[slug] = f"arbor-{group}"

    # Apply only absent batches. Never reapply the Homepage blueprint during an upgrade.
    # Existing deployments already have the web batch. Install the new
    # T320 provider independently without replaying existing grants.
    batches = {"arbor.yaml": {}, "arbor-web.yaml": {}, "arbor-annex.yaml": {}}
    for slug, group in groups.items():
        file = {"arbor-homepage": "arbor.yaml", "arbor-annex": "arbor-annex.yaml"}.get(
            group, "arbor-web.yaml")
        batches[file][slug] = group
    for file, batch in batches.items():
        if not batch or Application.objects.filter(slug__in=batch).exists():
            continue
        if Group.objects.filter(name__in=batch.values()).exists() or ProxyProvider.objects.filter(
            name__in=batch
        ).exists():
            raise RuntimeError("Existing Arbor objects require operator review")
        importer = Importer.from_string((Path("/blueprints") / file).read_text())
        if not importer.validate()[0] or not importer.apply():
            raise RuntimeError(f"{file} failed. Check default flows and run a dry run.")
    for slug, host in names.items():
        app = Application.objects.get(slug=slug, policy_engine_mode="all")
        PolicyBinding.objects.get(target=app, group__name=groups[slug], enabled=True,
                                  negate=False, dry_run=False, failure_result=False, expiring=False,
                                  group__is_superuser=False)
        providers.append(ProxyProvider.objects.get(
            pk=app.provider_id, name=slug, external_host=f"https://{host}",
            mode="forward_single", skip_path_regex="", intercept_header_auth=False,
        ))
    if web:
        if any(group.roles.exists() or group.parents.exists()
               for group in Group.objects.filter(name__in=set(groups.values()))):
            raise RuntimeError("Review nested or privileged application groups")
        configure_recovery(*configure_passkeys())
        for group in ("family", "friends", "gaming", "administrators"):
            cohort, _ = Group.objects.get_or_create(name="arbor-" + group)
            if (cohort.is_superuser or cohort.roles.exists()
                    or cohort.parents.exclude(name__in=set(groups.values())).exists()):
                raise RuntimeError("Review elevated Arbor access groups")
        bootstrap_accounts()
        read_claims()
        bootstrap_web_admins(groups.values())
    outpost.providers.add(*providers)
    href = origin + "/trust/"
    if not any(link.get("href") == href for link in settings.footer_links):
        settings.footer_links.append({"name": "Trust Arbor on this device", "href": href})
        settings.save(update_fields=["footer_links"])


bootstrap()
