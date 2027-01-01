"""Install the locked Gitea OAuth2 source without passing the secret in argv."""

import json
import os
import re
import sqlite3
import sys
import time
from contextlib import closing
from pathlib import Path


def stage_source(database, issuer, secret, owner):
    if not re.fullmatch(r"[A-Za-z0-9_-]{64}", secret) or not re.fullmatch(r"[0-9a-f]{64}", owner):
        raise ValueError("Invalid Authentik client credential or owner subject")
    legacy = {
        "Provider": "openidConnect",
        "ClientID": "arbor-gitea",
        "ClientSecret": secret,
        "OpenIDConnectAutoDiscoveryURL": issuer + ".well-known/openid-configuration",
        "Scopes": ["openid", "profile", "email"],
    }
    config = {**legacy, "GroupClaimName": "arbor_developer_roles", "AdminGroup": "arbor-developer-admin"}
    legacy_owner = {**legacy, "RequiredClaimName": "sub", "RequiredClaimValue": owner}
    owner_only = {**config, "RequiredClaimName": "sub", "RequiredClaimValue": owner}
    # Gitea 28.4.0 type 6 binds OAuth2 users to a login source and the OIDC sub.
    # Start owner-only because Gitea grants its first user administration.
    # Relax the source only after that exact Authentik account exists as admin.
    with closing(sqlite3.connect(database)) as conn, conn:
        conn.execute("BEGIN IMMEDIATE")
        sources = conn.execute(
            "SELECT id, type, name, is_active, is_sync_enabled, two_factor_policy, cfg FROM login_source"
        ).fetchall()
        if sources:
            if len(sources) != 1 or sources[0][1:6] != (6, "Authentik", 1, 0, ""):
                raise ValueError("Review the existing Gitea authentication source")
            source_id, *_, saved = sources[0]
            saved_config = json.loads(saved)
            if saved_config not in (config, owner_only, legacy, legacy_owner):
                raise ValueError("Review the existing Gitea authentication source")
            has_owner = conn.execute(
                """SELECT 1 FROM "user"
                   WHERE login_type = 6 AND login_source = ? AND login_name = ?
                         AND is_admin = 1 AND is_active = 1 AND prohibit_login = 0""",
                (source_id, owner),
            ).fetchone()
            desired = config if has_owner else owner_only
            if saved_config != desired:
                conn.execute("UPDATE login_source SET cfg = ?, updated_unix = ? WHERE id = ?",
                             (json.dumps(desired), int(time.time()), source_id))
            return
        if conn.execute('SELECT 1 FROM "user" LIMIT 1').fetchone():
            raise ValueError("Review the existing Gitea account database before bootstrapping")
        now = int(time.time())
        conn.execute(
            """INSERT INTO login_source
               (type, name, is_active, is_sync_enabled, two_factor_policy, cfg, created_unix, updated_unix)
               VALUES (6, 'Authentik', 1, 0, '', ?, ?, ?)""",
            (json.dumps(owner_only), now, now),
        )


if __name__ == "__main__":
    credentials = Path(os.environ["CREDENTIALS_DIRECTORY"])
    stage_source(
        sys.argv[1], sys.argv[2], (credentials / "oidc-secret").read_text().strip(),
        (credentials / "oidc-owner").read_text().strip(),
    )
