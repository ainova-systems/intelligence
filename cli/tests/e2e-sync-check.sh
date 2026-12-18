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

echo "== sync-check: $checks checks passed =="
