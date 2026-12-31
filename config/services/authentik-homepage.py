"""First-install integration, executed by the pinned worker through ak shell."""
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
    names = {"arbor-home": zone, "arbor-r640-0": f"r640-0.{zone}", "arbor-t320-0": f"t320-0.{zone}"}
    outpost = Outpost.objects.select_for_update().get(managed=MANAGED_OUTPOST)
    if outpost.config.authentik_host.rstrip("/") != origin:
        raise RuntimeError("Check the embedded outpost's Authentik host")
    # A restart after a committed transaction must leave operator edits intact.
    if not Application.objects.filter(slug__in=names).exists():
        if Group.objects.filter(name="arbor-homepage").exists() or ProxyProvider.objects.filter(
            name__in=names
        ).exists():
            raise RuntimeError("Existing Arbor objects require operator review")
        importer = Importer.from_string(Path("/blueprints/arbor.yaml").read_text())
        if not importer.validate()[0] or not importer.apply():
            raise RuntimeError("Homepage blueprint failed. Check default flows and run a dry run.")
    providers = []
    for slug, host in names.items():
        app = Application.objects.get(slug=slug, policy_engine_mode="all")
        PolicyBinding.objects.get(target=app, group__name="arbor-homepage", enabled=True,
                                  negate=False, dry_run=False, failure_result=False)
        providers.append(ProxyProvider.objects.get(
            pk=app.provider_id, name=slug, external_host=f"https://{host}",
            mode="forward_single", skip_path_regex="", intercept_header_auth=False,
        ))
    outpost.providers.add(*providers)
    href = origin + "/trust/"
    if not any(link.get("href") == href for link in settings.footer_links):
        settings.footer_links.append({"name": "Trust Arbor on this device", "href": href})
        settings.save(update_fields=["footer_links"])


bootstrap()
