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
        providers.append(ProxyProvider.objects.get(
            pk=app.provider_id, name=slug, external_host=f"https://{host}",
            mode="forward_single", skip_path_regex="", intercept_header_auth=False,
        ))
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
    outpost.providers.add(*providers)
    href = origin + "/trust/"
    if not any(link.get("href") == href for link in settings.footer_links):
        settings.footer_links.append({"name": "Trust Arbor on this device", "href": href})
        settings.save(update_fields=["footer_links"])


bootstrap()
