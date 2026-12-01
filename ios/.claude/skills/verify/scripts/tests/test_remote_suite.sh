#!/bin/bash
# Stub the remote transport, simulator and test driver. Never touches an actual device.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fixture="$tmp/repo"
bin="$tmp/bin"
mkdir -p "$fixture/ios/.claude/skills/verify/scripts" "$fixture/ios/scripts" "$bin"
cp "$here/../remote-suite.sh" "$fixture/ios/.claude/skills/verify/scripts/"
cat > "$bin/hostname" <<'STUB'
#!/bin/bash
echo "${STUB_HOST:-local}"
STUB
cat > "$bin/ios-remote" <<'STUB'
#!/bin/bash
echo "pull=$2" >> "$STUB_LOG"
shift 2
[[ "$1" == -- ]] || exit 99
shift
if [[ "$STUB_SCENARIO" != fallback ]]; then export STUB_HOST=remote SIM_VAULT_DIR=/fake/remote-vault; fi
exec "$@"
STUB
cat > "$bin/xcrun" <<'STUB'
#!/bin/bash
case "$2" in
  list) exit 0 ;;
  create) printf 'create=%s|%s|%s\n' "$3" "$4" "$5" >> "$STUB_LOG"; echo "owned-udid" ;;
  delete) printf 'delete=%s\n' "$3" >> "$STUB_LOG" ;;
  *) exit 99 ;;
esac
STUB
cat > "$bin/sim-vault" <<'STUB'
#!/bin/bash
if [[ "$3" == "DD iPhone 18 Pro" || "$3" == "DD iPad Pro 11" ]]; then
  if [[ "$STUB_SCENARIO" == missing ]]; then
    echo '{"ok":true,"count":0,"devices":[],"archive":{"exists":false}}'
  else
    echo '{"ok":true,"count":0,"devices":[],"archive":{"runtime":"com.apple.CoreSimulator.SimRuntime.iOS-27-2"}}'
  fi
elif grep -q '^delete=' "$STUB_LOG"; then
  echo '{"ok":true,"count":0,"udid":null,"state":null,"leases":[]}'
elif [[ "$STUB_SCENARIO" == lease ]]; then
  echo '{"ok":true,"count":1,"udid":"owned-udid","state":"Shutdown","leases":[{"owner":"other"}]}'
elif [[ "$STUB_SCENARIO" == mismatch ]]; then
  echo '{"ok":true,"count":1,"udid":"other-udid","state":"Shutdown","leases":[]}'
else
  echo '{"ok":true,"count":1,"udid":"owned-udid","state":"Shutdown","leases":[]}'
fi
STUB
cat > "$fixture/ios/scripts/uitest.sh" <<'STUB'
#!/bin/bash
if [[ "$1" == down ]]; then echo "down=$2" >> "$STUB_LOG"; exit 0; fi
printf 'test=%s|%s\n' "$1" "$2" >> "$STUB_LOG"
printf 'shots=%s\n' "$TEST_RUNNER_DAYDO_SHOTS" >> "$STUB_LOG"
echo "test output"
[[ "$STUB_SCENARIO" != failure ]] || exit 65
STUB
chmod +x "$bin/"* "$fixture/ios/scripts/uitest.sh"
run() {
  scenario="$1"; expected="$2"; platform="${3:-ipad}"
  trace="$tmp/$scenario.trace"
  : > "$trace"
  # The host shell's toolchain may otherwise reset PATH.
  test "$(env -u BASH_ENV PATH="$bin:/usr/bin:/bin" bash --noprofile --norc -c 'command -v xcrun')" = "$bin/xcrun"
  rc=0
  env -u BASH_ENV -u SIM_VAULT_DIR -u STUB_HOST PATH="$bin:/usr/bin:/bin" STUB_LOG="$trace" STUB_SCENARIO="$scenario" \
    bash --noprofile --norc "$fixture/ios/.claude/skills/verify/scripts/remote-suite.sh" "$platform" ".agent-work/$scenario" -only-testing:Example > "$tmp/$scenario.out" 2>&1 || rc=$?
  if [[ "$rc" != "$expected" ]]; then cat "$tmp/$scenario.out"; echo "$scenario: expected $expected, got $rc"; exit 1; fi
  echo "$scenario: rc=$rc"
}
absent() {
  if grep -q "$1" "$2"; then echo "unexpected simulator operation in $2"; exit 1; fi
}
run success 0 iphone
grep -q '^create=DD tmp.*|com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro|com.apple.CoreSimulator.SimRuntime.iOS-27-2' "$tmp/success.trace"
grep -q '^test=DD tmp.*|-only-testing:Example' "$tmp/success.trace"
grep -q '^delete=owned-udid' "$tmp/success.trace"
grep -q '^shots=.*\.agent-work/success/shots' "$tmp/success.trace"
run failure 65
grep -q '^create=DD tmp.*|com.apple.CoreSimulator.SimDeviceType.iPad-Pro-11-inch-M5-12GB|' "$tmp/failure.trace"
grep -q '^delete=owned-udid' "$tmp/failure.trace"
run fallback 75
absent '^create=' "$tmp/fallback.trace"
run lease 8
absent '^delete=' "$tmp/lease.trace"
run mismatch 8
absent '^delete=' "$tmp/mismatch.trace"
run missing 1
absent '^create=' "$tmp/missing.trace"
echo "remote-suite stub tests passed (no simulator created)"
