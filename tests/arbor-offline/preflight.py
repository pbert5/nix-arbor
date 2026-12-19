omega.wait_for_unit("multi-user.target")
omega.succeed("test $(ls /sys/class/net | wc -l) = 1 && test -d /sys/class/net/lo")
omega.fail("command -v nix")
guests = [(alpha, "192.168.1.1"), (beta, "192.168.1.2"), (gamma, "192.168.1.3")]

with subtest("VDE only, no external IPv4 or IPv6 route"):
    for guest, address in guests:
        guest.wait_for_unit("multi-user.target")
        guest.succeed("test -e /sys/class/net/lo && test -e /sys/class/net/eth1")
        guest.succeed("test $(ls /sys/class/net | wc -l) = 2")
        guest.succeed(f"ip -4 addr show dev eth1 | grep -F 'inet {address}/24 '")
        guest.succeed("test $(wc -l < /proc/swaps) = 1")
        guest.fail("command -v nix")
        for family, endpoint in [("-4", "203.0.113.7"), ("-6", "2001:db8:ffff::7")]:
            guest.succeed(f"ip {family} route show table all > /run/routes && ! grep -w default /run/routes")
            guest.succeed(
                f"rc=0; LC_ALL=C ip {family} route get {endpoint} >/run/probe 2>&1 || rc=$?; "
                'test "$rc" = 2 && grep -Fq "Network is unreachable" /run/probe'
            )
        print(f"ISOLATED {address} IPv4 IPv6")

with subtest("every peer reachable, including the unauthorized control"):
    for guest, address in guests:
        for _, peer in guests:
            if address != peer:
                guest.succeed(f"ping -n -c 1 -W 3 {peer}")
                print(f"REACHABLE {address} -> {peer}")
print("OFFLINE NETWORK PREFLIGHT PASSED")
