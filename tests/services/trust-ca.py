"""Test offline enrollment using only the ephemeral identity check CA."""
import hashlib
from pathlib import Path
import ssl
import subprocess
import sys

root = Path("pki/Arbor-Home-CA.cer")
der = root.read_bytes()
digest = hashlib.sha256(der).digest()
folder = Path("guide")


def generate(source, fingerprint, success=False):
    result = subprocess.run(
        [sys.executable, sys.argv[1], source, folder, "--sha256", fingerprint],
        capture_output=True,
    )
    assert (result.returncode == 0) == success, result.stderr


leaf = Path("leaf.cer")
leaf.write_bytes(ssl.PEM_cert_to_DER_cert(Path("pki/r640-0/fullchain.pem").read_text()))
extra = Path("extra.cer")
extra.write_bytes(der + b"unexpected")
for invalid in [leaf, extra, Path("pki/signing-key.pem")]:
    generate(invalid, hashlib.sha256(invalid.read_bytes()).hexdigest())
generate(root, "00" * 32)
assert not folder.exists()
generate(root, digest.hex(":").upper(), success=True)
generate(root, digest.hex())
assert sorted(p.name for p in folder.iterdir()) == [
    "Arbor-Home-CA.cer", "arbor-home-ca.crt", "index.html",
]
assert (folder / root.name).read_bytes() == der
pem = (folder / "arbor-home-ca.crt").read_text()
assert ssl.PEM_cert_to_DER_cert(pem) == der
guide = (folder / "index.html").read_text()
assert digest.hex() in guide and digest.hex(":").upper() in guide
assert "PRIVATE KEY" not in guide and "{{" not in guide
assert 'href="Arbor-Home-CA.cer"' in guide
assert 'href="arbor-home-ca.crt"' in guide
assert 'href="data:' not in guide
