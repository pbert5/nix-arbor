"""Exercise the worker script without accessing a real database."""
import json
import os
import runpy
import sys
from unittest.mock import MagicMock, patch

models = MagicMock()
group = models.Group.objects.select_for_update.return_value.get.return_value
group.parents.exists.return_value = group.roles.exists.return_value = False
users = models.User.objects
db = MagicMock()
db.transaction.atomic.side_effect = lambda function: function
os.environ["ARBOR_USERS"] = '{"ash":"Ash","madeline":"Madeline"}'
with patch.dict(sys.modules, {"django.db": db, "authentik.core.models": models}):
    seed = runpy.run_path(sys.argv[1])["seed"]
    users.filter.return_value.exists.side_effect = [True, False, True, True]
    seed(json.loads(os.environ["ARBOR_USERS"]))
    seed(json.loads(os.environ["ARBOR_USERS"]))
    users.create_user.assert_called_once_with(username="madeline", name="Madeline",
                                              type="internal", is_active=True, password=None)
    users.create_user.return_value.groups.add.assert_called_once_with(group)
    group.roles.exists.return_value = True
    try:
        seed(json.loads(os.environ["ARBOR_USERS"]))
    except RuntimeError as error:
        assert "privileges" in str(error)
    else:
        raise AssertionError("Accepted elevated Homepage privileges")

# Fresh installations create the whole account batch. An existing OIDC
# mapping (including a manual migration) never triggers another user seed.
oauth = MagicMock()
app = MagicMock()
email = MagicMock()
namespace = dict(json=json, environ=os.environ, Application=app, Group=MagicMock(),
                 PolicyBinding=MagicMock(), seed=MagicMock())
with patch.dict(sys.modules, {"authentik.providers.oauth2.models": oauth,
                              "authentik.crypto.models": MagicMock()}):
    funcs = runpy.run_path(sys.argv[2], init_globals=namespace)
bootstrap = funcs["bootstrap_accounts"]
bootstrap.__globals__["create_clients"] = create = MagicMock()
bootstrap.__globals__["require_verified_identity"] = guard = MagicMock()
app.objects.filter.return_value.exists.return_value = False
oauth.OAuth2Provider.objects.filter.return_value.exists.return_value = False
mapping = oauth.ScopeMapping.objects
mapping.filter.return_value.first.side_effect = [None, email, email, email]
mapping.create.return_value = email
clients = oauth.OAuth2Provider.objects.select_for_update.return_value
provider = clients.get.return_value
provider.property_mappings.values_list.return_value = [email.pk, mapping.get.return_value.pk]
def client(**kwargs):
    slug = kwargs["client_id"].removeprefix("arbor-")
    path = {"romm": "/api/oauth/openid", "grafana": "/login/generic_oauth",
            "homelable": "/api/v1/auth/oidc/callback"}[slug]
    provider._redirect_uris = [funcs["redirect"](slug, path)]
    return provider

clients.get.side_effect = client
bootstrap()
bootstrap()
namespace["seed"].assert_called_once_with({"ash": "Ash", "madeline": "Madeline"})
create.assert_called_once()
assert guard.call_count == 4
assert mapping.create.call_args.kwargs["expression"] == 'return {"email_verified": False}'
bootstrap(homelable=True)
create.assert_called_with({"homelable": "/api/v1/auth/oidc/callback"}, email)
assert guard.call_count == 7
namespace["seed"].assert_called_once()
provider.signing_key_id = None
try:
    bootstrap()
except RuntimeError as error:
    assert "signing key" in str(error)
else:
    raise AssertionError("Accepted broken client")
