"""Import only new people. Authentik owns all subsequent account changes."""
import json
from os import environ

from django.db import transaction
from authentik.core.models import Group, User


@transaction.atomic
def seed(people):
    homepage = Group.objects.select_for_update().get(name="arbor-homepage", is_superuser=False)
    if homepage.parents.exists() or homepage.roles.exists():
        raise RuntimeError("Review Homepage group privileges before importing users")
    created = []
    for username, name in people.items():
        if User.objects.filter(username__iexact=username).exists():
            continue
        # The pinned manager creates no PasswordDevice for None. An empty
        # string would instead register a credential.
        user = User.objects.create_user(username=username, name=name or username,
                                        type="internal", is_active=True, password=None)
        user.groups.add(homepage)
        created.append(username)
    return created
