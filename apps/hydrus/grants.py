"""Run with claims.py in the Authentik worker. Keep the shared desktop private."""
from django.db import transaction
from authentik.core.models import Group, User


@transaction.atomic
def grant_desktop():
    _, verified = read_claims()
    owner = User.objects.get(username="ash", is_active=True, type="internal")
    admin = User.objects.get(username="akadmin", is_active=True, type="internal")
    if (not owner.email or verified.get(owner.uid) != owner.email
            or User.objects.filter(email__iexact=owner.email).count() != 1
            or not admin.groups.filter(name="authentik Admins", is_superuser=True).exists()):
        raise RuntimeError("Verify Ash and the built-in administrator before starting Hydrus")
    group, created = Group.objects.get_or_create(name="arbor-hydrus")
    if created:
        owner.groups.add(group)
        admin.groups.add(group)
    if (group.is_superuser or group.roles.exists() or group.parents.exists() or group.children.exists()
            or set(group.users.values_list("pk", flat=True)) != {owner.pk, admin.pk}):
        raise RuntimeError("Review the dedicated Hydrus group")


grant_desktop()
