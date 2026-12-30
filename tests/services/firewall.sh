#!/usr/bin/env bash
# Run from the checkout. Creates disposable user/network namespaces only.
set -euo pipefail
rules=$(nix build --no-link --print-out-paths '.#nixosConfigurations.r640-0.config.environment.etc."arbor/services/ingress.nft".source')
nft=$(nix build --no-link --print-out-paths .#nixosConfigurations.r640-0.pkgs.nftables)
python=$(nix build --no-link --print-out-paths .#nixosConfigurations.r640-0.pkgs.python3)
export PATH="$nft/bin:$python/bin:$PATH"
unshare --user --map-root-user --net bash -seu -- "$rules" <<'NS'
ip link set lo up
ip link add lan0 type veth peer name client0
unshare --net sleep 120 &
client=$!
trap 'kill "$client" "${server:-}" 2>/dev/null || true' EXIT
peer() { nsenter --net --target "$client" -- "$@"; }
for _ in {1..100}; do
  [[ $(readlink /proc/"$client"/ns/net) != "$(readlink /proc/self/ns/net)" ]] && break
  sleep .02
done
ip link set client0 netns "$client"
ip addr add 192.168.10.1/24 dev lan0
ip addr add 100.110.27.100/32 dev lo
ip link set lan0 up
peer ip addr add 192.168.10.2/24 dev client0
peer ip link set client0 up
peer ip route add 100.110.27.100/32 via 192.168.10.1
python3 -m http.server 19096 --bind 0.0.0.0 >/dev/null 2>&1 &
server=$!
probe() { peer curl --noproxy '*' --max-time 1 -fs -o /dev/null "http://$1:19096/"; }
for _ in {1..50}; do probe 100.110.27.100 && break; sleep .05; done
probe 100.110.27.100
nft -f "$1"
nft -f "$1"
if probe 100.110.27.100; then echo "LAN reached Tailscale publication" >&2; exit 1; fi
probe 192.168.10.1
ip link set lan0 down
ip link set lan0 name tailscale0
ip link set tailscale0 up
probe 100.110.27.100
echo "Ingress guard blocked routed LAN traffic and preserved relay and tail access"
NS
