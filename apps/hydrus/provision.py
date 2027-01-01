"""Loaded by the pinned v700 client after it opens the selected library."""
import os
import tempfile

from hydrus.client import ClientAPI, ClientServices


def local_api(controller, service):
    # Configure only this running client. Keep the library's saved listener
    # settings intact for use outside this container.
    key, kind, name, options = service.ToTuple()
    options.update(port=45869, allow_non_local_connections=False, use_https=False,
                   support_cors=False, log_requests=False)
    local = ClientServices.GenerateService(key, kind, name, options)

    manager = controller.client_api_manager
    label = "Arbor Hydrui"
    matches = [p for p in manager.GetAllPermissions() if p.GetName() == label]
    if not matches:
        permission = ClientAPI.APIPermissions(name=label, permits_everything=True)
        manager.AddAccess(permission)
        controller.WriteSynchronous("serialisable", manager)
    elif len(matches) == 1 and matches[0].PermitsEverything():
        permission = matches[0]
    else:
        print("Review conflicting Arbor Hydrui permissions in the Hydrus client.")
        return local

    with tempfile.NamedTemporaryFile(dir="/dev/shm", delete=False) as secret:
        secret.write(permission.GetAccessKey().hex().encode())
    os.replace(secret.name, "/dev/shm/hydrui-key")
    return local
