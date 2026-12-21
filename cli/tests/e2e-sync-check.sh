#!/bin/bash
# `sync --check` says whether sync would change generated files and changes
# none itself: 0 up to date, 2 sync needed, any other status an error. A valid
# record from the same tooling answers without rendering; otherwise the engine
# renders in a private project copy without touching live output.
# Fixtures stay outside the checkout so project discovery cannot select it.
set -euo pipefail
unset CI
REPO="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
REPO="$(cd "$REPO" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/runtime/packages" "$TMP/project/intelligence/rules"
cp -R "$REPO/cli" "$REPO/engine" "$TMP/runtime/"
cp -R "$REPO/packages/sync" "$TMP/runtime/packages/sync"
CLI="$TMP/runtime/cli/intelligence"
PROJECT="$TMP/project"
STATE="$PROJECT/.intelligence/sync-cache/state"
VERSION="$(tr -d ' \r\n' < "$REPO/engine/VERSION")"

# The engine runs through `bash .../engine/sync.sh`: a wrapper records every
# render, and can stand in for a renderer that fails with status 2.
mkdir "$TMP/instrumentation"
{
    printf '#!/bin/bash\nLOG=%q\nREAL=%q\n' "$TMP/operations" "$(command -v bash)"
    cat <<'WRAPPER'
case "${1:-}" in
    */engine/sync.sh)
        echo engine >> "$LOG"
        if [ -e "$LOG.exit2" ]; then echo 'Simulated renderer status 2' >&2; exit 2; fi
        if [ -e "$LOG.tmpdir" ]; then
            { IFS= read -r lock; IFS= read -r dir; } < "$LOG.tmpdir"
            printf '%s\n' "$dir" > "$lock/scratch.0.tmpdir"
        fi
        if [ -e "$LOG.warnings" ]; then printf 'WARNING: Probe warning\n    Probe continuation\n' >&2; fi
        ;;
esac
exec "$REAL" "$@"
WRAPPER
} > "$TMP/instrumentation/bash"
chmod +x "$TMP/instrumentation/bash"
export PATH="$TMP/instrumentation:$PATH"

OUT=""; ERR=""; RC=0; checks=0
fail() { printf 'FAIL: %s\n--- stdout\n%s\n--- stderr\n%s\n' "$1" "$OUT" "$ERR" >&2; exit 1; }
check() { checks=$((checks + 1)); "$@" || fail "$*"; }
has() { grep -qF -- "$1" <<< "$OUT"; }
err_has() { grep -qF -- "$1" <<< "$ERR"; }
err_lacks() { ! err_has "$1"; }
one_line() { [ -n "$OUT" ] && [ "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" -eq 1 ]; }
rendered() { grep -qx engine "$TMP/operations"; }
not_rendered() { ! rendered; }
not_copied() { ! grep -q -- "$1" "$TMP/copies"; }
run_in() {
    local dir="$1"
    shift
    RC=0
    : > "$TMP/operations"
    OUT="$(cd "$dir" && bash "$CLI" sync "$@" 2> "$TMP/stderr")" || RC=$?
    ERR="$(cat "$TMP/stderr")"
}
run() { run_in "$PROJECT" "$@"; }
OUTPUTS=(AGENTS.md .claude .codex .agents)
# Keep a copy of every generated path, then age them, so a later check can
# prove it left both bytes and modification times alone.
save_outputs() {
    rm -rf "$TMP/saved"
    mkdir "$TMP/saved"
    (cd "$PROJECT" && cp -R "${OUTPUTS[@]}" "$TMP/saved/")
    (cd "$PROJECT" && find "${OUTPUTS[@]}" -type f -exec touch -t 200101010000 {} +)
    touch -t 200201010000 "$TMP/marker"
}
outputs_kept() {
    local path
    for path in "${OUTPUTS[@]}"; do
        diff -r "$TMP/saved/$path" "$PROJECT/$path" > /dev/null || return 1
    done
    [ -z "$(cd "$PROJECT" && find "${OUTPUTS[@]}" -type f -newer "$TMP/marker")" ]
}
# replace_line <file> <old> <new> — same-size edits keep the old timestamp.
replace_line() {
    awk -v old="$2" -v new="$3" '$0 == old { $0 = new } { print }' "$1" > "$TMP/edited"
    cat "$TMP/edited" > "$1"
}

cat > "$PROJECT/intelligence.yaml" <<EOF
schema_version: "$VERSION"
project:
  name: check-test
sources:
  rules:
    - intelligence/rules
  agents:
    - intelligence/agents
  skills:
    - intelligence/skills
targets:
  agents:
    enabled: true
    output: AGENTS.md
  claude:
    enabled: true
    output: .claude
  codex:
    enabled: true
    output: .codex
EOF
mkdir -p "$PROJECT/intelligence/agents" "$PROJECT/intelligence/skills/demo/assets"
printf '%s\n' '---' 'description: Local rule' '---' 'Alpha' > "$PROJECT/intelligence/rules/base.md"
printf '%s\n' '---' 'description: A skill' '---' '# Demo' > "$PROJECT/intelligence/skills/demo/SKILL.md"
printf 'asset\n' > "$PROJECT/intelligence/skills/demo/assets/data.txt"
printf '%s\n' '---' 'description: A reviewer' 'tier: standard' 'access: readonly' '---' '# Review' > "$PROJECT/intelligence/agents/review.md"
cp "$PROJECT/intelligence.yaml" "$TMP/manifest"
run
check test "$RC" -eq 0
check test -f "$STATE"

echo '== Up to date: one status line, no render, nothing touched =='
save_outputs
run --check
check test "$RC" -eq 0
check one_line
check test "$OUT" = 'IS_STATUS=ok IS_DETAIL=generated files are up to date'
check not_rendered
check outputs_kept
check test ! -e "$PROJECT/.intelligence/sync.lock"
run --check --compact
check test "$RC" -eq 0
check test "$OUT" = 'IS_STATUS=ok IS_DETAIL=generated files are up to date'
check not_rendered

echo '== A same-size source edit with its old timestamp is reported without rendering =='
rule="$PROJECT/intelligence/rules/base.md"
cp -p "$rule" "$TMP/rule-before"
replace_line "$rule" Alpha Bravo
touch -r "$TMP/rule-before" "$rule"
run --check
check test "$RC" -eq 2
check one_line
check has 'IS_STATUS=out-of-date'
check has 'sources changed'
check not_rendered
check outputs_kept
check grep -qx Bravo "$rule"
cp -p "$TMP/rule-before" "$rule"
run --check
check test "$RC" -eq 0
check not_rendered

echo '== A hand-edited generated file is reported and kept =='
printf '<!-- hand edit -->\n' >> "$PROJECT/AGENTS.md"
run --check
check test "$RC" -eq 2
check has 'rendering would change generated files'
check rendered
check test "$(tail -n 1 "$PROJECT/AGENTS.md")" = '<!-- hand edit -->'
replace_line "$rule" Alpha Bravo
run --check
check test "$RC" -eq 2
check has 'sources and generated files changed'
cp -p "$TMP/rule-before" "$rule"
run
check test "$RC" -eq 0
run --check
check test "$RC" -eq 0

echo '== A never-synced check leaves no output directories behind =='
FRESH="$TMP/fresh"
mkdir "$FRESH"
cp -a "$PROJECT/intelligence" "$FRESH/"
cp "$TMP/manifest" "$FRESH/intelligence.yaml"
run_in "$FRESH" --check --force
check test "$RC" -eq 2
check test ! -e "$FRESH/AGENTS.md"
check test ! -e "$FRESH/.claude"
check test ! -e "$FRESH/.agents"
check test ! -e "$FRESH/.codex"

echo '== A trailing slash in a source keeps cache checks usable =='
replace_line "$PROJECT/intelligence.yaml" '    - intelligence/rules' '    - intelligence/rules/'
run
check test "$RC" -eq 0
check err_lacks 'NOT SYNCED: intelligence/rules'
run --check
check test "$RC" -eq 0
check not_rendered
cp "$TMP/manifest" "$PROJECT/intelligence.yaml"
run
check test "$RC" -eq 0

echo '== Warnings from a successful check reach stderr =='
awk '{ print; if ($0 == "  codex:") print "    warn_project_doc_limit: 1" }' "$TMP/manifest" > "$PROJECT/intelligence.yaml"
run --check --force
check test "$RC" -eq 0
check err_has 'WARNING: Codex'
cp "$TMP/manifest" "$PROJECT/intelligence.yaml"

echo '== External relative adapter inputs retain their resolution =='
LINK_PROJECT="$TMP/link-project"
mkdir -p "$LINK_PROJECT/intelligence/adapters" "$LINK_PROJECT/intelligence/rules"
cp "$PROJECT/intelligence/rules/base.md" "$LINK_PROJECT/intelligence/rules/base.md"
cat > "$LINK_PROJECT/intelligence.yaml" <<EOF
schema_version: "$VERSION"
sources:
  rules:
    - intelligence/rules
targets:
  probe: { enabled: true, output: ".probe" }
EOF
cat > "$TMP/probe.sh" <<'EOF'
adapter_contract_probe() { adapter_contract_version 1; adapter_contract_owned .probe; }
sync_to_probe() {
    mkdir -p "$1/.probe"
    ln -sf ../../../outside "$1/.probe/link"
    printf 'probe\n' > "$1/.probe/value"
}
EOF
if MSYS=winsymlinks:nativestrict ln -s ../../../probe.sh "$LINK_PROJECT/intelligence/adapters/probe.sh" 2>/dev/null; then
    run_in "$LINK_PROJECT"
    check test "$RC" -eq 0
    run_in "$LINK_PROJECT" --check --force
    check test "$RC" -eq 0
    check test "$(readlink "$LINK_PROJECT/.probe/link")" = ../../../outside
    # Resolved target equality is insufficient: link spelling is part of output.
    ln -sf "$TMP/../outside" "$LINK_PROJECT/.probe/link"
    run_in "$LINK_PROJECT" --check --force
    check test "$RC" -eq 2
    check test "$(readlink "$LINK_PROJECT/.probe/link")" = "$TMP/../outside"
    # A root link used as an output ancestor remains inside the private project.
    ln -s "$LINK_PROJECT" "$LINK_PROJECT/root-link"
    sed 's/output: ".probe"/output: "root-link\/.probe"/' "$LINK_PROJECT/intelligence.yaml" > "$TMP/link-manifest"
    cp "$TMP/link-manifest" "$LINK_PROJECT/intelligence.yaml"
    cat > "$TMP/probe.sh" <<'EOF'
