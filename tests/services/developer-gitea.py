"""Exercise Gitea OAuth source upgrades in a disposable database."""
import json
import runpy
import sqlite3
import sys

stage = runpy.run_path(sys.argv[1])["stage_source"]
database = "test-gitea.db"
issuer = "https://auth.example.invalid/application/o/gitea/"
owner = "1" * 64


def provision():
    stage(database, issuer, "2" * 64, owner)
    return json.loads(db.execute("SELECT cfg FROM login_source").fetchone()[0])


def replace(config):
    with db:
        db.execute("UPDATE login_source SET cfg=?", (json.dumps(config),))


db = sqlite3.connect(database)
db.executescript("""
    CREATE TABLE login_source(id INTEGER PRIMARY KEY, type, name, is_active,
        is_sync_enabled, two_factor_policy, cfg, created_unix, updated_unix);
    CREATE TABLE user(login_type, login_source, login_name, is_admin, is_active, prohibit_login);
""")
initial = provision()
assert initial["RequiredClaimName"] == "sub" and initial["RequiredClaimValue"] == owner
assert initial["GroupClaimName"] == "arbor_developer_roles"
assert initial["AdminGroup"] == "arbor-developer-admin"
legacy = {k: v for k, v in initial.items() if k not in ("AdminGroup", "GroupClaimName")}
replace(legacy)
assert provision() == initial
with db:
    db.execute("INSERT INTO user VALUES(6, 1, ?, 1, 1, 0)", ("3" * 64,))
assert provision() == initial
with db:
    db.execute("INSERT INTO user VALUES(6, 1, ?, 1, 1, 0)", (owner,))
opened = provision()
assert "RequiredClaimName" not in opened and opened["AdminGroup"] == initial["AdminGroup"]
for column, invalid, restored in (
        ("is_admin", 0, 1), ("is_active", 0, 1), ("prohibit_login", 1, 0),
        ("login_source", 2, 1), ("login_type", 1, 6)):
    with db:
        db.execute(f"UPDATE user SET {column} = ? WHERE login_name = ?", (invalid, owner))
    assert provision() == initial
    with db:
        db.execute(f"UPDATE user SET {column} = ? WHERE login_name = ?", (restored, owner))
    assert provision() == opened
replace({k: v for k, v in legacy.items() if not k.startswith("RequiredClaim")})
assert provision() == provision() == opened
replace({**opened, "AdminGroup": "other"})
try:
    provision()
except ValueError as exc:
    assert "Review the existing" in str(exc)
else:
    raise AssertionError("Replaced a custom Gitea admin role")
