"""Exercise the worker script without accessing a real database."""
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
    users.filter.return_value.exists.side_effect = [True, False, True, True]
    runpy.run_path(sys.argv[1])
    runpy.run_path(sys.argv[1])
    users.create_user.assert_called_once_with(username="madeline", name="Madeline")
    users.create_user.return_value.groups.add.assert_called_once_with(group)
    group.roles.exists.return_value = True
    try:
        runpy.run_path(sys.argv[1])
    except RuntimeError as error:
        assert "privileges" in str(error)
    else:
        raise AssertionError("Accepted elevated Homepage privileges")