adapter_contract_probe() { adapter_contract_version 1; adapter_contract_owned "$1"; }
sync_to_probe() { mkdir -p "$3"; printf 'probe\n' > "$3/value"; }
EOF
    run_in "$LINK_PROJECT"
    check test "$RC" -eq 0
    run_in "$LINK_PROJECT" --check --force
    check test "$RC" -eq 0
else
    echo '  (native symlinks unavailable ? external-input cases skipped)'
fi

echo '== An owned directory-link output compares its physical target =='
if [ -L "$LINK_PROJECT/root-link" ]; then
    cp "$TMP/link-manifest" "$LINK_PROJECT/intelligence.yaml"
    sed 's@root-link/.probe@.probe@' "$LINK_PROJECT/intelligence.yaml" > "$TMP/dir-manifest"
    cp "$TMP/dir-manifest" "$LINK_PROJECT/intelligence.yaml"
    rm -rf "$LINK_PROJECT/.probe"
    mkdir "$LINK_PROJECT/actual"
    ln -s actual "$LINK_PROJECT/.probe"
    printf old > "$LINK_PROJECT/mode"
    cat > "$TMP/probe.sh" <<'EOF'
adapter_contract_probe() { adapter_contract_version 1; adapter_contract_owned "$1"; }
sync_to_probe() { mkdir -p "$3"; cat "$1/mode" > "$3/value"; }
EOF
    run_in "$LINK_PROJECT"
    check test "$RC" -eq 0
    run_in "$LINK_PROJECT" --check
    check test "$RC" -eq 0
    check rendered
    printf new > "$LINK_PROJECT/mode"
    run_in "$LINK_PROJECT" --check --force
    check test "$RC" -eq 2
    check grep -qx old "$LINK_PROJECT/actual/value"
    check test "$(readlink "$LINK_PROJECT/.probe")" = actual
    run_in "$LINK_PROJECT" --check
    check test "$RC" -eq 2
    check rendered
    check grep -qx old "$LINK_PROJECT/actual/value"
    run_in "$LINK_PROJECT" --force
    check test "$RC" -eq 0
    check grep -qx new "$LINK_PROJECT/actual/value"
    run_in "$LINK_PROJECT" --check --force
    check test "$RC" -eq 0
    # External directory targets are refused before the adapter can write.
    rm "$LINK_PROJECT/.probe"
    mkdir "$TMP/external-output"
    printf untouched > "$TMP/external-output/value"
    ln -s "$TMP/external-output" "$LINK_PROJECT/.probe"
    run_in "$LINK_PROJECT" --check --force
    check test "$RC" -eq 1
    check grep -qx untouched "$TMP/external-output/value"
    # File and dangling output roots are also refused, matching plain sync.
    rm "$LINK_PROJECT/.probe"
    ln -s actual/value "$LINK_PROJECT/.probe"
    run_in "$LINK_PROJECT" --check --force
    check test "$RC" -eq 1
    check grep -qx new "$LINK_PROJECT/actual/value"
    rm "$LINK_PROJECT/.probe"
    ln -s missing "$LINK_PROJECT/.probe"
    run_in "$LINK_PROJECT" --check --force
    check test "$RC" -eq 1
    check test ! -e "$LINK_PROJECT/missing"
fi

# newline_names_ok — the host can name a file and spell a link target with a
# trailing newline, and readlink returns that target byte for byte.
newline_names_ok() {
    rm -rf "$TMP/nl-probe"
    mkdir "$TMP/nl-probe" || return 1
    : > "$TMP/nl-probe/file"$'\n' 2>/dev/null || return 1
    MSYS=winsymlinks:nativestrict ln -s "file"$'\n' "$TMP/nl-probe/link" 2>/dev/null || return 1
    [ -L "$TMP/nl-probe/link" ] && [ -e "$TMP/nl-probe/link" ] || return 1
    readlink -- "$TMP/nl-probe/link" > "$TMP/nl-probe/target" || return 1
    printf 'file\n\n' | cmp -s - "$TMP/nl-probe/target"
}
file_lacks() { ! grep -qF -- "$1" "$2"; }
# link_target_is <link> <target> — the link's target, compared byte for byte.
link_target_is() {
    readlink -- "$1" > "$TMP/link-target-is" || return 1
    printf '%s\n' "$2" | cmp -s - "$TMP/link-target-is"
}

echo '== A generated link target that differs only by trailing newlines differs =='
if newline_names_ok; then
    NL_PROJECT="$TMP/newline-project"
    mkdir -p "$NL_PROJECT/intelligence/adapters" "$NL_PROJECT/intelligence/rules"
    cp "$PROJECT/intelligence/rules/base.md" "$NL_PROJECT/intelligence/rules/base.md"
    cat > "$NL_PROJECT/intelligence.yaml" <<YAML
schema_version: "$VERSION"
sources:
  rules:
    - intelligence/rules
targets:
  probe: { enabled: true, output: ".probe" }
YAML
    # The rendered target ends in a newline unless the project's mode is plain.
    cat > "$NL_PROJECT/intelligence/adapters/probe.sh" <<'ADAPTER'
adapter_contract_probe() { adapter_contract_version 1; adapter_contract_owned "$1"; }
sync_to_probe() {
    local target="value"$'\n'
    [ "$(cat "$1/mode")" != plain ] || target=value
    mkdir -p "$3"
    rm -f "$3/link"
    ln -s "$target" "$3/link"
}
ADAPTER
    printf newline > "$NL_PROJECT/mode"
    run_in "$NL_PROJECT"
    check test "$RC" -eq 0
    check link_target_is "$NL_PROJECT/.probe/link" "value"$'\n'
    run_in "$NL_PROJECT" --check --force
    check test "$RC" -eq 0
    # The live target lacks the rendered trailing newline.
    rm "$NL_PROJECT/.probe/link"
    ln -s value "$NL_PROJECT/.probe/link"
    run_in "$NL_PROJECT" --check --force
    check test "$RC" -eq 2
    check has 'rendering would change generated files'
    check link_target_is "$NL_PROJECT/.probe/link" value
    # The live target carries a trailing newline the render does not.
    rm "$NL_PROJECT/.probe/link"
    ln -s "value"$'\n' "$NL_PROJECT/.probe/link"
    printf plain > "$NL_PROJECT/mode"
    run_in "$NL_PROJECT" --check --force
    check test "$RC" -eq 2
    check has 'rendering would change generated files'
    check link_target_is "$NL_PROJECT/.probe/link" "value"$'\n'

    echo '== An owned directory-link output whose target name ends in a newline compares that directory =='
    rm -rf "$NL_PROJECT/.probe"
    mkdir "$NL_PROJECT/actual"$'\n' "$NL_PROJECT/actual"
    printf sibling > "$NL_PROJECT/actual/value"
    ln -s "actual"$'\n' "$NL_PROJECT/.probe"
    printf old > "$NL_PROJECT/mode"
    cat > "$NL_PROJECT/intelligence/adapters/probe.sh" <<'ADAPTER'
adapter_contract_probe() { adapter_contract_version 1; adapter_contract_owned "$1"; }
sync_to_probe() { mkdir -p "$3"; cat "$1/mode" > "$3/value"; }
ADAPTER
    run_in "$NL_PROJECT"
    check test "$RC" -eq 0
    check grep -qx old "$NL_PROJECT/actual"$'\n'"/value"
    run_in "$NL_PROJECT" --check --force
    check test "$RC" -eq 0
    printf new > "$NL_PROJECT/mode"
    run_in "$NL_PROJECT" --check --force
    check test "$RC" -eq 2
    check grep -qx old "$NL_PROJECT/actual"$'\n'"/value"
    check grep -qx sibling "$NL_PROJECT/actual/value"

    echo '== The private copy keeps an absolute link target that ends in a newline =='
    rm -rf "$NL_PROJECT/.probe"
    printf 'exact\n' > "$NL_PROJECT/thing"$'\n'
    printf 'trimmed\n' > "$NL_PROJECT/thing"
    # Built from the adapter's project root, so the copy relocates it.
    cat > "$NL_PROJECT/intelligence/adapters/probe.sh" <<'ADAPTER'
adapter_contract_probe() { adapter_contract_version 1; adapter_contract_owned "$1"; }
sync_to_probe() {
    mkdir -p "$3"
    rm -f "$3/link"
    ln -s "$1/thing"$'\n' "$3/link"
}
ADAPTER
    run_in "$NL_PROJECT"
    check test "$RC" -eq 0
    check link_target_is "$NL_PROJECT/.probe/link" "$NL_PROJECT/thing"$'\n'
    run_in "$NL_PROJECT" --check --force
    check test "$RC" -eq 0
    rm "$NL_PROJECT/.probe/link"
    ln -s "$NL_PROJECT/thing" "$NL_PROJECT/.probe/link"
    run_in "$NL_PROJECT" --check --force
    check test "$RC" -eq 2
    check has 'rendering would change generated files'
    check link_target_is "$NL_PROJECT/.probe/link" "$NL_PROJECT/thing"
else
    echo 'SKIP trailing-newline link cases: host cannot name a file or link target with a newline'
fi

