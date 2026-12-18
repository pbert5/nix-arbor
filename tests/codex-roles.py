"""Run with python3 tests/codex-roles.py (Python 3.11+)."""

import os
from pathlib import Path
import subprocess
import tempfile
import tomllib
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
ROLES = ROOT / "codex/roles"
HELPER = ROOT / "scripts/codex-roles"
BASE = "b3fbd6cdf7c6524b11c82665f6e8a61364006bf0"


class RoleTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name) / "personal codex"
        self.dest = self.home / "agents"

    def helper(self, mode, expected=0):
        result = subprocess.run(
            [HELPER, mode], env=dict(os.environ, CODEX_HOME=str(self.home)),
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
        return result.stdout + result.stderr

    def test_registrations_and_routing(self):
        project = ROOT / ".codex"
        agents = tomllib.loads((project / "config.toml").read_text())["agents"]
        self.assertEqual(agents["max_concurrent_threads_per_session"], 6)
        registered = {name: project / cfg["config_file"]
                      for name, cfg in agents.items() if isinstance(cfg, dict)}
        self.assertEqual(set(registered), {"nix-specialist", "integration-test",
                                           "ci-discrepancy-consultant"})
        self.assertEqual(set(registered.values()), set((project / "agents").glob("*.toml")))
        for name, path in registered.items():
            self.assertEqual(path.stem, name)
        for path in [*registered.values(), *ROLES.glob("*.toml")]:
            role = tomllib.loads(path.read_text())
            self.assertEqual(role["name"], path.stem)
            self.assertTrue(role["developer_instructions"].strip())
            self.assertFalse({"model", "model_reasoning_effort"} & role.keys())
            for cfg in (agents, role.get("agents", {})):
                self.assertFalse({"default_subagent_model",
                                  "default_subagent_reasoning_effort"} & cfg.keys())

    def test_install_and_conflicts(self):
        self.helper("--check", 1)
        self.assertFalse(self.home.exists())
        self.helper("--install")
        self.helper("--check")
        owner = self.dest / "workstream-owner.toml"
        owner.write_text("# custom\n")
        missing = self.dest / "integration-reviewer.toml"
        missing.unlink()
        for mode in ("--install", "--migrate"):
            self.assertIn("conflict", self.helper(mode, 1))
            self.assertFalse(missing.exists())
            self.assertEqual(owner.read_text(), "# custom\n")
        owner.unlink()
        owner.symlink_to(self.home / "absent")
        self.helper("--migrate", 1)
        self.assertFalse(owner.exists())
        self.assertTrue(owner.is_symlink())

    def stock_templates(self):
        if subprocess.run(["git", "cat-file", "-e", BASE], cwd=ROOT,
                          capture_output=True).returncode:
            self.skipTest("migration fixture needs the pre-migration Git commit")
        self.dest.mkdir(parents=True)
        originals = {}
        for template in ROLES.glob("*.toml"):
            data = subprocess.check_output(
                ["git", "show", f"{BASE}:codex/roles/{template.name}"], cwd=ROOT)
            originals[template.name] = data
            (self.dest / template.name).write_bytes(data)
            (self.dest / template.name).chmod(0o600)
        return originals

    def test_stock_migration(self):
        originals = self.stock_templates()
        self.helper("--install", 1)
        self.helper("--check", 1)
        self.helper("--migrate")
        self.helper("--check")
        self.helper("--migrate")
        backup, = self.home.glob("roles-backup.*")
        for name, data in originals.items():
            for path in (backup / name, self.dest / name):
                self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            self.assertEqual((backup / name).read_bytes(), data)
            self.assertEqual((self.dest / name).read_bytes(), (ROLES / name).read_bytes())

    def test_concurrent_edit(self):
        originals = self.stock_templates()
        target = self.dest / "workstream-owner.toml"
        for command in ("install", "ln"):
            with self.subTest(during=command):
                target.write_bytes(originals[target.name])
                wrapper = self.home / command
                wrapper.write_text(f"""#!/usr/bin/env bash
set -eu
if [[ "$*" == *workstream-owner.toml* ]]; then
  printf '# concurrent edit' > "$CODEX_HOME/agents/workstream-owner.toml"
fi
PATH=${{PATH#*:}} exec {command} "$@"
""")
                wrapper.chmod(0o700)
                with patch.dict(os.environ, PATH=f"{self.home}:{os.environ['PATH']}"):
                    self.assertIn("changed during migration", self.helper("--migrate", 1))
                self.assertEqual(target.read_text(), "# concurrent edit")
                wrapper.unlink()


if __name__ == "__main__":
    unittest.main()
