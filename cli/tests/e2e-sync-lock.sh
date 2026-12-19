#!/bin/bash
# One sync per project: a second run refuses while the first holds the lock, a
# lock whose holder is gone is taken over, and no run leaves one behind.
set -euo pipefail
unset CI
REPO="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
REPO="$(cd "$REPO" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/runtime"
cp -R "$REPO/cli" "$REPO/engine" "$TMP/runtime/"
CLI="$TMP/runtime/cli/intelligence"
VERSION="$(tr -d ' \r\n' < "$REPO/engine/VERSION")"
PROJECT="$TMP/project"
LOCK="$PROJECT/.intelligence/sync.lock"
fail=0
checks=0
check() { checks=$((checks + 1)); if ! "$@"; then echo "FAIL: $*"; printf '%s\n' "$OUTPUT" | tail -5; fail=1; fi; }
has() { grep -qF -- "$1" <<< "$OUTPUT"; }
run() {
    RC=0
    OUTPUT="$(cd "$PROJECT" && bash "$CLI" sync "$@" 2>&1)" || RC=$?
}

mkdir -p "$PROJECT/intelligence/rules" "$PROJECT/intelligence/adapters"
cat > "$PROJECT/intelligence.yaml" <<EOF
schema_version: "$VERSION"
project:
  name: lock-test
sources:
  rules:
    - intelligence/rules
targets:
  agents:
    enabled: true
    output: AGENTS.md
  claude:
    enabled: true
    output: .claude
EOF
printf '%s\n' '---' 'description: Base' '---' 'Alpha' > "$PROJECT/intelligence/rules/base.md"

echo '== a sync takes the lock and releases it =='
run --force
check test "$RC" -eq 0
check test ! -e "$LOCK"
check test -f "$PROJECT/AGENTS.md"

echo '== a live holder refuses a second run and keeps everything as it was =='
mkdir -p "$LOCK"
printf '%s %s %s\n' "$$" "${HOSTNAME:-unknown}" "$(date +%s)" > "$LOCK/owner"
cp "$PROJECT/AGENTS.md" "$TMP/agents-before"
printf 'Changed\n' >> "$PROJECT/intelligence/rules/base.md"
run --force
check test "$RC" -ne 0
check has 'another intelligence sync is running in this project'
check has "pid $$"
check has "$LOCK"
check cmp "$TMP/agents-before" "$PROJECT/AGENTS.md"
check test -f "$LOCK/owner"
run --force --compact
check test "$RC" -ne 0
check has 'another intelligence sync is running in this project'

echo '== a holder that no longer runs on this machine is taken over =='
bash -c 'exit 0' &
dead=$!
wait "$dead"
printf '%s %s %s\n' "$dead" "${HOSTNAME:-unknown}" "$(date +%s)" > "$LOCK/owner"
run --force
check test "$RC" -eq 0
check test ! -e "$LOCK"
check grep -q 'Changed' "$PROJECT/AGENTS.md"

echo '== a holder on another machine is never judged from here =='
mkdir -p "$LOCK"
printf '%s %s %s\n' "$dead" "another-host" "$(date +%s)" > "$LOCK/owner"
run --force
check test "$RC" -ne 0
check has 'on another-host'
rm -rf "$LOCK"

echo '== an ownerless lock is a run still starting, until it is an orphan =='
mkdir -p "$LOCK"
run --force
check test "$RC" -ne 0
check has 'another intelligence sync is starting'
touch -t 200001010000 "$LOCK"
run --force
check test "$RC" -eq 0
check test ! -e "$LOCK"

pgid_of() {
    local stat
    local -a f
    if [ -r "/proc/$1/stat" ] && IFS= read -r stat < "/proc/$1/stat"; then
        read -r -a f <<< "${stat##*) }"
        printf '%s' "${f[2]}"
    else
        ps -o pgid= -p "$1" | tr -d ' '
    fi
}

echo '== a dead holder whose process group still runs keeps its lock =='
# The engine and its jobs inherit the wrapper's group; a killed wrapper leaves
# them writing, so its pid alone proves nothing.
mkdir -p "$LOCK"
printf '%s %s %s %s %s\n' "$dead" "${HOSTNAME:-unknown}" "$(date +%s)" "$(pgid_of $$)" "token" > "$LOCK/owner"
run --force
check test "$RC" -ne 0
check has 'another intelligence sync is running in this project'
rm -rf "$LOCK"