echo '== Cached and rendered checks keep indented warning continuations =='
touch "$TMP/operations.warnings"
run --force
check test "$RC" -eq 0
run --check
check test "$RC" -eq 0
check not_rendered
check err_has 'WARNING: Probe warning'
check err_has '    Probe continuation'
run --check --force
check test "$RC" -eq 0
check err_has 'WARNING: Probe warning'
check err_has '    Probe continuation'
rm "$TMP/operations.warnings"
run --force
check test "$RC" -eq 0

echo '== Preserved managed siblings do not make a check report generated changes =='
printf '# Hand-written skills notes\n' > "$PROJECT/.agents/skills/README.md"
run
check test "$RC" -eq 0
printf 'Edited notes\n' >> "$PROJECT/.agents/skills/README.md"
run --check
check test "$RC" -eq 0
check grep -qx 'Edited notes' "$PROJECT/.agents/skills/README.md"
run --check --force
check test "$RC" -eq 0
check grep -qx 'Edited notes' "$PROJECT/.agents/skills/README.md"

echo '== Inherited check state cannot turn a normal sync into a check =='
replace_line "$rule" Alpha Bravo
export IS_SYNC_CHECK="$TMP/inherited-verdict"
run --force
unset IS_SYNC_CHECK
check test "$RC" -eq 0
check grep -q Bravo "$PROJECT/AGENTS.md"
check test ! -e "$TMP/inherited-verdict"
cp -p "$TMP/rule-before" "$rule"
run
check test "$RC" -eq 0

echo '== Doubled slash dispatcher invocation finds the bundled engine =='
OUT="$(bash "$TMP/runtime/cli//intelligence" version 2> "$TMP/stderr")"
check has "$VERSION"

echo '== A concurrent write during a check is preserved =='
cp "$TMP/runtime/engine/sync.sh" "$TMP/engine-before"
# The private render writes only its tree; simulate a user writing the real
# project's preserved sibling after the check copied it.
printf '\nprintf "Concurrent edit\\n" >> %q\n' "$PROJECT/.agents/skills/README.md" >> "$TMP/runtime/engine/sync.sh"
run --check --force
check test "$RC" -eq 0
check grep -qx 'Concurrent edit' "$PROJECT/.agents/skills/README.md"
cp "$TMP/engine-before" "$TMP/runtime/engine/sync.sh"

echo '== A check copies only what the render reads and writes =='
# Copying every top-level entry took dependency and build trees along: a cold
# check copied gigabytes for a render that reads a few megabytes. A logging cp
# shows which project paths reach the private copy.
{
    printf '#!/bin/bash\nLOG=%q\nREAL=%q\n' "$TMP/copies" "$(command -v cp)"
    cat <<'WRAPPER'
printf '%s\n' "$@" >> "$LOG"
exec "$REAL" "$@"
WRAPPER
} > "$TMP/cp-logger"
chmod +x "$TMP/cp-logger"
log_copies() { : > "$TMP/copies"; cp "$TMP/cp-logger" "$TMP/instrumentation/cp"; }
unlog_copies() { rm -f "$TMP/instrumentation/cp"; }
mkdir -p "$PROJECT/node_modules/dep" "$PROJECT/build/obj" "$PROJECT/docs/intelligence/rules" "$TMP/check-tmp"
printf 'dependency\n' > "$PROJECT/node_modules/dep/index.js"
printf 'object\n' > "$PROJECT/build/obj/app.o"
printf '%s\n' '---' 'description: Unwired' '---' 'Unwired' > "$PROJECT/docs/intelligence/rules/unwired.md"
log_copies
TMPDIR="$TMP/check-tmp" run --check --force
unlog_copies
check test "$RC" -eq 0
check rendered
check grep -q '/intelligence/rules$' "$TMP/copies"
check grep -q '/AGENTS\.md$' "$TMP/copies"
check not_copied /node_modules
check not_copied /build
check not_copied /docs
# The scan for unwired source directories still sees the whole project.
check err_has 'NOT SYNCED: docs/intelligence/rules'
check test -z "$(ls -A "$TMP/check-tmp")"
# A filtered render still reads what the other adapters generated.
log_copies
run --check --force codex
unlog_copies
check test "$RC" -eq 0
check grep -q '/AGENTS\.md$' "$TMP/copies"
check not_copied /node_modules

echo '== A link on the way to a source copies the whole project =='
if MSYS=winsymlinks:nativestrict ln -s ../agents-real "$PROJECT/intelligence/agents-link" 2>/dev/null \
    && [ -L "$PROJECT/intelligence/agents-link" ]; then
    rm "$PROJECT/intelligence/agents-link"
    mv "$PROJECT/intelligence/agents" "$PROJECT/agents-real"
    MSYS=winsymlinks:nativestrict ln -s ../agents-real "$PROJECT/intelligence/agents"
    run
    check test "$RC" -eq 0
    log_copies
    run --check --force
    unlog_copies
    check test "$RC" -eq 0
    check grep -q '/node_modules$' "$TMP/copies"
    rm "$PROJECT/intelligence/agents"
    mv "$PROJECT/agents-real" "$PROJECT/intelligence/agents"
else
    echo '  (native symlinks unavailable ? linked-source case skipped)'
fi
rm -rf "$PROJECT/node_modules" "$PROJECT/build"

echo '== A source link into a part of the project the copy leaves out still resolves =='
printf '%s\n' '---' 'description: Shared rule' '---' 'Shared wording' > "$PROJECT/docs/shared.md"
if MSYS=winsymlinks:nativestrict ln -s ../../docs/shared.md "$PROJECT/intelligence/rules/shared.md" 2>/dev/null \
    && [ -L "$PROJECT/intelligence/rules/shared.md" ]; then
    run
    check test "$RC" -eq 0
    check grep -q 'Shared wording' "$PROJECT/AGENTS.md"
    run --check --force
    check test "$RC" -eq 0
    rm "$PROJECT/intelligence/rules/shared.md"
else
    rm -f "$PROJECT/intelligence/rules/shared.md"
    echo '  (native symlinks unavailable ? source-link case skipped)'
fi
echo '== A source link whose target ends in a newline keeps it in the private copy =='
if newline_names_ok; then
    mkdir -p "$PROJECT/docs"
    printf '%s\n' '---' 'description: Linked rule' '---' 'Linked wording' > "$PROJECT/docs/linked.md"$'\n'
    printf '%s\n' '---' 'description: Sibling rule' '---' 'Sibling wording' > "$PROJECT/docs/linked.md"
    ln -s "../../docs/linked.md"$'\n' "$PROJECT/intelligence/rules/linked.md"
    run
    check test "$RC" -eq 0
    check grep -q 'Linked wording' "$PROJECT/AGENTS.md"
    check file_lacks 'Sibling wording' "$PROJECT/AGENTS.md"
    run --check --force
    check test "$RC" -eq 0
    rm "$PROJECT/intelligence/rules/linked.md"
    rm -rf "$PROJECT/docs"
else
    echo 'SKIP trailing-newline source link: host cannot name a file or link target with a newline'
fi

rm -rf "$PROJECT/docs"
run
check test "$RC" -eq 0

echo '== An enabled project adapter copies the whole project =='
# Its code may read any file: here one the copy set would never name.
ADAPTER_PROJECT="$TMP/adapter-project"
mkdir -p "$ADAPTER_PROJECT/intelligence/adapters" "$ADAPTER_PROJECT/intelligence/rules" "$ADAPTER_PROJECT/node_modules"
cp "$PROJECT/intelligence/rules/base.md" "$ADAPTER_PROJECT/intelligence/rules/base.md"
printf 'dependency\n' > "$ADAPTER_PROJECT/node_modules/index.js"
printf old > "$ADAPTER_PROJECT/mode"
cat > "$ADAPTER_PROJECT/intelligence.yaml" <<YAML
schema_version: "$VERSION"
sources:
  rules:
    - intelligence/rules
targets:
  probe: { enabled: true, output: ".probe" }
YAML
cat > "$ADAPTER_PROJECT/intelligence/adapters/probe.sh" <<'ADAPTER'
adapter_contract_probe() { adapter_contract_version 1; adapter_contract_owned "$1"; }
sync_to_probe() { mkdir -p "$3"; cat "$1/mode" > "$3/value"; }
ADAPTER
run_in "$ADAPTER_PROJECT"
check test "$RC" -eq 0
log_copies
run_in "$ADAPTER_PROJECT" --check --force
unlog_copies
check test "$RC" -eq 0
check grep -q '/node_modules$' "$TMP/copies"
printf new > "$ADAPTER_PROJECT/mode"
run_in "$ADAPTER_PROJECT" --check --force
check test "$RC" -eq 2
check grep -qx old "$ADAPTER_PROJECT/.probe/value"

echo '== A copy left by a check killed outright goes with its stale lock =='
LOCK="$PROJECT/.intelligence/sync.lock"
ABANDONED="$TMP/check-tmp/intelligence-check-AbCdEf"
UNMARKED="$TMP/check-tmp/intelligence-check-NoMark"
NESTED="$TMP/keep/intelligence-check-Keep/nested"
mkdir -p "$ABANDONED/project" "$UNMARKED" "$NESTED"
: > "$ABANDONED/.intelligence-check"
: > "$NESTED/.intelligence-check"
( exit 0 ) &
dead=$!
wait "$dead"
mkdir "$LOCK"
printf 'check\n' > "$LOCK/kind"
printf '%s %s %s - token\n' "$dead" "${HOSTNAME:-unknown}" "$(date +%s)" > "$LOCK/owner"
printf '%s\n' "$ABANDONED" > "$LOCK/scratch.$dead.tmpdir"
# A record is a file in the project: it removes only a directory the CLI made.
printf '%s\n' "$UNMARKED" > "$LOCK/scratch.1.tmpdir"
printf '%s\n' "$NESTED" > "$LOCK/scratch.2.tmpdir"
printf '%s\n' "check-tmp/intelligence-check-AbCdEf" > "$LOCK/scratch.3.tmpdir"
run --check
check test "$RC" -eq 0
check test ! -e "$ABANDONED"
check test -d "$UNMARKED"
check test -f "$NESTED/.intelligence-check"
check test ! -e "$LOCK"
rm -rf "$UNMARKED" "$TMP/keep"

