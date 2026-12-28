#!/usr/bin/env bash
# Runs the Mac tests in a temporary macOS virtual machine, so they don't take
# over the screen. Builds on this Mac, copies the build into a clone of a Tart
# image, runs the tests there, and always deletes the clone. See scripts/README.md.
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
usage: test_in_vm.sh [xcodebuild test options]

  test_in_vm.sh                                             the whole Mac suite
  test_in_vm.sh -only-testing:TaskMenuTests/AppStateTests   one test class

Environment:
  TASKMENU_VM_IMAGE   Tart image to clone; it is never started or changed (default: hs2-golden).
  TASKMENU_VM_CACHE   Folder for the build and the results (default: ~/Library/Caches/TaskMenu-vm).
  TASKMENU_VM_WAIT    Minutes to wait while another virtual machine runs (default: 20).
EOF
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
esac

image="${TASKMENU_VM_IMAGE:-hs2-golden}"
wait_minutes="${TASKMENU_VM_WAIT:-20}"
start_free_gb=15
stop_free_gb=10

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
# One folder per checkout, outside ~/Documents, which iCloud may sync.
cache_root="${TASKMENU_VM_CACHE:-$HOME/Library/Caches/TaskMenu-vm}"
cache="$cache_root/$(printf '%s' "$repo_root" | shasum | cut -c1-8)"
results="$cache/results/$(date +%Y%m%d-%H%M%S)-$$"
vm_prefix="taskmenu-test-"
vm="$vm_prefix$$"
lock="$cache_root/vm.lock"
guest_share="/Volumes/My Shared Files/run"

# Classes that open no window. They run beside the rest, in the same virtual
# machine, to save time. A class missing here still runs, with the rest.
windowless_classes=(
  AccountKeychainMigrationTests AccountOfflineStoreTests AlertServiceTests AppStateAccountsTests
  AppStateBehaviorTests AppStateMultiAccountOfflineTests AppStateOfflineEditTests
  AppStateReplayTests AppStateSavedTasksHandOffTests AppStateSignOutWithQueueTests AppStateTaskCacheTests
  AppStateTaskListManagementTests AppStateTests AppStateWidgetPublishingTests
  BulkMoveAcrossAccountsTests CompleteTaskIntentTests DateFormattingTests DemoModeTests DistributionChannelTests
  DueDateNotificationServiceTests GoogleAccountKeychainTests
  GoogleAccountListUpgradeTests GoogleAccountStoreTests KeychainServiceItemTests
  GoogleAuthServiceAccountTests GoogleAuthServiceTests GoogleTasksAPIBehaviorTests
  GoogleTasksAPILiveTests GoogleTasksAPITests KeychainServiceTests MetricKitPayloadStoreTests
  PendingEditPresentationTests PendingEditQueueTests PendingEditStoreTests SavedViewTests
  SearchFilterTests SettingsSyncTests SettingsTextTests SideBySidePanesTests SystemNetworkPathMonitorTests TaskCacheStoreTests
  TaskItemModelTests TaskLayoutTierTests TaskListManagementAcrossAccountsTests
  TaskListPickerTests TaskWidgetAccountLookTests TaskWidgetDeepLinkRoutingTests
  TaskWidgetDeepLinkTests TaskWidgetIntentMetadataTests TaskWidgetProjectionTests
  TaskWidgetProviderTests TaskWidgetSavedViewTests TaskWidgetSnapshotStoreTests
  WidgetAccountKeychainTests WidgetGoogleAccessTokenProviderTests WidgetKeychainMigrationTests
  WidgetMultiAccountTests
)

log() { echo "test_in_vm: $*" >&2; }
die() { log "$*"; exit 1; }
free_gb() { df -g "$HOME" | awk 'END { print $4 }'; }
need_free_gb() {
  local free; free="$(free_gb)"
  (( free >= $1 )) || die "only $free GB free on this Mac's disk; $1 GB are needed"
}

cloned=0
locked=0
tart_pid=""