echo '== a permission refusal is a live process, not a missing one =='
if LC_ALL=C kill -0 1 2>&1 | grep -q 'Operation not permitted'; then
    mkdir -p "$LOCK"
    printf '%s %s %s\n' 1 "${HOSTNAME:-unknown}" "$(date +%s)" > "$LOCK/owner"
    run --force
    check test "$RC" -ne 0
    check test -f "$LOCK/owner"
    rm -rf "$LOCK"
else
    echo '  (pid 1 is not another user'"'"'s process on this host; case not applicable)'
fi

echo '== an abandoned takeover is left to a person =='
mkdir -p "$LOCK" "$LOCK.takeover"
printf '%s %s %s\n' "$dead" "${HOSTNAME:-unknown}" "$(date +%s)" > "$LOCK/owner"
touch -t 200001010000 "$LOCK.takeover"
run --force
check test "$RC" -ne 0
check has 'abandoned'
check test -d "$LOCK.takeover"
rm -rf "$LOCK" "$LOCK.takeover"

echo '== a writing command honours the lock and leaves none behind =='
mkdir -p "$LOCK"
printf '%s %s %s\n' "$$" "${HOSTNAME:-unknown}" "$(date +%s)" > "$LOCK/owner"
cp "$PROJECT/intelligence.yaml" "$TMP/manifest-before"
RC=0
OUTPUT="$(cd "$PROJECT" && bash "$CLI" adapter enable cursor 2>&1)" || RC=$?
check test "$RC" -ne 0
check has 'another intelligence sync is running in this project'
check cmp "$TMP/manifest-before" "$PROJECT/intelligence.yaml"
rm -rf "$LOCK"
RC=0
OUTPUT="$(cd "$PROJECT" && bash "$CLI" adapter enable cursor 2>&1)" || RC=$?
check test "$RC" -eq 0
check test -d "$PROJECT/.cursor/rules"
check test ! -e "$LOCK"
RC=0
OUTPUT="$(cd "$PROJECT" && bash "$CLI" adapter disable cursor 2>&1)" || RC=$?
check test "$RC" -eq 0
check test ! -e "$LOCK"

# hold_lock <kind> — a live holder that is this test shell, written the way the
# CLI writes one: the kind first, then the five-field owner. Kind `-` is a
# writer, which marks nothing.
hold_lock() {
    mkdir -p "$LOCK"
    [ "$1" = - ] || printf '%s\n' "$1" > "$LOCK/kind"
    printf '%s %s %s %s %s\n' "$$" "${HOSTNAME:-unknown}" "${2:-$(date +%s)}" - "token.$RANDOM" > "$LOCK/owner"
}

# release_lock — release a held lock the way the CLI releases a check's.
release_lock() {
    rm -f "$LOCK/owner"
    rm -rf "$LOCK"
}

echo '== a command waits for a check that holds the lock, then runs =='
# sync --check writes nothing a person keeps; the status check a Claude Code
# session runs every few minutes must never make the person's own sync fail.
hold_lock check
(sleep 2; release_lock) &
release=$!
run --force
wait "$release"
check test "$RC" -eq 0
check has 'waiting for intelligence sync --check to release'
check test ! -e "$LOCK"

echo '== sync --compact says at once that it waits, on stderr =='
# Its output is buffered until it ends; a wait of minutes must not be silent.
hold_lock check
(sleep 2; release_lock) &
release=$!
RC=0
(cd "$PROJECT" && bash "$CLI" sync --force --compact > "$TMP/compact.out" 2> "$TMP/compact.err") || RC=$?
wait "$release"
check test "$RC" -eq 0
check grep -q 'waiting for intelligence sync --check to release' "$TMP/compact.err"
check grep -q '^IS_STATUS=ok' "$TMP/compact.out"

echo '== a writer interrupted while it waits leaves no takeover lock behind =='
# A takeover lock left by a killed waiter would refuse every later command
# once it is a minute old, so a waiter for a live check never takes one.
for _ in 1 2 3; do
    hold_lock check
    (cd "$PROJECT" && exec bash "$CLI" sync --force > "$TMP/killed-waiter.out" 2>&1) &
    waiter=$!
    waited=0
    until grep -q 'waiting for' "$TMP/killed-waiter.out" 2>/dev/null || [ "$waited" -ge 600 ]; do
        waited=$((waited + 1))
        sleep 0.1
    done
    # Strike while a takeover lock exists, if the waiter ever makes one: a
    # tight loop of builtins sees one that lives for milliseconds.
    deadline=$((SECONDS + 3))
    while [ "$SECONDS" -lt "$deadline" ] && [ ! -d "$LOCK.takeover" ]; do :; done
    kill -TERM "$waiter" 2>/dev/null || true
    wait "$waiter" 2>/dev/null || true
    check test ! -e "$LOCK.takeover"
    release_lock
