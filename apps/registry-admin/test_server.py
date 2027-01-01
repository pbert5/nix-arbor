"""Exercise expiry, revalidation and lost acknowledgements without a live outpost."""
import unittest
from unittest.mock import patch

import server


class WindowTests(unittest.TestCase):
    def setUp(self):
        server.WINDOWS.clear()
        server.PENDING.clear()
        self.user = dict(username="ash", uid="1" * 64, sid="2" * 64)
        self.assertion = {"fixture": True}
        self.verify = self.enterContext(patch.object(server, "call", return_value=True))
        self.audit = self.enterContext(patch.object(server, "audit"))
        self.clock = self.enterContext(patch.object(server.time, "monotonic", return_value=100))
        self.window = self.unlock()

    def unlock(self):
        packet = self.send("entry")
        return self.send("unlock", challenge=packet["challenge"], assertion=self.assertion)["window"]

    def send(self, route, **packet):
        return server.dispatch(self.user.copy(), route, packet, window=getattr(self, "window", ""))

    def preview(self):
        with patch.object(server, "broker", return_value={"revision": "v1"}):
            return self.send("preview", operation="registry/sync", data={})["challenge"]

    def test_expiry_and_session_switch(self):
        self.send("activity")
        with patch.dict(self.user, sid="3" * 64):
            with self.assertRaises(server.Refusal):
                self.send("activity")
        with self.assertRaises(server.Refusal):
            self.send("activity")
        self.window = self.unlock()
        self.clock.return_value += server.WINDOW_SECONDS
        with self.assertRaises(server.Refusal):
            self.send("activity")

    def test_revocation(self):
        for route in ("entry", "read", "activity", "preview", "overview"):
            challenge = self.preview()
            self.verify.return_value = False
            with self.assertRaisesRegex(server.Refusal, "expired"):
                self.send(route)
            self.verify.return_value = True
            self.assertNotIn(challenge, server.PENDING)
            with self.assertRaises(server.Refusal):
                self.send("activity")
            self.window = self.unlock()

    def test_denial_ends_other_tabs_and_challenges(self):
        original = self.window
        self.window = self.unlock()
        pending = self.preview()
        entry = self.send("entry")["challenge"]
        self.verify.return_value = False
        self.window, other = original, self.window
        with self.assertRaises(server.Refusal):
            self.send("activity")
        self.verify.return_value = True
        self.window = other
        with self.assertRaises(server.Refusal):
            self.send("activity")
        self.assertNotIn(pending, server.PENDING)
        self.assertNotIn(entry, server.PENDING)

    def test_preview_bound_to_window_and_purpose(self):
        challenge = self.preview()
        self.window = self.unlock()
        with self.assertRaises(server.Refusal):
            self.send("apply", challenge=challenge, assertion=self.assertion)
        with self.assertRaises(server.Refusal):
            self.send("unlock", challenge=self.preview(), assertion=self.assertion)
        with self.assertRaises(server.Refusal):
            self.send("apply", challenge=self.send("entry")["challenge"], assertion=self.assertion)
        self.audit.assert_not_called()

    def test_preview_expires(self):
        challenge = self.preview()
        self.clock.return_value += 121
        with self.assertRaisesRegex(server.Refusal, "expired"):
            self.send("apply", challenge=challenge, assertion=self.assertion)
        self.audit.assert_not_called()

    def test_lost_acknowledgement(self):
        challenge = self.preview()
        with patch.object(server, "broker", side_effect=TimeoutError) as broker:
            with self.assertRaisesRegex(server.Refusal, "Outcome unconfirmed") as caught:
                self.send("apply", challenge=challenge, assertion=self.assertion)
            request = broker.call_args.args[2]["requestId"]
            self.assertIn(request, str(caught.exception))
            self.audit.assert_called_with("ash", "registry/sync", request, "unconfirmed")
            with self.assertRaises(server.Refusal):
                self.send("apply", challenge=challenge, assertion=self.assertion)
            broker.assert_called_once()
