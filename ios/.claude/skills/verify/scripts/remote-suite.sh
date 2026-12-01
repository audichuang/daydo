#!/bin/bash
# Remote-only DD temporary simulator suite. The existing uitest.sh owns locks and leases.
set -euo pipefail
root="$(cd "$(dirname "$0")/../../../../.." && pwd -P)"
cd "$root"
self="ios/.claude/skills/verify/scripts/remote-suite.sh"
die() { echo "remote-suite: $*" >&2; exit 2; }
host() { hostname -s | tr '[:upper:]' '[:lower:]'; }
valid_evidence() {
  case "$1" in
    .agent-work/*) [[ "$1" != .agent-work/ && "/$1/" != *"/../"* && "/$1/" != *"/./"* ]] ;;
    *) return 1 ;;
  esac
}

if [[ "${1:-}" == "--child" ]]; then
  shift
  local_host="$1"; name="$2"; device_type="$3"; runtime="$4"; evidence="$5"; shift 5
  # ios-remote can fall back to local after the initial availability check.
  if [[ "$(host)" == "$local_host" || -z "${SIM_VAULT_DIR:-}" ]]; then
    echo "remote-suite: remote unavailable; no simulator created (run the resident suite locally if desired)" >&2
    exit 75
  fi
  [[ "$name" == "DD tmp "* ]] || die "not a temporary DD simulator"
  valid_evidence "$evidence" || die "evidence must be below .agent-work"
  [[ ! -e "$evidence/test.log" ]] || die "evidence directory already used; choose a fresh path"
  mkdir -p "$evidence/shots"
  devices="$(xcrun simctl list devices available)"
  if printf '%s\n' "$devices" | grep -F "$name" >/dev/null; then die "temporary simulator name already in use"; fi
  udid="$(xcrun simctl create "$name" "$device_type" "$runtime")"
  printf '%s\n' "$udid" > "$evidence/udid"
  echo "remote-suite: created $name ($udid), log=$evidence/test.log"

  # Invoked by the EXIT trap.
  # shellcheck disable=SC2329
  cleanup() {
    rc=$?
    trap - EXIT
    set +e
    ios/scripts/uitest.sh down "$name" > "$evidence/cleanup.log" 2>&1
    sim-vault status --json "$name" > "$evidence/status.json" 2>> "$evidence/cleanup.log"
    if python3 -I -c 'import json,sys
d=json.load(open(sys.argv[1]))
sys.exit(0 if d.get("ok") and d.get("count")==1 and d.get("udid")==sys.argv[2] and not d.get("leases") and d.get("state")=="Shutdown" else 1)' "$evidence/status.json" "$udid"; then
      if xcrun simctl delete "$udid" >> "$evidence/cleanup.log" 2>&1 &&
        sim-vault status --json "$name" > "$evidence/status-after-delete.json" &&
        python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d.get("ok") and d.get("count")==0 and not d.get("leases") else 1)' "$evidence/status-after-delete.json"; then
        echo "remote-suite: cleaned $udid (test rc=$rc)"
        exit "$rc"
      fi
    fi
    echo "remote-suite: cleanup not confirmed for $udid; inspect $evidence/cleanup.log (test rc=$rc)" >&2
    [[ "$rc" != 0 ]] && exit "$rc"
    exit 8
  }
  trap cleanup EXIT
  TEST_RUNNER_DAYDO_SHOTS="$root/$evidence/shots" ios/scripts/uitest.sh "$name" "$@" > "$evidence/test.log" 2>&1
  exit 0
fi

if [[ $# -lt 2 || "${1:-}" == "--help" ]]; then
  echo "usage: remote-suite.sh iphone|ipad .agent-work/<unique-topic> [xcodebuild test arguments...]"
  echo "Uses ios-remote; exit 75 if remote unavailable (never creates a local temp)."
  [[ "${1:-}" == "--help" ]] && exit 0
  exit 2
fi
platform="$1"; evidence="$2"; shift 2
valid_evidence "$evidence" || die "evidence must be below .agent-work"
[[ ! -e "$evidence/test.log" ]] || die "evidence directory already used; choose a fresh path"
# The current DD resident device types; the runtime is read from the resident/its archive.
case "$platform" in
  iphone) resident="DD iPhone 18 Pro"; type="com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro" ;;
  ipad) resident="DD iPad Pro 11"; type="com.apple.CoreSimulator.SimDeviceType.iPad-Pro-11-inch-M5-12GB" ;;
  *) die "expected iphone or ipad" ;;
esac
status="$(sim-vault status --json "$resident")"
runtime="$(printf '%s' "$status" | python3 -I -c 'import json,sys
d=json.load(sys.stdin)
if not d.get("ok") or d.get("count",0)>1: sys.exit(1)
devs=d.get("devices") or []
r=devs[0].get("runtime") if len(devs)==1 else (d.get("archive") or {}).get("runtime")
if not r: sys.exit("no resident runtime recorded")
print(r)')"
name="DD tmp remote-$platform-$(date +%Y%m%d-%H%M%S)-$$"
exec ios-remote --pull "$evidence" -- bash "$self" --child "$(host)" "$name" "$type" "$runtime" "$evidence" "$@"