done

echo '== a check refuses another check at once, so it never queues ahead of a writer =='
hold_lock check
run --check
check test "$RC" -ne 0
check test "$RC" -ne 2
check has 'another intelligence sync is running in this project'
check test "$(grep -c 'waiting for' <<< "$OUTPUT")" = 0
release_lock

echo '== a writer waits for each check that holds the lock, not for the first one alone =='
# Two checks in a row hold the lock for longer than the bound together, but
# neither alone: the second starts its own count.
hold_lock check
(
    sleep 3
    hold_lock check "$(($(date +%s) + 100))"
    sleep 3
    release_lock
) &
release=$!
RC=0
OUTPUT="$(cd "$PROJECT" && INTELLIGENCE_SYNC_LOCK_CHECK_WAIT=4 bash "$CLI" sync --force 2>&1)" || RC=$?
wait "$release"
check test "$RC" -eq 0
check test ! -e "$LOCK"

echo '== a check that outlives the wait is refused like any holder =='
hold_lock check
RC=0
OUTPUT="$(cd "$PROJECT" && INTELLIGENCE_SYNC_LOCK_CHECK_WAIT=1 bash "$CLI" sync --force 2>&1)" || RC=$?
check test "$RC" -ne 0
check has 'waiting for intelligence sync --check to release'
check has 'another intelligence sync is running in this project'
check test -f "$LOCK/owner"
release_lock

# Wait for the check's notice before we let the writer change or release
# anything. Process startup alone can take seconds on Git Bash.
start_waiting_check() {
    local waited=0
    (cd "$PROJECT" && bash "$CLI" sync --check > "$TMP/$1.out" 2> "$TMP/$1.err") &
    checker=$!
    until grep -q 'waiting for a writer' "$TMP/$1.err" 2>/dev/null || ! kill -0 "$checker" 2>/dev/null || [ "$waited" -ge 100 ]; do
        waited=$((waited + 1))
        sleep 0.1
    done
    check grep -q 'waiting for a writer' "$TMP/$1.err"
}

echo '== a check times out on a live writer and preserves its lock =='
hold_lock -
cp "$LOCK/owner" "$TMP/writer-owner"
started=$SECONDS
INTELLIGENCE_SYNC_LOCK_WRITER_WAIT=2 run --check
check test "$RC" -eq 1
check test "$((SECONDS - started))" -lt 6
check has 'waiting for a writer to release'
check has 'another intelligence sync is running in this project'
check cmp "$TMP/writer-owner" "$LOCK/owner"
check test ! -e "$LOCK.takeover"
release_lock

echo '== a check sees a change made while it waits for a writer =='
hold_lock -
start_waiting_check stale
printf 'Changed while waiting\n' >> "$PROJECT/intelligence/rules/base.md"
release_lock
RC=0
wait "$checker" || RC=$?
check test "$RC" -eq 2
check grep -q '^IS_STATUS=out-of-date' "$TMP/stale.out"
check test ! -e "$LOCK"
run --force
check test "$RC" -eq 0

# start_waiting_sync <name> — start a sync and return once it says that it waits
# for the check that holds the lock.
start_waiting_sync() {
    local waited=0
    (cd "$PROJECT" && bash "$CLI" sync --force > "$TMP/$1.out" 2>&1) &
    waiter=$!
    until grep -q 'waiting for intelligence sync --check' "$TMP/$1.out" 2>/dev/null || ! kill -0 "$waiter" 2>/dev/null || [ "$waited" -ge 600 ]; do
        waited=$((waited + 1))
        sleep 0.1
    done
    OUTPUT="$(cat "$TMP/$1.out")"
    check has 'waiting for intelligence sync --check'
}