echo '== A copy a run names in its lock goes when the lock is released =='
# The engine wrapper writes the record while the run holds the lock, as a check
# whose render subshell was killed would leave it.
RELEASED="$TMP/check-tmp/intelligence-check-GhIjKl"
mkdir -p "$RELEASED"
: > "$RELEASED/.intelligence-check"
printf '%s\n%s\n' "$LOCK" "$RELEASED" > "$TMP/operations.tmpdir"
run --force
rm "$TMP/operations.tmpdir"
check test "$RC" -eq 0
check test ! -e "$RELEASED"
check test ! -e "$LOCK"

echo '== Without a record the check renders, compares, restores and records =='
save_outputs
rm -rf "$PROJECT/.intelligence/sync-cache"
run --check
check test "$RC" -eq 0
check one_line
check has 'IS_STATUS=ok'
check has 'rendered to compare'
check rendered
check outputs_kept
check test -f "$STATE"
run --check
check test "$RC" -eq 0
check not_rendered
check test "$OUT" = 'IS_STATUS=ok IS_DETAIL=generated files are up to date'
# The record a check publishes serves sync too.
run
check test "$RC" -eq 0
check has 'Unchanged: generated files are up to date.'
check not_rendered

echo '== Without a record a source change renders, restores and records nothing =='
rm -rf "$PROJECT/.intelligence/sync-cache"
replace_line "$rule" Alpha Charlie
run --check
check test "$RC" -eq 2
check has 'rendering would change generated files'
check rendered
check outputs_kept
check test ! -e "$STATE"
check grep -qx Charlie "$rule"
cp -p "$TMP/rule-before" "$rule"
run --check
check test "$RC" -eq 0
check rendered

echo '== --force always renders: strict mode =='
run --check --force
check test "$RC" -eq 0
check rendered
check outputs_kept
replace_line "$rule" Alpha Bravo
run --check --force
check test "$RC" -eq 2
check has 'rendering would change generated files'
check rendered
check outputs_kept
cp -p "$TMP/rule-before" "$rule"

echo '== Filtered and full checks never stand in for each other =='
run --check agents
check test "$RC" -eq 0
check rendered
run --check agents
check test "$RC" -eq 0
check not_rendered
run --check
check test "$RC" -eq 0
check rendered
run --check
check not_rendered
run --check missing
check test "$RC" -eq 1
check err_has "Adapter 'missing' not found"

echo '== Changed tooling renders instead of claiming sync is needed =='
cp "$TMP/runtime/engine/lib/common.sh" "$TMP/common-before"
printf '\n# changed runtime\n' >> "$TMP/runtime/engine/lib/common.sh"
run --check
check test "$RC" -eq 0
check rendered
cp "$TMP/common-before" "$TMP/runtime/engine/lib/common.sh"
run --check
check test "$RC" -eq 0
check rendered

echo '== A record from another caller environment or root spelling answers =='
# The plugin's check starts with another PATH than the terminal's sync.
RC=0
: > "$TMP/operations"
OUT="$(cd "$PROJECT" && env PATH="$TMP/elsewhere:$PATH" LANG=C LC_ALL=C bash "$CLI" sync --check 2> "$TMP/stderr")" || RC=$?
ERR="$(cat "$TMP/stderr")"
check test "$RC" -eq 0
check not_rendered
case "${OSTYPE:-}" in
    msys*|cygwin*)
        RC=0
        : > "$TMP/operations"
        OUT="$(cd "$PROJECT" && env PWD="$(cygpath -m "$PROJECT")" bash "$CLI" sync --check 2> "$TMP/stderr")" || RC=$?
        ERR="$(cat "$TMP/stderr")"
        check test "$RC" -eq 0
        check not_rendered
        ;;
esac

echo '== A damaged record authorizes nothing =='
printf 'damaged\n' >> "$STATE"
run --check
check test "$RC" -eq 0
check rendered
run --check
check not_rendered
printf 'intelligence-sync-cache-v1 0 0 0\n' > "$STATE"
run --check
check test "$RC" -eq 0
check rendered

echo '== Executable bits count, when the host exposes them =='
generated="$PROJECT/.claude/rules/base.md"
chmod +x "$generated"
if [ -x "$generated" ]; then
    run --check
    check test "$RC" -eq 2
    check has 'rendering would change generated files'
    rm -rf "$PROJECT/.intelligence/sync-cache"
    run --check
    check test "$RC" -eq 2
    check has 'rendering would change generated files'
    check test -x "$generated"
    chmod -x "$generated"
    run --check
    check test "$RC" -eq 0
    # A generated path that is a single file a render recreates. Built-ins
    # rewrite their files in place, so a project adapter (always the render
    # path) supplies one.
    mkdir -p "$PROJECT/intelligence/adapters"
    cat > "$PROJECT/intelligence/adapters/extra.sh" <<'ADAPTER'
adapter_contract_extra() { adapter_contract_version 1; adapter_contract_owned extra.txt; }
sync_to_extra() { rm -f "$1/extra.txt"; printf custom > "$1/extra.txt"; }
ADAPTER
    printf '\n  extra:\n    enabled: true\n    output: extra.txt\n' >> "$PROJECT/intelligence.yaml"
    run
    check test "$RC" -eq 0
    chmod +x "$PROJECT/extra.txt"
    run --check
    check test "$RC" -eq 2
    check rendered
    check test -x "$PROJECT/extra.txt"
    chmod -x "$PROJECT/extra.txt"
    run --check
    check test "$RC" -eq 0
    rm -rf "$PROJECT/intelligence/adapters" "$PROJECT/extra.txt"
    cp "$TMP/manifest" "$PROJECT/intelligence.yaml"
    run
    check test "$RC" -eq 0
else
    echo 'SKIP executable-bit cases: filesystem derives executable bits from content'
fi

echo '== Links in generated paths come back as links, when links are available =='
mkdir "$TMP/link-target"
printf external > "$TMP/link-target/file"
source_link="$PROJECT/intelligence/skills/demo/assets/link"
if MSYS=winsymlinks:nativestrict ln -s "$TMP/link-target/file" "$source_link" 2>/dev/null && [ -L "$source_link" ]; then
    run
    check test "$RC" -eq 0
    check test ! -e "$PROJECT/.claude/skills/demo/assets/link"
    check test ! -e "$PROJECT/.agents/skills/demo/assets/link"
    # Skills never emit escaping links; a hand-edited generated link still
    # belongs to the rollback snapshot and must come back untouched.
    ln -s "$TMP/link-target/file" "$PROJECT/.claude/skills/demo/assets/link"
    ln -s "$TMP/link-target/file" "$PROJECT/.agents/skills/demo/assets/link"
    save_outputs
    # The fingerprint cannot carry a link, so every check takes the render path.
    run --check
    check test "$RC" -eq 2
    check rendered
    check outputs_kept
    check test "$(readlink "$PROJECT/.claude/skills/demo/assets/link")" = "$TMP/link-target/file"
    check test "$(readlink "$PROJECT/.agents/skills/demo/assets/link")" = "$TMP/link-target/file"
    rm "$source_link"
    ln -s "$PROJECT/intelligence/skills/demo/assets/data.txt" "$source_link"
    run
    check test "$RC" -eq 0
    run --check --force
    check test "$RC" -eq 0
    rm "$source_link"
    run
    check test "$RC" -eq 0
    check test ! -e "$PROJECT/.claude/skills/demo/assets/link"
else
    rm -f "$source_link"
    echo 'SKIP link cases: host cannot create native symlinks'
fi

echo '== Renderer failures keep their status, restore outputs and record nothing =='
run --check
check test "$RC" -eq 0
save_outputs
cp "$STATE" "$TMP/state-before"
awk '{ print; if ($0 == "  codex:") print "    warn_project_doc_limit: 0" }' "$TMP/manifest" > "$PROJECT/intelligence.yaml"
run --check --force
check test "$RC" -eq 1
check err_has 'restored to their pre-sync state'
check outputs_kept
check cmp "$TMP/state-before" "$STATE"
cp "$TMP/manifest" "$PROJECT/intelligence.yaml"
: > "$TMP/operations.exit2"
run --check --force
check test "$RC" -eq 1
check err_has 'Simulated renderer status 2'
rm "$TMP/operations.exit2"
run --check
check test "$RC" -eq 0

echo '== An older stamp is a warning, never applied, in CI or not =='
cp "$PROJECT/intelligence.yaml" "$TMP/manifest-current"
awk '/^schema_version:/ { print "schema_version: \"0.1.0\""; next } { print }' "$TMP/manifest-current" > "$PROJECT/intelligence.yaml"
cp "$PROJECT/intelligence.yaml" "$TMP/manifest-behind"
# A stamp edit is a manifest change; --force gives the exact answer.
run --check --force
check test "$RC" -eq 0
check one_line
check has 'IS_STATUS=ok'
check err_has 'WARNING: project versions (schema 0.1.0) trail'
check err_has 'intelligence update'
check cmp "$TMP/manifest-behind" "$PROJECT/intelligence.yaml"
CI=true run --check --force
check test "$RC" -eq 0
check err_has 'WARNING: project versions (schema 0.1.0) trail'
check cmp "$TMP/manifest-behind" "$PROJECT/intelligence.yaml"
cp "$TMP/manifest-current" "$PROJECT/intelligence.yaml"
# The forced checks recorded the older manifest; record the current one again.
run --check --force
check test "$RC" -eq 0

