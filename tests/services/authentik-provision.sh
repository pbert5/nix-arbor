#!/usr/bin/env bash
set -euo pipefail
mkdir -p test-bin
export PATH="$PWD/test-bin:$PATH"
cat > test-bin/docker <<'SH'
#!/usr/bin/env bash
set -eu
case $1 in
  inspect)
    case $(cat step) in
      0) exit 1 ;; # Docker unit started, no container yet
      1) echo starting ;;
      2) if [[ ${!#} == arbor-authentik-server ]]; then echo starting; else echo healthy; fi ;;
      *) echo healthy ;;
    esac ;;
  exec)
    [[ "$*" == *"-e ARBOR_WEB_APPS -e ARBOR_HOMELABLE_URL -e ARBOR_USERS"* ]]
    echo "$(cat step)" >> attempts
    grep -qx 'bootstrap' # input must be reopened on every retry
    [[ $(cat step) -ge 4 ]] ;; # healthy, flows still pending on first attempt
  *) exit 2 ;;
esac
SH
cat > test-bin/sleep <<'SH'
#!/usr/bin/env bash
set -eu
test ! -e homepage-installed
echo $(( $(cat step) + 1 )) > step
SH
sed -i "1c#!$BASH" test-bin/{docker,sleep}
chmod +x test-bin/{docker,sleep}
echo bootstrap > fixture
echo 0 > step
bash "$1" fixture
test ! -e homepage-installed
diff -u <(printf '3\n4\n') attempts