echo '== a waiting command starts no mkdir while the lock stands =='
# A process start costs tens of milliseconds on Git Bash, and a wait can last
# minutes. A logging mkdir counts the starts instead of timing them.
mkdir "$TMP/instrumentation"
export PATH="$TMP/instrumentation:$PATH"
{
    printf '#!/bin/bash\nLOG=%q\nREAL=%q\n' "$TMP/mkdirs" "$(command -v mkdir)"
    cat <<'WRAPPER'
printf '%s\n' "$@" >> "$LOG"
exec "$REAL" "$@"
WRAPPER
} > "$TMP/mkdir-logger"
chmod +x "$TMP/mkdir-logger"
log_mkdirs() { : > "$TMP/mkdirs"; cp "$TMP/mkdir-logger" "$TMP/instrumentation/mkdir"; }
unlog_mkdirs() { rm -f "$TMP/instrumentation/mkdir"; }
lock_mkdirs() { grep -c '/\.intelligence/sync\.lock$' "$1" || true; }
hold_lock check
log_mkdirs
start_waiting_sync polled
sleep 3
cp "$TMP/mkdirs" "$TMP/mkdirs-held"
release_lock
RC=0
wait "$waiter" || RC=$?
unlog_mkdirs
OUTPUT="$(cat "$TMP/polled.out")"
check test "$RC" -eq 0
check test "$(lock_mkdirs "$TMP/mkdirs-held")" -eq 0
# The released lock is still taken with mkdir, and the log saw it.
check test "$(lock_mkdirs "$TMP/mkdirs")" -eq 1
check test ! -e "$LOCK"

echo '== a live holder is asked without a subshell =='
RC=0
OUTPUT="$(ASKED="$TMP/asked" bash -c '
    set -euo pipefail
    source "$1"
    kill() { printf "%s\n" "$BASH_SUBSHELL" >> "$ASKED"; builtin kill "$@"; }
    IS_LOCK_PID="$$" IS_LOCK_PGID=""
    if sync_lock_holder_gone; then exit 1; fi
' _ "$TMP/runtime/cli/lib/sync-lock.sh" 2>&1)" || RC=$?
check test "$RC" -eq 0
check test "$(cat "$TMP/asked")" = 0

echo '== a holder that dies during the wait is still taken over =='
sleep 300 &
holder=$!
hold_lock check
printf '%s %s %s %s %s\n' "$holder" "${HOSTNAME:-unknown}" "$(date +%s)" - "token" > "$LOCK/owner"
start_waiting_sync orphaned
check test -f "$LOCK/owner"
kill "$holder"
wait "$holder" 2>/dev/null || true
RC=0
wait "$waiter" || RC=$?
OUTPUT="$(cat "$TMP/orphaned.out")"
check test "$RC" -eq 0
check test ! -e "$LOCK"
check test ! -e "$LOCK.takeover"

echo '== each ownerless moment gets its own grace, however long the wait =='
# A lock seen without an owner, then held by a check, then without an owner
# again as that check is released: the second moment is not the first one
# grown old, so the command still gets the lock.
mkdir -p "$LOCK"
(
    sleep 2
    hold_lock check
    sleep 4
    rm -f "$LOCK/owner" "$LOCK/kind"
    sleep 2
    rm -rf "$LOCK"
) &
release=$!
run --force
wait "$release"
check test "$RC" -eq 0
check test ! -e "$LOCK"

echo '== a failed render releases the lock =='
cp "$PROJECT/intelligence.yaml" "$TMP/manifest-good"
awk '$0 == "    output: .claude" { print "    output: \".\""; next } { print }' "$TMP/manifest-good" > "$PROJECT/intelligence.yaml"
run --force
check test "$RC" -ne 0
check test ! -e "$LOCK"
cp "$TMP/manifest-good" "$PROJECT/intelligence.yaml"

echo '== two overlapping runs: the second refuses while the first renders =='
# A project adapter that waits for a release file holds the first run inside the
# render, so the second one starts while the lock is certainly held.
cat > "$PROJECT/intelligence/adapters/slow.sh" <<EOF
adapter_contract_slow() {
    adapter_contract_version 1
    adapter_contract_owned "\$1"
}
sync_to_slow() {
    : > "$TMP/slow-started"
    local waited=0
    until [ -e "$TMP/slow-release" ]; do
        waited=\$((waited + 1))
        [ "\$waited" -lt 600 ] || return 1
        sleep 0.1
    done
    mkdir -p "\$3"
    echo "=== Slow ==="
}
EOF
printf '  slow:\n    enabled: true\n    output: .slow\n' >> "$PROJECT/intelligence.yaml"
(cd "$PROJECT" && bash "$CLI" sync --force > "$TMP/first.out" 2>&1; echo "$?" > "$TMP/first.rc") &
first=$!
waited=0
until [ -e "$TMP/slow-started" ] || [ "$waited" -ge 600 ]; do waited=$((waited + 1)); sleep 0.1; done
check test -e "$TMP/slow-started"
run --force
check test "$RC" -ne 0
check has 'another intelligence sync is running in this project'