echo '== Errors are distinct from "sync needed" =='
awk '/^schema_version:/ { print "schema_version: \"99.0.0\""; next } { print }' "$TMP/manifest-current" > "$PROJECT/intelligence.yaml"
run --check
check test "$RC" -eq 4
check has 'IS_STATUS=ahead-of-engine'
cp "$TMP/manifest-current" "$PROJECT/intelligence.yaml"
printf 'lockfile_version: 99\npackages:\n' > "$PROJECT/intelligence.lock"
run --check
check test "$RC" -eq 1
check err_has 'invalid intelligence.lock'
check not_rendered
rm "$PROJECT/intelligence.lock"
mkdir "$TMP/empty"
run_in "$TMP/empty" --check
check test "$RC" -eq 1
check err_has 'no intelligence project found'
LOCK="$PROJECT/.intelligence/sync.lock"
mkdir "$LOCK"
printf '%s %s %s\n' "$$" "${HOSTNAME:-unknown}" "$(date +%s)" > "$LOCK/owner"
INTELLIGENCE_SYNC_LOCK_WRITER_WAIT=1 run --check
check test "$RC" -eq 1
check err_has 'another intelligence sync is running in this project'
rm -rf "$LOCK"
run --check
check test "$RC" -eq 0

echo '== A missing store is restored from the lock before the check =='
STORE_PROJECT="$TMP/store"
mkdir "$STORE_PROJECT"
OUT="$(cd "$STORE_PROJECT" && bash "$CLI" init --targets agents --no-sync 2>&1)" || fail 'offline init'
REAL_GIT="$(command -v git)"
mkdir "$TMP/no-network"
cat > "$TMP/no-network/git" <<EOF
#!/bin/bash
case "\$1" in clone|fetch|ls-remote) echo 'forbidden network acquisition' >&2; exit 91 ;; esac
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$TMP/no-network/git"
ORIGINAL_PATH="$PATH"
export PATH="$TMP/no-network:$PATH"
run_in "$STORE_PROJECT"
check test "$RC" -eq 0
cp "$STORE_PROJECT/intelligence.yaml" "$TMP/store-manifest"
cp "$STORE_PROJECT/intelligence.lock" "$TMP/store-lock"
cp "$STORE_PROJECT/AGENTS.md" "$TMP/store-agents"
rm -rf "$STORE_PROJECT/.intelligence"
run_in "$STORE_PROJECT" --check
check test "$RC" -eq 0
check one_line
check has 'IS_STATUS=ok'
check err_has 'restoring package store from intelligence.lock'
check test -d "$STORE_PROJECT/.intelligence/packages/@ainova-systems/sync"
check cmp "$TMP/store-manifest" "$STORE_PROJECT/intelligence.yaml"
check cmp "$TMP/store-lock" "$STORE_PROJECT/intelligence.lock"
check cmp "$TMP/store-agents" "$STORE_PROJECT/AGENTS.md"
# A hand-edited sources list must remain byte-identical even after restore.
awk '!/packages\/@ainova-systems\/sync\/rules/' "$STORE_PROJECT/intelligence.yaml" > "$TMP/omitted-source"
cp "$TMP/omitted-source" "$STORE_PROJECT/intelligence.yaml"
rm -rf "$STORE_PROJECT/.intelligence"
run_in "$STORE_PROJECT" --check
check test "$RC" -eq 2
check cmp "$TMP/omitted-source" "$STORE_PROJECT/intelligence.yaml"
cp "$TMP/store-manifest" "$STORE_PROJECT/intelligence.yaml"

# A restore that cannot finish is an error, never a verdict.
rm -rf "$STORE_PROJECT/.intelligence/packages"
printf 'not a directory\n' > "$STORE_PROJECT/.intelligence/packages"
run_in "$STORE_PROJECT" --check
check test "$RC" -ne 0
check test "$RC" -ne 2
check cmp "$TMP/store-agents" "$STORE_PROJECT/AGENTS.md"
export PATH="$ORIGINAL_PATH"

# Decision 0019: sources: may name a package's directory by full name or by
# alias, and both render from the store path. The cache must fingerprint that
# directory, or a change to the package's content would read as up to date.
REFS="$TMP/references"
mkdir "$REFS"
OUT="$(cd "$REFS" && bash "$CLI" init --targets claude 2>&1)" || fail 'init of the references project'
STORE_SYNC=".intelligence/packages/@ainova-systems/sync"
package_rule="$REFS/$STORE_SYNC/rules/intelligence-authoring.md"
rendered_rule="$REFS/.claude/rules/intelligence-authoring.md"
check test -f "$package_rule"
check test -f "$rendered_rule"
# respell <from> <to> — e2e-sources.sh's: the first quoted "<from>… on each
# manifest line becomes "<to>…; nothing else moves.
respell() {
    awk -v from="\"$1" -v to="\"$2" '
        { i = index($0, from); if (i) $0 = substr($0, 1, i - 1) to substr($0, i + length(from)); print }
    ' "$REFS/intelligence.yaml" > "$TMP/respelled"
    cat "$TMP/respelled" > "$REFS/intelligence.yaml"
}
# package_content_change <marker> — edit the package's rule in the store, then
# prove neither a check nor a sync answers from the record made before it.
package_content_change() {
    run_in "$REFS"
    check test "$RC" -eq 0
    run_in "$REFS" --check
    check test "$RC" -eq 0
    check not_rendered
    printf '\n%s\n' "$1" >> "$package_rule"
    run_in "$REFS" --check
    check test "$RC" -eq 2
    check has 'sources changed'
    check not_rendered
    run_in "$REFS"
    check test "$RC" -eq 0
    check rendered
    check grep -qx "$1" "$rendered_rule"
    run_in "$REFS" --check
    check test "$RC" -eq 0
    check not_rendered
}

echo '== A package source named by full name is fingerprinted at its store path =='
respell "$STORE_SYNC/" "@ainova-systems/sync/"
check grep -q '"@ainova-systems/sync/rules"' "$REFS/intelligence.yaml"
check test "$(grep -c "$STORE_SYNC" "$REFS/intelligence.yaml" || true)" -eq 0
package_content_change FULL_NAME_MARKER

echo '== A package source named by alias is fingerprinted at its store path =='
OUT="$(cd "$REFS" && bash "$CLI" package alias @ainova-systems/sync sync 2>&1)" || fail 'package alias'
respell "@ainova-systems/sync/" "sync:"
check grep -q '"sync:rules"' "$REFS/intelligence.yaml"
package_content_change ALIAS_MARKER

echo '== The comparison contract: what makes a check say same, differs or error =='
# A project adapter generates the entries a check compares, in two owned output
# paths (compared in that order): its fixture file is sourced by the adapter,
# so a case picks the entries without touching the adapter. Wrappers on PATH
# fail or reshape one tool, only for arguments that name the engine's scratch
# directory (intelligence-sync-*), where the snapshot's copies live as
# data/<n>: data/0 is the first owned path, data/1 the second.
CP="$TMP/contract-project"
CTL="$TMP/tool-control"
mkdir -p "$CP/intelligence/adapters" "$CP/intelligence/rules" "$CTL"
cp "$PROJECT/intelligence/rules/base.md" "$CP/intelligence/rules/base.md"
cat > "$CP/intelligence.yaml" <<YAML
schema_version: "$VERSION"
sources:
  rules:
    - intelligence/rules
targets:
  probe: { enabled: true, output: ".probe" }
YAML
cat > "$CP/intelligence/adapters/probe.sh" <<'ADAPTER'
adapter_contract_probe() { adapter_contract_version 1; adapter_contract_owned "$1"; adapter_contract_owned .second; }
sync_to_probe() {
    rm -rf "$3" "$1/.second"
    mkdir -p "$3" "$1/.second"
    # shellcheck source=/dev/null
    . "$1/fixture.sh"
}
ADAPTER
# A wrapper acts only on a call whose arguments name the engine's scratch
# directory, and one that fails a call once removes its marker when it fires.
# Markers (files in $CTL): fail-<tool> fails every call; reserved holds a name
# that fails any cmp or cat naming it; once-find, once-readlink and once-read
# (cmp and cat share it) and once-cmp hold a text and fail the first call
# naming it; nth
# holds a number and fails that call of cmp and cat counted together; empty,
# short and drop make the first readlink succeed without output, without its
# last byte, or without the answer for its last argument.
for tool in find readlink cmp cat; do
    {
        printf '#!/bin/bash\nD=%q\nREAL=%q\nT=%s\n' "$CTL" "$(command -v "$tool")" "$tool"
        cat <<'WRAPPER'
case "$*" in
    *intelligence-sync-*)
        if [ -e "$D/fail-$T" ]; then echo "wrapper: $T failed" >&2; exit 2; fi
        G="$T"
        case "$T" in cmp|cat) G=read ;; esac
        if [ "$G" = read ]; then
            if [ -e "$D/reserved" ]; then
                IFS= read -r p < "$D/reserved"
                case "$*" in *"$p"*) echo "wrapper: $T failed on $p" >&2; exit 2 ;; esac
            fi
            if [ -e "$D/nth" ]; then
                IFS= read -r n < "$D/nth"
                c=0
                if [ -e "$D/count" ]; then read -r c < "$D/count"; fi
                c=$((c + 1))
                echo "$c" > "$D/count"
                if [ "$c" -eq "$n" ]; then rm "$D/nth"; echo "wrapper: call $c failed" >&2; exit 2; fi
            fi
        fi
        for key in "$G" "$T"; do
            if [ -e "$D/once-$key" ]; then
                IFS= read -r p < "$D/once-$key"
                case "$*" in *"$p"*) rm "$D/once-$key"; echo "wrapper: $T failed once" >&2; exit 2 ;; esac
            fi
        done
        if [ "$T" = readlink ]; then
            if [ -e "$D/empty" ]; then rm "$D/empty"; exit 0; fi
            if [ -e "$D/short" ]; then
                rm "$D/short"
                "$REAL" "$@" > "$D/answer" || exit $?
                size="$(wc -c < "$D/answer")"
                head -c "$((size - 1))" "$D/answer"
                exit 0
            fi
            if [ -e "$D/drop" ]; then
                rm "$D/drop"
                set -- "${@:1:$(($# - 1))}"
                if [ "$#" -le 1 ]; then exit 0; fi
            fi
        fi
        ;;