# shellcheck disable=SC2329 # Called by the trap.
# Deletes the clone, and only the clone, however the script ends.
cleanup() {
  local rc=$?
  trap - EXIT
  trap '' INT TERM HUP
  if (( cloned )); then
    log "deleting $vm"
    if [[ -n "$tart_pid" ]] && kill -0 "$tart_pid" 2>/dev/null; then
      tart stop "$vm" --timeout 30 >/dev/null 2>&1 || true
      # Still booting, or stuck: end our own `tart run`.
      kill "$tart_pid" 2>/dev/null || true
      for _ in {1..20}; do kill -0 "$tart_pid" 2>/dev/null || break; sleep 0.5; done
    fi
    tart delete "$vm" >/dev/null 2>&1 || log "could not delete $vm; run: tart delete $vm"
  fi
  rm -rf "$results/share"
  (( locked )) && rm -f "$lock"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

command -v tart >/dev/null || die "Tart is not installed (https://tart.run)"
need_free_gb "$start_free_gb"
mkdir -p "$results/share"
# Results are about 100 MB for a full run.
find "$cache/results" -mindepth 1 -maxdepth 1 -mtime +7 -exec rm -rf {} +

log "building (log: $results/build.log)"
# The virtual machine must not get real credentials: settings given here win
# over Config.xcconfig, which stays as it is. Nothing is signed.
xcodebuild build-for-testing -project "$repo_root/TaskMenu.xcodeproj" -scheme TaskMenu \
  -configuration Debug -destination 'platform=macOS' -derivedDataPath "$cache/DerivedData" \
  CODE_SIGNING_ALLOWED=NO DEVELOPMENT_TEAM=YOUR_TEAM_ID \
  GOOGLE_CLIENT_ID=your-client-id.apps.googleusercontent.com \
  GOOGLE_REDIRECT_SCHEME=com.googleusercontent.apps.your-client-id \
  >"$results/build.log" 2>&1 &
if ! wait $!; then
  grep -E 'error:|BUILD FAILED' "$results/build.log" | sort -u | tail -20 >&2 || true
  die "the build failed"
fi
products="$cache/DerivedData/Build/Products"
# The newest, in case an older SDK left another one.
xctestrun="$(cd "$products" && find . -maxdepth 1 -name '*.xctestrun' -exec ls -t {} + | head -1)"
# One tar file: the shared folder breaks the symbolic links inside bundles.
COPYFILE_DISABLE=1 tar -C "$products" -cf "$results/share/products.tar" \
  Debug "$xctestrun"

# One virtual machine at a time. This looks at processes, because `tart list`
# can break the start of a virtual machine that is booting.
waited=0
while :; do
  # A run of this script that was killed outright leaves its clone running.
  for old in $(pgrep -fl '(^|/)tart run ' | sed -n "s/.* run \(${vm_prefix}[0-9]*\) .*/\1/p"); do
    kill -0 "${old#"$vm_prefix"}" 2>/dev/null && continue
    log "stopping $old, left by an earlier run"
    tart stop "$old" --timeout 30 >/dev/null 2>&1 || true
  done
  if ! pgrep -f '(^|/)tart run ' >/dev/null; then
    # A symbolic link to our process ID: made in one step, and a lock left by a
    # dead process can be told apart.
    if ln -s "$$" "$lock" 2>/dev/null; then locked=1; break; fi
    holder="$(readlink "$lock" 2>/dev/null || true)"
    if [[ -n "$holder" ]] && ! kill -0 "$holder" 2>/dev/null; then rm -f "$lock"; continue; fi
  fi
  (( waited == 0 )) && log "waiting for another virtual machine to finish"
  (( waited >= wait_minutes * 60 )) && die "another virtual machine is still running"
  sleep 5; waited=$(( waited + 5 ))
done

# Clones left by a run that was killed outright.
vms="$(tart list --source local --quiet)"
for old in $(grep "^${vm_prefix}[0-9]*$" <<<"$vms" || true); do
  kill -0 "${old#"$vm_prefix"}" 2>/dev/null && continue
  log "deleting $old, left by an earlier run"
  tart delete "$old" >/dev/null || true
done
grep -qx "$image" <<<"$vms" || die "no Tart image named $image; set TASKMENU_VM_IMAGE"

need_free_gb "$start_free_gb"
log "starting $vm, a temporary clone of $image"
cloned=1
tart clone "$image" "$vm"
# In its own session, so the caller's process cleanup can't stop it halfway.
perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV or die "exec: $!"' -- \
  tart run "$vm" --no-graphics --no-audio --no-clipboard --dir="run:$results/share" \
  </dev/null >"$results/vm.log" 2>&1 &
tart_pid=$!
boot_start=$SECONDS
until tart exec "$vm" true >/dev/null 2>&1; do
  kill -0 "$tart_pid" 2>/dev/null || die "the virtual machine stopped: $(tail -1 "$results/vm.log")"
  (( SECONDS - boot_start < 180 )) || die "the virtual machine did not answer in 3 minutes"
  sleep 1
done

tart exec "$vm" sh -c "mkdir -p ~/tm/Products && tar -C ~/tm/Products -xpf '$guest_share/products.tar'"
cat >"$results/share/run.sh" <<'EOF'
#!/bin/bash
# In the virtual machine: run.sh <name> [xcodebuild options]
name="$1"; shift
share="/Volumes/My Shared Files/run"
cd ~/tm || exit 2
xcodebuild test-without-building -xctestrun Products/*.xctestrun \
  -destination 'platform=macOS' -parallel-testing-enabled NO \
  -resultBundlePath "$name.xcresult" "$@" >"$share/$name.log" 2>&1
rc=$?
tar -cf "$share/$name.tar" "$name.xcresult"
exit "$rc"
EOF

names=()
pids=()
run_part() {
  local name="$1"; shift
  tart exec "$vm" bash "$guest_share/run.sh" "$name" "$@" >/dev/null 2>&1 &
  names+=("$name"); pids+=("$!")
}
log "running the tests"
if (( $# )); then
  run_part tests "$@"
else
  run_part windowless "${windowless_classes[@]/#/-only-testing:TaskMenuTests/}"
  run_part windows "${windowless_classes[@]/#/-skip-testing:TaskMenuTests/}"
fi

running() { local p; for p in "${pids[@]}"; do kill -0 "$p" 2>/dev/null && return 0; done; return 1; }
while running; do need_free_gb "$stop_free_gb"; sleep 2; done

failed=0
for i in "${!names[@]}"; do
  name="${names[$i]}"
  rc=0; wait "${pids[$i]}" || rc=$?
  (( rc == 0 )) || failed=1
  if [[ -f "$results/share/$name.tar" ]]; then
    tar -C "$results" -xf "$results/share/$name.tar" || failed=1
  fi
  if [[ -f "$results/share/$name.log" ]]; then mv "$results/share/$name.log" "$results/"; fi
  summary="$(grep -E '^[[:space:]]*Executed [0-9]+ test' "$results/$name.log" 2>/dev/null | tail -1 || true)"
  # No tests at all, such as after a misspelled class name, is not a pass.
  if [[ -z "$summary" || "$summary" =~ Executed\ 0\ tests ]]; then failed=1; fi
  echo "$name: ${summary:-no test results (see $results/$name.log)}"
  if (( rc != 0 )); then
    grep -E '^/.*: error: ' "$results/$name.log" | sort -u || true
  fi
done
echo "Results: $results"
(( failed == 0 )) && echo "PASSED" || echo "FAILED"
exit "$failed"
