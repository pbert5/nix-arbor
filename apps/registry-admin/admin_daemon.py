"""Opt-in entry point for the pinned Registry daemon.

Keep the upstream listener, authentication, signals, worker and delivery
operator socket. Only the daemon UID can use the additional typed protocol.
"""

import os

from arbor_registry_runtime import daemon

from admin_ops import Admin


class AdminServer(daemon.RegistryServer):
    def __init__(self, config):
        super().__init__(config)
        self.admin = Admin(self)

    def handle(self, request, *, peer_uid=None):
        if not isinstance(request, dict) or request.get("operation") != "admin/v1":
            return super().handle(request, peer_uid=peer_uid)
        if (request.keys() != {"token", "operation", "request"}
                or peer_uid != os.geteuid() or request["token"] != self.token):
            return {"ok": False, "code": "authentication_failed"}
        return self._runtime_call(self.admin.handle, request["request"])


if __name__ == "__main__":
    # Reuse the upstream main() shutdown and configuration contract unchanged.
    daemon.RegistryServer = AdminServer
    raise SystemExit(daemon.main())