esac
exec "$REAL" "$@"
WRAPPER
    } > "$TMP/tool-wrapper.$tool"
done
wrap_on() {
    local tool
    for tool in find readlink cmp cat; do
        cp "$TMP/tool-wrapper.$tool" "$TMP/instrumentation/$tool"
        chmod +x "$TMP/instrumentation/$tool"
    done
}
wrap_off() {
    local tool
    for tool in find readlink cmp cat; do rm -f "$TMP/instrumentation/$tool"; done
    rm -f "$CTL"/*
}
# arm <marker> [text] — switch a wrapper behavior on; disarm switches all off.
arm() { printf '%s\n' "${2:-}" > "$CTL/$1"; }
disarm() { rm -f "$CTL"/*; }
fired() { [ ! -e "$CTL/$1" ]; }

# Hosts: native links, a link target with an inner newline, a named pipe.
links_ok() {
    rm -f "$TMP/links-probe"
    ln -s target "$TMP/links-probe" 2>/dev/null && [ -L "$TMP/links-probe" ]
}
# inner_newline_targets_ok — the host can spell a link target with a newline
# inside it, and readlink returns that target and one newline. It asks nothing
# about a trailing newline, which BSD readlink does not report exactly.
inner_newline_targets_ok() {
    rm -rf "$TMP/inl-probe"
    mkdir "$TMP/inl-probe" || return 1
    ln -s "a"$'\n'"b" "$TMP/inl-probe/link" 2>/dev/null || return 1
    [ -L "$TMP/inl-probe/link" ] || return 1
    readlink -- "$TMP/inl-probe/link" > "$TMP/inl-probe/target" || return 1
    printf 'a\nb\n' | cmp -s - "$TMP/inl-probe/target"
}
fifo_ok() {
    rm -f "$TMP/fifo-probe"
    mkfifo "$TMP/fifo-probe" 2>/dev/null && [ -p "$TMP/fifo-probe" ]
}
# exec_bits_ok — the host keeps an executable bit a script sets.
exec_bits_ok() {
    : > "$TMP/exec-probe"
    chmod +x "$TMP/exec-probe"
    [ -x "$TMP/exec-probe" ]
}

# The entries each fixture generates: O is the first owned path, S the second.
FX_HEAD='O="$3"; S="$1/.second"; R="$1"'
FX_CONTRACT='
: > "$O/empty"
printf "a\0b\0" > "$O/nul"
printf "\377\376\200\n" > "$O/bytes"
printf "no newline" > "$O/tail"
printf "dash\n" > "$O/-dash"
printf "space\n" > "$O/two words"
mkdir "$O/dir"
printf "x\n" > "$O/dir/inner"
printf "second\n" > "$S/file"'
FX_PAIR='
printf aaa > "$O/same-1"
printf a > "$O/same-2"'
FX_FILES='
for i in 1 2 3; do printf "file %s\n" "$i" > "$O/file-$i"; done
printf "file 1\n" > "$O/copy-1"
mkdir "$O/dir-1"
printf "second\n" > "$S/file"'
FX_LINKS="$FX_FILES"'
for i in 1 2 3; do ln -s "file-$i" "$O/link-$i"; done
ln -s file "$S/link"'
FX_NLINKS='
printf "file\n" > "$O/file-1"
for i in 1 2 3; do ln -s "a
b" "$O/link-$i"; done
printf "second\n" > "$S/file"'
FX_FIFO="$FX_FILES"'
mkfifo "$O/pipe"'
FX_LINKROOT='
for i in 1 2 3; do ln -s "target-$i" "$O/link-$i"; done
printf "second\n" > "$S/file"
ln -s file "$S/link"'
FX_LONG='
pad="$(printf "%0170d" 0)"
for ((i = 1; i <= 120; i++)); do printf "file %s\n" "$i" > "$O/f$i-$pad"; done
printf "second\n" > "$S/file"'
FX_TARGET='
printf "file\n" > "$O/file"
m="$(cat "$R/mode")"
ln -s "$m
$m" "$O/link"'

# fx <fixture> — render the project with those entries, outputs written live.
fx() {
    printf '%s\n%s\n' "$FX_HEAD" "$1" > "$CP/fixture.sh"
    run_in "$CP" --force
    check test "$RC" -eq 0
}
verdict() { run_in "$CP" --check --force; }
mutate() { (cd "$CP" && eval "$1"); }
is_same() { [ "$RC" -eq 0 ] && err_lacks 'could not compare'; }
is_differs() { [ "$RC" -eq 2 ] && has 'rendering would change generated files'; }
# is_error — exit 1 with the comparison error, and no verdict printed.
is_error() {
    [ "$RC" -eq 1 ] && err_has 'could not compare the rendered output with its snapshot' \
        && ! has 'IS_STATUS' && err_lacks 'IS_STATUS' && err_lacks 'rendering would change'
}
BREAK_BYTES='printf changed > .probe/file-1'
BREAK_EXEC='chmod +x .probe/file-1'
BREAK_LINK='rm .probe/link-1; ln -s file-3 .probe/link-1'
SECOND_BYTES='printf changed > .second/file'
SECOND_NAME='touch .second/extra'
SECOND_LINK='rm .second/link; ln -s other .second/link'
wrap_on

echo '-- Entries that are the same compare as the same --'
fx "$FX_CONTRACT"
verdict
check is_same

echo '-- Names, kinds and bytes that differ are reported --'
fx "$FX_PAIR"
verdict
check is_same
# Lengths 3 and 1 become 2 and 2: a missing file boundary would hide it.
check mutate 'printf aa > .probe/same-1; printf aa > .probe/same-2'
verdict
check is_differs
fx "$FX_FILES"
check mutate 'touch .probe/extra'
verdict
check is_differs
fx "$FX_FILES"
check mutate 'rm .probe/file-1'
verdict
check is_differs
fx "$FX_FILES"
check mutate 'rm .probe/file-1; mkdir .probe/file-1'
verdict
check is_differs
fx "$FX_FILES"
check mutate 'printf changed > .probe/file-1'
verdict
check is_differs
if exec_bits_ok; then
    fx "$FX_FILES"
    check mutate 'chmod +x .probe/file-1'
    verdict
    check is_differs
else
    echo 'SKIP executable-bit cases of the comparison contract: filesystem derives executable bits from content'
fi

echo '-- A named pipe the render leaves is a difference, nothing else changed --'
if fifo_ok; then
    fx "$FX_FIFO"
    verdict
    check is_differs
else
    echo 'SKIP named-pipe case: host cannot make a named pipe'
fi

if links_ok; then
    echo '-- Links are compared by their own text, one link among several --'
    fx "$FX_LINKS"
    verdict
    check is_same
    # A file that became a link to a file with the same bytes.
    check mutate 'rm .probe/file-1; ln -s copy-1 .probe/file-1'
    verdict
    check is_differs
    fx "$FX_LINKS"
    check mutate 'rm .probe/link-1; mkdir .probe/link-1'
    verdict
    check is_differs
    fx "$FX_LINKS"
    check mutate 'rm .probe/link-2; ln -s file-3 .probe/link-2'
    verdict
    check is_differs
    # The link's spelling counts, not the file it reaches.
    fx "$FX_LINKS"
    check mutate 'rm .probe/link-2; ln -s ./file-2 .probe/link-2'
    verdict
    check is_differs
    check test "$(readlink "$CP/.probe/link-2")" = ./file-2
    fx "$FX_LINKS"

    echo '-- A check that cannot list, read a link or compare bytes is an error --'
    for tool in find readlink cmp; do
        : > "$CTL/fail-$tool"
        verdict
        check is_error
        disarm
    done

    echo '-- A difference and a failure: the one met first in the order of the walk answers --'
    if exec_bits_ok; then
        check mutate 'chmod +x .probe/file-1'
        verdict
        check is_differs
        # A file's bytes are read before its executable bit is looked at.
        arm reserved /data/0/file-1
        verdict
        check is_error
        disarm
        fx "$FX_LINKS"
    else
        echo 'SKIP executable-bit cases of the comparison contract: filesystem derives executable bits from content'
    fi
    for second in "$SECOND_BYTES" "$SECOND_NAME" "$SECOND_LINK"; do
        check mutate "$second"
        arm reserved /data/0/file-1
        verdict
        check is_error
        disarm
        fx "$FX_LINKS"
    done
    for first in "$BREAK_BYTES" "$BREAK_LINK" "$BREAK_EXEC"; do
        if [ "$first" = "$BREAK_EXEC" ] && ! exec_bits_ok; then continue; fi
        check mutate "$first"
        arm reserved /data/1/file
        verdict
        check is_differs
        disarm
        fx "$FX_LINKS"
    done

    echo '-- A failure that passes on a second try still ends the check --'
    for once in "find intelligence-sync-" "readlink intelligence-sync-" "cmp intelligence-sync-" "read /data/0/file-2"; do
        group="${once%% *}"
        text="${once#* }"
        arm "once-$group" "$text"
        verdict
        check is_error
        check fired "once-$group"
        disarm
        check mutate "$SECOND_BYTES"
        arm "once-$group" "$text"
        verdict
        check is_error
        check fired "once-$group"
        disarm
        fx "$FX_LINKS"
    done
    check mutate "$SECOND_LINK"
    arm once-read /data/0/file-2
    verdict
    check is_error
    check fired once-read
    disarm
    fx "$FX_LINKS"
    # The listing of the second path fails once after the first path differed:
    # the difference is met first, so nothing fails.
    for first in "$BREAK_BYTES" "$BREAK_LINK" "$BREAK_EXEC"; do
        if [ "$first" = "$BREAK_EXEC" ] && ! exec_bits_ok; then continue; fi
        check mutate "$first"
        arm once-find /data/1
        verdict
        check is_differs
        disarm
        fx "$FX_LINKS"
    done

    echo '-- The first read fails once, but a link of a first path with no file differs first --'
    fx "$FX_LINKROOT"
    check mutate 'rm .probe/link-2; ln -s changed .probe/link-2'
    arm once-cmp intelligence-sync-
    verdict
    check is_differs
    disarm
    fx "$FX_LINKS"

    echo '-- A read of the second path that fails once, beside the first path --'
    for read in "read /data/1/file" "readlink /data/1/link"; do
        group="${read%% *}"
        text="${read#* }"
        arm "once-$group" "$text"
        verdict
        check is_error
        check fired "once-$group"
        disarm
        for first in "$BREAK_BYTES" "$BREAK_LINK" "$BREAK_EXEC"; do
            if [ "$first" = "$BREAK_EXEC" ] && ! exec_bits_ok; then continue; fi
            check mutate "$first"
            arm "once-$group" "$text"
            verdict
            check is_differs
            disarm
            fx "$FX_LINKS"
        done
    done

    echo '-- A link read that returns nothing or too little is an error --'
    for kind in empty short; do
        arm "$kind"
        verdict
        check is_error
        check fired "$kind"
        disarm
    done
    if inner_newline_targets_ok; then
        fx "$FX_NLINKS"
        verdict
        check is_same
        # One of several links changes its target after the first line.
        check mutate 'rm .probe/link-2; ln -s "a
c" .probe/link-2'
        verdict
        check is_differs
        fx "$FX_NLINKS"
        for kind in empty short drop; do
            arm "$kind"
            verdict
            check is_error
            check fired "$kind"
            disarm
        done
        # One file, one link: the answer left out for the last argument.
        printf x > "$CP/mode"
        fx "$FX_TARGET"
        printf y > "$CP/mode"
        verdict
        check is_differs
        arm drop
        verdict
        check is_error
        check fired drop
        disarm
        rm -f "$CP/mode"
    else
        echo 'SKIP inner-newline link cases: host cannot spell a link target with a newline inside it'
    fi
else
    echo 'SKIP link cases: host cannot create native symlinks'
fi

echo '-- Many files across several chunks of path names --'
fx "$FX_LONG"
verdict
check is_same
arm nth 5
verdict
check is_error
check fired nth
disarm
check mutate 'for f in .probe/f*; do printf different > "$f"; done'
arm nth 5
verdict
check is_differs
disarm
wrap_off

echo '== The comparison starts no process per generated entry =='
# Wrappers log each cmp, cat, readlink, find and wc started on the engine's
# scratch directory or on the private copy it renders in (the rendered side),
# after the engine line in the operations log, and each ln on the scratch
# directory only: the adapter's own ln writes into the private copy. Each cat
# and readlink on the scratch directory logs to tool-args its tool and first
# path, a tab, and the last snapshot path it reads, so a blank in the temporary
# directory splits nothing; only calls there meet the markers. A cp
# that restores the snapshot records the size of every file the engine holds
# beside it. Markers in $CTL, as in the contract cases: fail-<tool> fails every
# call; once-read (cmp and cat) and once-readlink fail the first call naming
# their text; on the snapshot's copies (/data/), fail-cat-data fails every cat,
# and cat-empty, cat-short and cat-drop make the first cat succeed without
# output, without its last byte, or without the file named in the marker.
# The contract cases ran their own wrappers by these names: forget where
# they were, so each wrapper execs the real tool.
hash -r
for tool in cmp cat readlink find wc ln cp; do
    {
        printf '#!/bin/bash\nD=%q\nLOG=%q\nARGS=%q\nSIZES=%q\nREAL=%q\nT=%s\n' "$CTL" "$TMP/operations" \
            "$TMP/tool-args" "$TMP/scratch-sizes" "$(command -v "$tool")" "$tool"
        cat <<'WRAPPER'
case "$T $*" in
    "ln "*|"cp "*|*intelligence-sync-*) ;;
    *intelligence-check-*) echo "$T" >> "$LOG" ;;
esac
case "$*" in
    *intelligence-sync-*)
        if [ "$T" = cp ]; then
            case "${2:-}" in
                *intelligence-sync-*/data/*)
                    for f in "${2%/data/*}"/*; do
                        if [ -f "$f" ] && [ ! -L "$f" ]; then
                            printf '%s %s\n' "$(wc -c < "$f" | tr -d ' ')" "$f" >> "$SIZES"
                        fi
                    done
                    ;;
            esac
            exec "$REAL" "$@"
        fi
        echo "$T" >> "$LOG"
        case "$T" in
            cat|readlink)
                last="${!#}"
                if [ "$T" = readlink ] && [ "$#" -ge 5 ]; then k=$(($# - 3)); last="${!k}"; fi
                printf '%s %s\t%s\n' "$T" "${2:-}" "$last" >> "$ARGS"
                ;;
        esac
        if [ -e "$D/fail-$T" ]; then echo "wrapper: $T failed" >&2; exit 2; fi
        G="$T"
        case "$T" in cmp|cat) G=read ;; esac
        for key in "$G" "$T"; do
            if [ -e "$D/once-$key" ]; then
                IFS= read -r p < "$D/once-$key"
                case "$*" in *"$p"*) rm "$D/once-$key"; echo "wrapper: $T failed once" >&2; exit 2 ;; esac
            fi
        done
        case "$T $*" in
            "cat "*/data/*)
                if [ -e "$D/fail-cat-data" ]; then echo "wrapper: cat failed" >&2; exit 2; fi
                if [ -e "$D/cat-empty" ]; then rm "$D/cat-empty"; exit 0; fi
                if [ -e "$D/cat-short" ]; then
                    rm "$D/cat-short"
                    "$REAL" "$@" > "$D/answer" || exit $?
                    size="$(wc -c < "$D/answer")"
                    head -c "$((size - 1))" "$D/answer"
                    exit 0
                fi
                if [ -e "$D/cat-drop" ]; then
                    IFS= read -r p < "$D/cat-drop"
                    rm "$D/cat-drop"
                    kept=()
                    for a in "$@"; do
                        case "$a" in *"$p") ;; *) kept+=("$a") ;; esac
                    done
                    exec "$REAL" "${kept[@]}"
                fi
                ;;
        esac
        ;;
esac
exec "$REAL" "$@"
WRAPPER
    } > "$TMP/count-wrapper.$tool"
done
count_on() {
    local tool
    for tool in cmp cat readlink find wc ln cp; do
        cp "$TMP/count-wrapper.$tool" "$TMP/instrumentation/$tool"
        chmod +x "$TMP/instrumentation/$tool"
    done
}
count_off() {
    local tool
    for tool in cmp cat readlink find wc ln cp; do rm -f "$TMP/instrumentation/$tool"; done
    rm -f "$CTL"/*
}
# tally <tool> — how many times the engine started it on its scratch directory.
tally() { awk -v t="$1" 'seen && $0 == t { n++ } $0 == "engine" { seen = 1 } END { print n + 0 }' "$TMP/operations"; }
# counted — a check whose tool starts are kept in COUNTS and N_<tool>.
counted() {
    : > "$TMP/tool-args"
    : > "$TMP/scratch-sizes"
    verdict
    N_cmp="$(tally cmp)"; N_cat="$(tally cat)"; N_readlink="$(tally readlink)"
    N_find="$(tally find)"; N_wc="$(tally wc)"; N_ln="$(tally ln)"
    COUNTS="cmp=$N_cmp cat=$N_cat readlink=$N_readlink find=$N_find wc=$N_wc ln=$N_ln"
}
# fx_n <fixture> <n> — render a fixture that reads its size from the project.
fx_n() { printf '%s\n' "$2" > "$CP/count"; fx "$1"; }
newline_files_ok() {
    rm -f "$TMP/nl-file-probe"*
    : > "$TMP/nl-file-probe"$'\n'"name" 2>/dev/null && [ -f "$TMP/nl-file-probe"$'\n'"name" ]
}
file_limit_ok() { (ulimit -f 20) 2>/dev/null; }
# limited_verdict — a check under a file size limit of 20 KiB.
limited_verdict() {
    RC=0
    : > "$TMP/operations"
    : > "$TMP/tool-args"
    OUT="$(cd "$CP" && ulimit -f 20 && bash "$CLI" sync --check --force 2> "$TMP/stderr")" || RC=$?
    ERR="$(cat "$TMP/stderr")"
}
FX_MANY='
read -r n < "$R/count"
for ((i = 0; i < n; i++)); do printf "file %s\n" "$i" > "$O/file-$i"; mkdir "$O/dir-$i"; done
printf "second\n" > "$S/file"'
FX_MANY_LINKS='
for ((i = 0; i < n; i++)); do ln -s "file-$i" "$O/link-$i"; done
ln -s file "$S/link"'
FX_NMANY='
read -r n < "$R/count"
for ((i = 0; i < n; i++)); do
    printf "file %s\n" "$i" > "$O/file-$i"
    mkdir "$O/dir-$i"
    ln -s "a
b" "$O/link-$i"
done
printf "second\n" > "$S/file"
ln -s "a
b" "$S/link"'
FX_CHUNKS='
pad="$(printf "%0200d" 0)"
for ((i = 1; i <= 150; i++)); do printf "file %s\n" "$i" > "$O/f$i-$pad"; done
printf "second\n" > "$S/file"'
FX_CHUNK_LINKS='
for ((i = 1; i <= 150; i++)); do ln -s "f$i-$pad" "$O/l$i-$pad"; done'
FX_NLNAME='
printf "one\n" > "$O/file-1"
printf "two\n" > "$O/file-2"
printf "three\n" > "$O/line
break"'
# GNU wc quotes such a name: two newlines in a row share one escape, and a
# quote or a tab beside them takes another.
FX_NLNAMES='
printf "one\n" > "$O/file-1"
printf "two\n" > "$O/file-2"
printf "three\n" > "$O/it'"'"'s	two

breaks"'
FX_THREE='
printf "one\n" > "$O/file-1"
printf "two\n" > "$O/file-2"
printf "three\n" > "$O/file-3"'
FX_SINGLE='
rm -rf "$O"
printf "single\n" > "$O"'
FX_BIG='
s=x
for ((i = 0; i < 18; i++)); do s="$s$s"; done
for i in 1 2 3; do printf "%s" "$s" > "$O/big-$i"; done'
FX_TWOLINKS='
ln -s first "$O/link-a"
ln -s second "$O/link-b"'
FX_DROP='
printf "a\n" > "$O/a-file"
: > "$O/e-empty"
printf "z\n" > "$O/z-file"'
FX_LIMIT_FILES='
s="$(printf "%08000d" 0)"
for i in 1 2 3; do printf "%s" "$s" > "$O/part-$i"; done'
FX_LIMIT_LINKS='
for ((i = 1; i <= 40; i++)); do ln -s "$(printf "%0900d" "$i")" "$O/long-$i"; done'
count_on

echo '-- A larger fixture within one chunk starts the same processes --'
fx_many="$FX_MANY"
if links_ok; then fx_many="$FX_MANY$FX_MANY_LINKS"; fi
fx_n "$fx_many" 3
counted
check is_same
SMALL="$COUNTS"
SMALL_cmp="$N_cmp"; SMALL_cat="$N_cat"; SMALL_readlink="$N_readlink"; SMALL_wc="$N_wc"
fx_n "$fx_many" 30
counted
check is_same
check test "$COUNTS" = "$SMALL"
if links_ok; then
    check test "$N_ln" -eq 1
    if inner_newline_targets_ok; then
        echo '-- The same with link targets that hold an inner newline --'
        fx_n "$FX_NMANY" 3
        counted
        check is_same
        check test "$N_ln" -eq 1
        NSMALL="$COUNTS"
        fx_n "$FX_NMANY" 30
        counted
        check is_same
        check test "$COUNTS" = "$NSMALL"
    else
        echo 'SKIP inner-newline count cases: host cannot spell a link target with a newline inside it'
    fi
fi

echo '-- Long names across several chunks start a fixed number of processes per chunk --'
fx_chunks="$FX_CHUNKS"
if links_ok; then fx_chunks="$FX_CHUNKS$FX_CHUNK_LINKS"; fi
fx "$fx_chunks"
counted
check is_same
# One cat per side, one cmp of the streams and one wc for every chunk of files.
check test "$N_wc" -ge $((SMALL_wc + 2))
check test $((N_cat - SMALL_cat)) -eq $((2 * (N_wc - SMALL_wc)))
check test "$N_cmp" -le $((N_wc + 1))
check test "$N_cmp" -gt "$SMALL_cmp"
for n in "$N_cmp" "$N_cat" "$N_wc" "$N_readlink"; do check test "$n" -lt 150; done
if links_ok; then
    check test "$N_readlink" -gt "$SMALL_readlink"
    check test $((N_readlink - SMALL_readlink)) -le $((N_wc - SMALL_wc + 1))
    check test "$N_ln" -eq 1
fi
# The files of the first and of the last chunk, as the batch read them.
grep '^cat .*/data/0/' "$TMP/tool-args" > "$TMP/chunk-args"
check test "$(wc -l < "$TMP/chunk-args")" -ge 3
IFS=$'\t' read -r head last < "$TMP/chunk-args"
first_file="${head##*/}"
IFS=$'\t' read -r head last <<< "$(tail -n 1 "$TMP/chunk-args")"
last_file="${last##*/}"
check test "$first_file" != "$last_file"
if links_ok; then
    grep '^readlink .*/data/0/' "$TMP/tool-args" > "$TMP/chunk-args"
    IFS=$'\t' read -r head last < "$TMP/chunk-args"
    first_link="${head##*/}"
    IFS=$'\t' read -r head last <<< "$(tail -n 1 "$TMP/chunk-args")"
    last_link="${last##*/}"
    check test "$first_link" != "$last_link"
fi
for name in "$first_file" "$last_file"; do
    check test -f "$CP/.probe/$name"
    check mutate "printf changed > '.probe/$name'"
    verdict
    check is_differs
    fx "$fx_chunks"
done
if links_ok; then
    for name in "$first_link" "$last_link"; do
        check test -L "$CP/.probe/$name"
        check mutate "rm '.probe/$name'; ln -s other '.probe/$name'"
        verdict
        check is_differs
        fx "$fx_chunks"
    done
    if inner_newline_targets_ok; then
        echo '-- Targets with an inner newline across several chunks need one boundary link --'
        fx "$FX_CHUNKS"'
for ((i = 1; i <= 150; i++)); do ln -s "a
$i" "$O/l$i-$pad"; done'
        counted
        check is_same
        check test "$N_ln" -eq 1
        check test "$N_readlink" -lt 150
    fi
fi

echo '-- An output without a link makes no boundary link --'
fx "$FX_THREE"
counted
check is_same
check test "$N_ln" -eq 0
THREE="$COUNTS"

echo '-- A file name with a newline among several files is read by the batch --'
if newline_files_ok; then
    for fixture in "$FX_NLNAME" "$FX_NLNAMES"; do
        fx "$fixture"
        counted
        check is_same
        check test "$COUNTS" = "$THREE"
        check mutate "printf changed > .probe/file-2"
        verdict
        check is_differs
    done
else
    echo 'SKIP newline file-name case: host cannot name a file with a newline'
fi

echo '-- An output path that is a single file starts one cmp and no cat --'
fx ''
counted
check is_same
EMPTY_cmp="$N_cmp"; EMPTY_cat="$N_cat"
fx "$FX_SINGLE"
counted
check is_same
check test "$N_cmp" -eq $((EMPTY_cmp + 1))
check test "$N_cat" -eq "$EMPTY_cat"
fx ''

echo '-- A link that differs beside several files: the files are read too --'
if links_ok; then
    fx "$FX_LINKS"
    : > "$TMP/tool-args"
    check mutate "$BREAK_LINK"
    verdict
    check is_differs
    check grep -q '^cat .*/data/0/' "$TMP/tool-args"
    fx "$FX_LINKS"
fi

echo '-- A first-byte difference in files larger than a pipe buffer --'
fx "$FX_BIG"
counted
check is_same
# Nothing the size of a generated file is left beside the snapshot.
check test -s "$TMP/scratch-sizes"
check awk '$1 >= 262144 { exit 1 }' "$TMP/scratch-sizes"
BIG_FIRST='{ printf y; tail -c +2 .probe/big-2; } > .probe/big-2.new; mv .probe/big-2.new .probe/big-2'
check mutate "$BIG_FIRST"
counted
check is_differs
check test -s "$TMP/scratch-sizes"
check awk '$1 >= 262144 { exit 1 }' "$TMP/scratch-sizes"
fx ''

echo '-- One of two files differs while the first read of the other fails once --'
fx "$FX_PAIR"
for pair in "same-1 same-2" "same-2 same-1"; do
    changed="${pair%% *}"
    other="${pair#* }"
    check mutate "printf b > '.probe/$changed'"
    arm once-read "/data/0/$other"
    verdict
    check is_error
    check fired once-read
    disarm
    fx "$FX_PAIR"
done
if links_ok; then
    echo '-- One of two links differs while the first read of the other fails once --'
    fx "$FX_TWOLINKS"
    for pair in "link-a link-b" "link-b link-a"; do
        changed="${pair%% *}"
        other="${pair#* }"
        check mutate "rm '.probe/$changed'; ln -s changed '.probe/$changed'"
        arm once-readlink "/data/0/$other"
        verdict
        check is_error
        check fired once-readlink
        disarm
        fx "$FX_TWOLINKS"
    done
fi

echo '-- A batch that fails on its own answers as the pairs one by one do --'
fx "$FX_FILES"
arm fail-cat-data
verdict
check is_same
check mutate "$BREAK_BYTES"
verdict
check is_differs
disarm
for kind in cat-empty cat-short "cat-drop /data/0/file-2"; do
    fx "$FX_FILES"
    arm $kind
    verdict
    check is_same
    check fired "${kind%% *}"
    check mutate "$BREAK_BYTES"
    arm $kind
    verdict
    check is_differs
    check fired "${kind%% *}"
    disarm
done
# The file left out is empty in the render, so both streams hold the same bytes.
fx "$FX_DROP"
check mutate 'printf x > .probe/e-empty'
arm cat-drop /data/0/e-empty
verdict
check is_differs
check fired cat-drop
disarm
fx_failing="$FX_FILES"
if links_ok; then fx_failing="$FX_LINKS"; fi
for tool in wc ln; do
    if [ "$tool" = ln ] && ! links_ok; then continue; fi
    fx "$fx_failing"
    arm "fail-$tool"
    counted
    check is_same
    check test "$N_cmp" -ge 4
    check mutate "$BREAK_BYTES"
    verdict
    check is_differs
    disarm
done

echo '-- A file size limit that only a joined output exceeds --'
if file_limit_ok; then
    fx "$FX_LIMIT_FILES"
    limited_verdict
    check is_same
    check test "$(tally cmp)" -ge 3
    if links_ok; then
        fx "$FX_LIMIT_LINKS"
        limited_verdict
        check is_same
        check test "$(tally readlink)" -ge 80
        check mutate 'rm .probe/long-1; ln -s other .probe/long-1'
        limited_verdict
        check is_differs
        check test "$(tally readlink)" -ge 80
    fi
else
    echo 'SKIP file-size-limit cases: host does not allow ulimit -f'
fi
fx ''
count_off

echo "== sync-check: $checks checks passed =="
