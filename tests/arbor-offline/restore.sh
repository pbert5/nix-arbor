# Disposable isolated NixOS test guests only.
set -euo pipefail
umask 077
ulimit -c 0
install -d -m700 /run/recovery
cd /run/recovery
node=$(cat /proc/sys/kernel/hostname)
exchange=/tmp/shared/recovery
trees=(arbor-bao arbor-bao-local arbor-delivery-private arbor-registry arbor-registry-transport)
units=(arbor-registry.service arbor-registry-transport.service arbor-bao-delivery.socket
       arbor-runtime-status.timer arbor-bao-refresh.timer)
fence=( "${units[@]}" arbor-bao-refresh.service demo.service auth.service )

key() {
    age-keygen -o "$1"
    age-keygen -y "$1" > "$exchange-$1.pub"
}
seal() { age -R "$exchange-$1.pub" > "$exchange-$2.age"; }
open_file() { age -d -i "$1" "$exchange-$2.age"; }

manifest() {
    systemctl cat arbor-bao.service
    cat /etc/arbor-bao-slots.json /etc/arbor-delivery.json /var/lib/arbor-bao-local/cluster
    for tree in "${trees[@]}"; do stat -c '%u %g %a' "/var/lib/$tree"; done
    python3 - "$1" <<'PY'
import json, sqlite3, subprocess, sys
db = sqlite3.connect("file:/var/lib/arbor-registry/registry.sqlite3?mode=ro", uri=True)
assert db.execute("pragma integrity_check").fetchone() == ("ok",)
state = json.loads(db.execute("select body from delivery_state where id=1").fetchone()[0])
assert state["sources"] and state["grants"]
if sys.argv[1] == "verify":
    assert all(g["status"] == "revoked" for g in state["grants"].values())
    for source in state["sources"].values():
        status = subprocess.check_output(["arbor-bao-local", "status", source["id"]])
        assert json.loads(status)["version"] == source["version"] > 0
for table in ("delivery_identity_pins", "delivery_history", "delivery_state", "delivery_observed"):
    rows = list(db.execute("select * from " + table + " order by rowid"))
    assert rows
    print(repr(rows))
PY
}

case "$1" in
prepare)
    key "$2-custodian"
    if [[ $2 == alpha ]]; then key cold; fi
    ;;
deposit)
    seal "$node-custodian" "$node-init" </run/custody
    rm /run/custody
    ;;
receive)
    open_file "$2-custodian" "$2-init" > "$2-init"
    jq -e '.keys_base64 | length == 3' "$2-init"
    rm "$exchange-$2-init.age"
    ;;
request)
    key "$node-return"
    ;;
release)
    jq -c '.keys_base64[:2]' "$2-init" | seal "$2-return" "$2-shares"
    ;;
unseal)
    touch /run/trusted-time
    for n in 0 1; do
        open_file "$node-return" "$node-shares" | jq -r ".[$n]" | arbor-bao-local unseal 3<&0 </dev/null
    done
    rm "$node-return" "$exchange-$node-shares.age"
    ;;
capture)
    [[ $node == alpha ]]
    systemctl stop arbor-runtime-status.timer arbor-bao-refresh.timer
    systemctl stop arbor-runtime-status.service arbor-registry.service
    systemctl stop arbor-registry-transport.service arbor-bao-delivery.socket
    systemctl stop 'arbor-bao-delivery@*.service' arbor-bao-refresh.service demo.service
    if [[ $2 == latest ]]; then
        systemctl stop auth.service
        for unit in "${fence[@]}"; do
            dir="/etc/systemd/system/$unit.d"
            mkdir -p "$dir"
            printf '[Unit]\nConditionPathExists=/run/recovery-cleared\n' > "$dir/recovery.conf"
        done
        systemctl daemon-reload
    fi
    systemctl stop arbor-bao.service
    [[ $(systemctl show arbor-bao.service -p Result --value) == success ]]
    if systemctl is-active --quiet "${units[@]}" arbor-bao.service demo.service \
        arbor-bao-refresh.service 'arbor-bao-delivery@*.service'; then exit 1; fi
    manifest capture > evidence
    tar --numeric-owner -cf bundle evidence -C /var/lib "${trees[@]}"
    seal cold "$2" <bundle
    if [[ $2 == latest ]]; then
        sha256sum <bundle | seal alpha-custodian watermark
    fi
    rm bundle evidence
    ;;
witness)
    open_file alpha-custodian watermark > watermark
    rm "$exchange-watermark.age"
    ;;
authorize)
    tar -cf - cold watermark | seal alpha-return authorization
    ;;
replace)
    [[ $node == alpha && ! -e /run/custody ]]
    open_file alpha-return authorization | tar -xf -
    rm alpha-return "$exchange-authorization.age"
    # A genuine previous export opens but fails the independent latest watermark.
    open_file cold earlier > candidate
    sha256sum <candidate > actual
    if cmp -s watermark actual; then exit 1; fi
    head -c -1 "$exchange-latest.age" > "$exchange-truncated.age"
    if open_file cold truncated > candidate; then exit 1; fi
    open_file cold latest > candidate
    sha256sum <candidate > actual
    cmp -s watermark actual
    rm cold actual watermark
    # Retire the only source. Keep its trees offline, outside all service paths.
    install -d -m700 /var/lib/retired-alpha
    for tree in "${trees[@]}"; do
        mv "/var/lib/$tree" /var/lib/retired-alpha/
        test ! -e "/var/lib/$tree"
    done
    tar --numeric-owner -xpf candidate -C /var/lib "${trees[@]}"
    tar -xf candidate evidence
    manifest capture > restored
    cmp -s evidence restored
    rm candidate evidence restored
    ;;
verify)
    [[ $node == alpha ]]
    if systemctl is-active --quiet "${fence[@]}"; then exit 1; fi
    manifest verify >/dev/null
    ;;
resume)
    for unit in "${fence[@]}"; do
        rm -f "/etc/systemd/system/$unit.d/recovery.conf"
    done
    systemctl daemon-reload
    systemctl start auth.service "${units[@]}"
    ;;
*) exit 1 ;;
esac