echo '== a check waits for the running sync and reports its finished output =='
start_waiting_check after
: > "$TMP/slow-release"
wait "$first"
RC=0
wait "$checker" || RC=$?
check test "$RC" -eq 0
check grep -q '^IS_STATUS=ok' "$TMP/after.out"
check test "$(wc -l < "$TMP/after.out")" -eq 1
check test "$(cat "$TMP/first.rc")" = 0
check grep -q '=== Slow ===' "$TMP/first.out"
check test ! -e "$LOCK"

echo '== a wrapper killed mid-render keeps the lock until its writers stop =='
rm -f "$TMP/slow-started" "$TMP/slow-release"
set -m
(cd "$PROJECT" && exec bash "$CLI" sync --force > "$TMP/killed.out" 2>&1) &
job=$!
set +m
waited=0
until [ -e "$TMP/slow-started" ] || [ "$waited" -ge 600 ]; do waited=$((waited + 1)); sleep 0.1; done
check test -e "$TMP/slow-started"
if [ "$(pgid_of "$job")" = "$job" ]; then
    read -r owner_pid _ < "$LOCK/owner"
    kill -9 "$owner_pid"
    wait "$job" 2>/dev/null || true
    run --force
    check test "$RC" -ne 0
    check has 'another intelligence sync is running in this project'
    : > "$TMP/slow-release"
    waited=0
    while kill -0 -- "-$job" 2>/dev/null && [ "$waited" -lt 600 ]; do waited=$((waited + 1)); sleep 0.1; done
    run --force
    check test "$RC" -eq 0
    check test ! -e "$LOCK"
else
    : > "$TMP/slow-release"
    wait "$job" || true
    echo '  (no separate process group for a background job here; case not applicable)'
fi

echo '== a running check marks its lock, and a sync started meanwhile waits for it =='
rm -f "$TMP/slow-started" "$TMP/slow-release"
(cd "$PROJECT" && bash "$CLI" sync --check --force > "$TMP/check.out" 2>&1; echo "$?" > "$TMP/check.rc") &
checker=$!
waited=0
until [ -e "$TMP/slow-started" ] || [ "$waited" -ge 600 ]; do waited=$((waited + 1)); sleep 0.1; done
check test -e "$TMP/slow-started"
check test "$(cat "$LOCK/kind" 2>/dev/null)" = check
(cd "$PROJECT" && bash "$CLI" sync --force > "$TMP/waiter.out" 2>&1; echo "$?" > "$TMP/waiter.rc") &
waiter=$!
waited=0
until grep -q 'waiting for intelligence sync --check' "$TMP/waiter.out" 2>/dev/null || [ "$waited" -ge 600 ]; do waited=$((waited + 1)); sleep 0.1; done
check grep -q 'waiting for intelligence sync --check' "$TMP/waiter.out"
: > "$TMP/slow-release"
wait "$checker"
wait "$waiter"
check test "$(cat "$TMP/check.rc")" -ne 1
check test "$(cat "$TMP/waiter.rc")" = 0
check grep -q '=== Slow ===' "$TMP/waiter.out"
check test ! -e "$LOCK"
# Nothing of a released check's lock stays behind.
check test -z "$(find "$PROJECT/.intelligence" -maxdepth 1 -name 'sync.lock*' 2>/dev/null)"

echo '== a sync that meets a running check never fails, round after round =='
# The waiter polls once a second; a release that ever exposed the lock without
# its kind would refuse it in one of these rounds.
for _ in 1 2 3; do
    rm -f "$TMP/slow-started" "$TMP/slow-release"
    (cd "$PROJECT" && bash "$CLI" sync --check --force > /dev/null 2>&1) &
    checker=$!
    waited=0
    until [ -e "$TMP/slow-started" ] || [ "$waited" -ge 600 ]; do waited=$((waited + 1)); sleep 0.1; done
    RC=0
    (sleep 1; : > "$TMP/slow-release") &
    OUTPUT="$(cd "$PROJECT" && bash "$CLI" sync --force 2>&1)" || RC=$?
    wait "$checker" || true
    check test "$RC" -eq 0
done
check test ! -e "$LOCK"

[ "$fail" -eq 0 ] && echo "== sync-lock: $checks checks passed =="
exit "$fail"
