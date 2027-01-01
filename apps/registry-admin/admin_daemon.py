"""Opt-in entry point for the pinned Registry daemon.

Keep the upstream listener, authentication, signals, worker and delivery
operator socket. Only the daemon UID can use the additional typed protocol.
"""

import os

from arbor_registry_runtime import daemon, delivery

from admin_ops import Admin


class AdminServer(daemon.RegistryServer):
    def __init__(self, config):
        if getattr(daemon.Runtime, "ADMIN_POLICY_VERSION", None) != 2:
            raise RuntimeError("Registry administration requires its matching policy patch")
        super().__init__(config)
        self.admin = Admin(self)

    def _runtime_call(self, operation, *args, **kwargs):
        with self._runtime_lock:
            self.admin.refresh()
            return super()._runtime_call(operation, *args, **kwargs)

    def _delivery_request(self, request, peer_uid, body):
        if "adminActor" not in request:
            return super()._delivery_request(request, peer_uid, body)
        request = request.copy()
        actor, op = request.pop("adminActor"), request.get("operation")
        denied = dict(format="arbor-manager/runtime-response", version=1, operation=op,
                      status="rejected", reason="permission-denied")
        if (peer_uid != os.geteuid() or actor not in ("ash", "akadmin")
                or not isinstance(op, str) or op not in delivery.ACTIONS):
            return denied
        with self._runtime_lock:
            try:
                data = request["data"]
                delivery.validate(op, data)
                rid = data["requestId"]
                if self.admin.outcome(rid)["outcome"] != "unknown":
                    return dict(denied, reason="replayed")
                self.admin.reserve(actor, op, rid, data["expectedRevision"])
                response = super()._delivery_request(request, peer_uid, body)
                if response.get("status") == "accepted":
                    # Never journal the separate import body or helper extras.
                    receipt = {k: response[k] for k in ("requestId", "credentialId", "sourceVersion")}
                    self.admin.complete(rid, "completed", receipt)
                elif response.get("reason") == "stale-preview":
                    self.admin.complete(rid, "stale-preview")
                else:
                    self.admin.complete(rid, "unconfirmed")
                    response["reason"] = "unconfirmed"
                return response
            except Exception:
                self.runtime.db.rollback()
                return dict(denied, reason="unconfirmed")

    def handle(self, request, *, peer_uid=None):
        if (isinstance(request, dict) and request.get("operation") in ("pair/route", "pair/probe")
                and peer_uid in (0, os.geteuid()) and request.get("token") == self.token):
            with self._runtime_lock:
                if isinstance(request.get("parent"), str) and isinstance(request.get("child"), str):
                    row = self.runtime.db.execute(
                        "SELECT digest FROM parent_pairs WHERE parent_name=? AND child_name=?",
                        (request["parent"], request["child"])).fetchone()
                    if row and self.admin.control(row[0], "pairing/control") != "active":
                        return {"ok": False, "code": "pairing_rejected"}
                return super().handle(request, peer_uid=peer_uid)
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
