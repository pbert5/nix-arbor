"""Run with python3 -B apps/media/bootstrap/requests_test.py."""

import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import common

import requests_stack as stack


class SeerrRecovery(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.state = Path(directory.name)
        for module in (stack, common):
            self.enterContext(patch.object(module, "STATE", self.state))
        self.docker = self.enterContext(
            patch.object(stack.subprocess, "check_output", return_value="key")
        )
        self.owner = {"id": 1, "email": stack.OWNER, "jellyfinUsername": "arbor"}
        self.settings = {"initialized": False, "mediaServerType": 4}
        self.password = None
        self.writes = []
        self.enterContext(patch.object(stack, "request", self.request))

    def request(self, app, method, path, data=None, headers=None):
        self.assertEqual(app, "seerr")
        if path == "/api/v1/settings/public":
            return 200, self.settings, {}
        if path == "/api/v1/settings/initialize":
            self.assertEqual(headers, {"Cookie": "owner"})
            self.settings["initialized"] = True
            return 200, self.settings, {}
        self.assertEqual(headers, {"X-Api-Key": "key"})
        if path == "/api/v1/auth/me":
            return 200, self.owner, {}
        self.assertEqual(path, "/api/v1/user/1/settings/password")
        if method == "GET":
            return 200, {"hasPassword": self.password is not None}, {}
        self.password = data["newPassword"]
        self.writes.append(self.password)
        return 204, "", {}

    def test_interrupted_handoff(self):
        def interrupt():
            self.settings["mediaServerType"] = 2
            raise ConnectionError()

        with (
            patch.object(stack, "_setup_seerr", interrupt),
            self.assertRaises(ConnectionError),
        ):
            stack._provision_seerr()
        original = (self.state / "seerr-owner").read_text()
        # Simulate another interruption after setting the password.
        with (
            patch.object(stack, "_owner", side_effect=ConnectionError),
            self.assertRaises(ConnectionError),
        ):
            stack._provision_seerr()
        with patch.object(stack, "_owner", return_value="owner"):
            stack._provision_seerr()
        self.assertTrue(self.settings["initialized"])
        self.assertEqual(self.writes, [original])

    def test_unmanaged_setup(self):
        self.settings["mediaServerType"] = 2
        with self.assertRaises(RuntimeError):
            stack._provision_seerr()
        self.docker.assert_not_called()
        common.secret("seerr-owner")
        self.owner["email"] = "another@example.invalid"
        with self.assertRaises(RuntimeError):
            stack._provision_seerr()
        self.assertEqual(self.writes, [])


if __name__ == "__main__":
    unittest.main()
