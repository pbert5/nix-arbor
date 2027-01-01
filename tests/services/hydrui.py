"""Check library-scoped provisioning without a GUI or live credentials."""
import runpy
import sys
from types import SimpleNamespace
from unittest.mock import Mock, patch


class Permission:
    def __init__(self, name, permits_everything):
        self.GetName = lambda: name
        self.PermitsEverything = lambda: permits_everything
        self.GetAccessKey = lambda: b"fixture"


client = SimpleNamespace(ClientAPI=SimpleNamespace(APIPermissions=Permission),
                         ClientServices=SimpleNamespace(GenerateService=lambda *args: args[-1]))
with patch.dict(sys.modules, {"hydrus": SimpleNamespace(client=client), "hydrus.client": client}):
    provision = runpy.run_path(sys.argv[1])["local_api"]

controller = Mock()
service = Mock()
service.ToTuple.side_effect = lambda: (1, 2, "Client API", {"allow_non_local_connections": True})
permissions = [Permission("Other", False)]
manager = controller.client_api_manager
manager.GetAllPermissions.side_effect = lambda: list(permissions)
manager.AddAccess.side_effect = permissions.append
with patch("tempfile.NamedTemporaryFile") as secret, patch("os.replace") as publish:
    for _ in range(2):
        options = provision(controller, service)
        assert options["port"] == 45869 and options["allow_non_local_connections"] is False
        assert not options["support_cors"] and not options["log_requests"]
    assert [p.GetName() for p in permissions] == ["Other", "Arbor Hydrui"]
    assert not permissions[0].PermitsEverything() and permissions[1].PermitsEverything()
    assert publish.call_count == 2
    permissions[1] = Permission("Arbor Hydrui", False)
    provision(controller, service)
    permissions.append(Permission("Arbor Hydrui", True))
    provision(controller, service)
    assert publish.call_count == 2
    manager.AddAccess.assert_called_once()
    controller.WriteSynchronous.assert_called_once_with("serialisable", manager)
