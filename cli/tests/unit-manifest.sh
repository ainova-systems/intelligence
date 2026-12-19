#!/bin/bash
# Unit suite for cli/lib/manifest.sh (the quoted-key qmap parser/editors) and
# cli/lib/lockfile.sh (top_scalar + the \x1f-separated lock round-trip).
set -euo pipefail
REPO="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
fail=0
chk() { if ! "$@" >/dev/null 2>&1; then echo "FAIL: $*"; fail=1; fi; }
chknot() { if "$@" >/dev/null 2>&1; then echo "FAIL(not): $*"; fail=1; fi; }

export CLI_DIR="$REPO/cli"
export IS_ENGINE_DIR="$REPO/engine"
# shellcheck source=/dev/null
source "$CLI_DIR/lib/cli-common.sh"

SEP=$'\x1f'
eq() { [ "$1" = "$2" ]; }
# die() exits, so every die-path runs in a subshell.
name_ok() { ( assert_valid_pkg_name "$1" ); }
has_key() { qmap_keys "$1" "$2" | grep -qxF -- "$3"; }
# row_is <lock> <name> <field-no> <want> — assert one column of one TSV row.
row_is() {
    lock_to_tsv "$1" | awk -F"$SEP" -v n="$2" -v f="$3" -v want="$4" \
        '$1 == n { if ($f == want) ok = 1 } END { exit !ok }'
}
tsv_fields_ok() { lock_to_tsv "$1" | awk -F"$SEP" 'NF != 6 { bad = 1 } END { exit bad }'; }
# section_has <file> <section> <text> — text appears inside sources.<section>.
section_has() {
    awk -v sec="$2" '
        { sub(/\r$/, "") }
        /^sources:[ \t]*$/ { ins = 1; next }
        ins && /^[^ #]/ { ins = 0; f = 0 }
        ins && $0 ~ "^  " sec ":[ \t]*$" { f = 1; next }
        ins && /^  [A-Za-z_]/ { f = 0 }
        f { print }
    ' "$1" | grep -qF -- "$3"
}

echo "== qmap_keys / qmap_field / qmap_value =="
M1="$OUT/m1.yaml"
cat > "$M1" <<'EOF'
# reader fixture
project:
  name: unit

packages:
  "@acme/one":
    version: "^1.0.0"
    url: "https://github.com/acme/one.git"
    path: skills # store subdir
  "@acme/two":
    url: "git+file:///tmp/pack.git"
    version: 2.0.0 # unquoted

registries:
  "@acme": "https://registry.example/acme/index.yaml"
  "@beta": beta-unquoted # comment

other:
  "@ghost": "nope"
EOF
chk eq "$(qmap_keys "$M1" packages | tr '\n' ',')" "@acme/one,@acme/two,"
chk eq "$(qmap_keys "$M1" registries | tr '\n' ',')" "@acme,@beta,"
chknot has_key "$M1" registries "@ghost"    # block ends at the next top-level key
chknot has_key "$M1" packages "@acme"       # other blocks are ignored
chk eq "$(qmap_keys "$M1" other | tr '\n' ',')" "@ghost,"
: > "$OUT/empty.yaml"
chk eq "$(qmap_keys "$OUT/empty.yaml" packages)" ""
chk qmap_keys "$OUT/absent.yaml" packages   # missing file: rc 0, no output
chk eq "$(qmap_keys "$OUT/absent.yaml" packages)" ""

chk eq "$(qmap_field "$M1" packages "@acme/one" version)" "^1.0.0"
chk eq "$(qmap_field "$M1" packages "@acme/one" url)" "https://github.com/acme/one.git"
chk eq "$(qmap_field "$M1" packages "@acme/one" path)" "skills"
chk eq "$(qmap_field "$M1" packages "@acme/two" url)" "git+file:///tmp/pack.git"
chk eq "$(qmap_field "$M1" packages "@acme/two" version)" "2.0.0"
chk eq "$(qmap_field "$M1" packages "@acme/one" sha)" ""
chk eq "$(qmap_field "$M1" packages "@acme/none" url)" ""

chk eq "$(qmap_value "$M1" registries "@acme")" "https://registry.example/acme/index.yaml"
chk eq "$(qmap_value "$M1" registries "@beta")" "beta-unquoted"
chk eq "$(qmap_value "$M1" registries "@none")" ""
chk eq "$(qmap_value "$M1" other "@ghost")" "nope"

echo "== fieldrows / tops: one pass answers what the per-field readers answer =="
# Every row repeats what qmap_keys lists and qmap_field decodes, empty fields
# included, so preflight can read all packages in one pass.
fieldrows_match() {
    local file="$1" name url path version
    while IFS="$SEP" read -r name url path version; do
        [ "$url" = "$(qmap_field "$file" packages "$name" url)" ] || return 1
        [ "$path" = "$(qmap_field "$file" packages "$name" path)" ] || return 1
        [ "$version" = "$(qmap_field "$file" packages "$name" version)" ] || return 1
    done <<< "$(_qmap_read fieldrows "$file" packages '' 'url path version')"
    [ "$(_qmap_read fieldrows "$file" packages '' 'url' | cut -d"$SEP" -f1)" = "$(qmap_keys "$file" packages)" ]
}
chk fieldrows_match "$M1"
chk eq "$(_qmap_read fieldrows "$M1" packages '' 'url path version' | sed -n 2p)" "@acme/two${SEP}git+file:///tmp/pack.git${SEP}${SEP}2.0.0"
chk eq "$(_qmap_read fieldrows "$OUT/absent.yaml" packages '' 'url')" ""
M1D="$OUT/m1-duplicate.yaml"
printf 'packages:\n  "@a/x":\n    version: "1"\n  "@a/x":\n    version: "2"\n' > "$M1D"
chk fieldrows_match "$M1D"
# Several top-level scalars in one pass, first occurrence like top_scalar.
TOPS="$OUT/tops.yaml"
printf 'name: "first"\nurl: https://h/r.git # note\nname: "second"\nblock:\n  "k": "v"\n' > "$TOPS"
chk eq "$(_qmap_read tops "$TOPS" '' 'name url absent' | tr '\n' ',')" "name${SEP}first,url${SEP}https://h/r.git,"
chk eq "$(_qmap_read tops "$TOPS" '' 'url' | cut -d"$SEP" -f2)" "$(top_scalar "$TOPS" url)"
chk eq "$SYNC_PKG_NAME" "$(top_scalar "$CLI_DIR/engine-package.yaml" name)"
chk eq "$SYNC_PKG_URL" "$(top_scalar "$CLI_DIR/engine-package.yaml" url)"
chk eq "$SYNC_PKG_PATH" "$(top_scalar "$CLI_DIR/engine-package.yaml" path)"
chk eq "$DEFAULT_REGISTRY_URL" "$(top_scalar "$CLI_DIR/engine-package.yaml" default_registry)"

echo "== qmap_set =="
M2A="$OUT/m2a.yaml"
cat > "$M2A" <<'EOF'
project:
  name: unit

packages:
  "@acme/one":
    version: "^1.0.0"

targets:
  agents: { enabled: true }
EOF
qmap_set "$M2A" packages "@acme/one" url "https://h/one.git"
chk eq "$(qmap_field "$M2A" packages "@acme/one" url)" "https://h/one.git"
chk eq "$(qmap_field "$M2A" packages "@acme/one" version)" "^1.0.0"
qmap_set "$M2A" packages "@acme/new" version "0.1.0"
chk eq "$(qmap_keys "$M2A" packages | tr '\n' ',')" "@acme/one,@acme/new,"
chk eq "$(qmap_field "$M2A" packages "@acme/new" version)" "0.1.0"
chk eq "$(qmap_field "$M2A" packages "@acme/one" version)" "^1.0.0"

M2C="$OUT/m2c.yaml"
printf 'project:\n  name: unit\n' > "$M2C"
qmap_set "$M2C" packages "@acme/one" url "file:///p"
chk eq "$(qmap_field "$M2C" packages "@acme/one" url)" "file:///p"
chk eq "$(grep -c '^packages:' "$M2C")" "1"

# Replace-in-place must preserve every untouched byte (comments, blank
# lines, siblings) — assert the full file, then assert idempotency.
M2B="$OUT/m2b.yaml"
cat > "$M2B" <<'EOF'
# header comment
project:
  name: unit  # inline comment

packages:
  "@acme/one":
    version: "^1.0.0"
    url: "https://h/one.git"
  "@acme/two":
    version: "3.3.3"

# trailing comment
end: "yes"
EOF
cat > "$OUT/m2b.expect" <<'EOF'
# header comment
project:
  name: unit  # inline comment

packages:
  "@acme/one":
    version: "^2.0.0"
    url: "https://h/one.git"
  "@acme/two":
    version: "3.3.3"

# trailing comment
end: "yes"
EOF
qmap_set "$M2B" packages "@acme/one" version "^2.0.0"
chk diff "$OUT/m2b.expect" "$M2B"
chk eq "$(qmap_field "$M2B" packages "@acme/two" version)" "3.3.3"
cp "$M2B" "$OUT/m2b.once"
qmap_set "$M2B" packages "@acme/one" version "^2.0.0"
chk diff "$OUT/m2b.once" "$M2B"

echo "== qmap_set_value =="
M3="$OUT/m3.yaml"
cat > "$M3" <<'EOF'
project:
  name: unit

registries:
  "@acme": "https://old.example/idx.yaml"
EOF
qmap_set_value "$M3" registries "@acme" "https://new.example/idx.yaml"
chk eq "$(qmap_value "$M3" registries "@acme")" "https://new.example/idx.yaml"
chk eq "$(grep -c '"@acme":' "$M3")" "1"
qmap_set_value "$M3" registries "@beta" "file:///b"
chk eq "$(qmap_value "$M3" registries "@beta")" "file:///b"
chk eq "$(qmap_value "$M3" registries "@acme")" "https://new.example/idx.yaml"

M3B="$OUT/m3b.yaml"
printf 'project:\n  name: unit\n' > "$M3B"
qmap_set_value "$M3B" registries "@acme" "https://x/idx.yaml"
chk eq "$(grep -c '^registries:' "$M3B")" "1"
chk eq "$(qmap_value "$M3B" registries "@acme")" "https://x/idx.yaml"

echo "== qmap_delete_key =="
M4="$OUT/m4.yaml"
cat > "$M4" <<'EOF'
packages:
  "@acme/one":
    version: "^1.0.0"
    url: "https://h/one.git"
  "@acme/two":
    version: "2.0.0"

registries:
  "@acme": "https://x/idx.yaml"
EOF
qmap_delete_key "$M4" packages "@acme/one"
chknot has_key "$M4" packages "@acme/one"
chknot grep -q 'https://h/one.git' "$M4"     # 4-indent fields went with the key
chk eq "$(qmap_field "$M4" packages "@acme/two" version)" "2.0.0"
chk eq "$(grep -c '^packages:' "$M4")" "1"   # block header stays
qmap_delete_key "$M4" registries "@acme"     # flat single-line form
chk eq "$(qmap_value "$M4" registries "@acme")" ""
chk eq "$(grep -c '^registries:' "$M4")" "1"
cp "$M4" "$OUT/m4.before"
qmap_delete_key "$M4" packages "@acme/none"  # nonexistent key: no-op
chk diff "$OUT/m4.before" "$M4"

echo "== qmap_delete_field =="
M4F="$OUT/m4-field.yaml"
cat > "$M4F" <<'EOF'
packages:
  "@acme/one":
    version: "^1.0.0"
    url: "https://h/one.git"
    path: "skills"
  "@acme/two":
    ref: "main"
EOF
qmap_delete_field "$M4F" packages "@acme/one" url
qmap_delete_field "$M4F" packages "@acme/one" path
chk eq "$(qmap_field "$M4F" packages "@acme/one" version)" "^1.0.0"
chk eq "$(qmap_field "$M4F" packages "@acme/one" url)" ""
chk eq "$(qmap_field "$M4F" packages "@acme/one" path)" ""
chk eq "$(qmap_field "$M4F" packages "@acme/two" ref)" "main"
cp "$M4F" "$OUT/m4-field.once"
qmap_delete_field "$M4F" packages "@acme/one" url
chk diff "$OUT/m4-field.once" "$M4F"

echo "== registries_add: placement, trust order, idempotence =="
# The gap below the last entry belongs to what follows the list, so every
# placement is asserted on the full file.
# A blank line before the next key stays between the list and that key.
MR_BLANK="$OUT/registries-blank.yaml"
cat > "$MR_BLANK" <<'EOF'
project:
  name: unit

registries:
  - "https://h/a.git"

packages:
  "@acme/one":
    version: "^1.0.0"
EOF
cat > "$OUT/registries-blank.expect" <<'EOF'
project:
  name: unit

registries:
  - "https://h/a.git"
  - "https://h/new.git"

packages:
  "@acme/one":
    version: "^1.0.0"
EOF
registries_add "$MR_BLANK" "https://h/new.git"
chk diff "$OUT/registries-blank.expect" "$MR_BLANK"
chk eq "$(registries_list "$MR_BLANK" | tr '\n' ',')" "https://h/a.git,https://h/new.git,"
cp "$MR_BLANK" "$OUT/registries-blank.once"
registries_add "$MR_BLANK" "https://h/new.git"
chk diff "$OUT/registries-blank.once" "$MR_BLANK"

# A comment that introduces the next key stays with it.
MR_COMMENT="$OUT/registries-comment.yaml"
cat > "$MR_COMMENT" <<'EOF'
project:
  name: unit

registries:
  - "https://h/a.git"

# Packages this project installs.

packages:
  "@acme/one":
    version: "^1.0.0"
EOF
cat > "$OUT/registries-comment.expect" <<'EOF'
project:
  name: unit

registries:
  - "https://h/a.git"
  - "https://h/new.git"

# Packages this project installs.

packages:
  "@acme/one":
    version: "^1.0.0"
EOF
registries_add "$MR_COMMENT" "https://h/new.git"
chk diff "$OUT/registries-comment.expect" "$MR_COMMENT"

# So does a comment directly under the last entry.
MR_ADJACENT="$OUT/registries-adjacent.yaml"
cat > "$MR_ADJACENT" <<'EOF'
project:
  name: unit

registries:
  - "https://h/a.git"
# Packages this project installs.
packages:
  "@acme/one":
    version: "^1.0.0"
EOF
cat > "$OUT/registries-adjacent.expect" <<'EOF'
project:
  name: unit

registries:
  - "https://h/a.git"
  - "https://h/new.git"
# Packages this project installs.
packages:
  "@acme/one":
    version: "^1.0.0"
EOF
registries_add "$MR_ADJACENT" "https://h/new.git"
chk diff "$OUT/registries-adjacent.expect" "$MR_ADJACENT"

# The list as the last block: the blank lines that end the file survive.
MR_EOF="$OUT/registries-eof.yaml"
cat > "$MR_EOF" <<'EOF'
project:
  name: unit

registries:
  - "https://h/a.git"


EOF
cat > "$OUT/registries-eof.expect" <<'EOF'
project:
  name: unit

registries:
  - "https://h/a.git"
  - "https://h/new.git"


EOF
registries_add "$MR_EOF" "https://h/new.git"
chk diff "$OUT/registries-eof.expect" "$MR_EOF"

# A gap between two entries stays where it is, and an indented comment stays
# attached to the entry above it.
MR_BETWEEN="$OUT/registries-between.yaml"
cat > "$MR_BETWEEN" <<'EOF'
project:
  name: unit

registries:
  - "https://h/a.git"

# Second choice.
  - "https://h/b.git"
  # mirror of a.git

packages:
  "@acme/one":
    version: "^1.0.0"
EOF
cat > "$OUT/registries-between.expect" <<'EOF'
project:
  name: unit

registries:
  - "https://h/a.git"

# Second choice.
  - "https://h/b.git"
  # mirror of a.git
  - "https://h/new.git"

packages:
  "@acme/one":
    version: "^1.0.0"
EOF
registries_add "$MR_BETWEEN" "https://h/new.git"
chk diff "$OUT/registries-between.expect" "$MR_BETWEEN"
chk eq "$(registries_list "$MR_BETWEEN" | tr '\n' ',')" "https://h/a.git,https://h/b.git,https://h/new.git,"
cp "$MR_BETWEEN" "$OUT/registries-between.once"
registries_add "$MR_BETWEEN" "https://h/new.git"
chk diff "$OUT/registries-between.once" "$MR_BETWEEN"

# A declared but empty block takes the entry directly under its header.
MR_EMPTY="$OUT/registries-empty.yaml"
cat > "$MR_EMPTY" <<'EOF'
project:
  name: unit

registries:

packages:
  "@acme/one":
    version: "^1.0.0"
EOF
cat > "$OUT/registries-empty.expect" <<'EOF'
project:
  name: unit

registries:
  - "https://h/new.git"

packages:
  "@acme/one":
    version: "^1.0.0"
EOF
registries_add "$MR_EMPTY" "https://h/new.git"
chk diff "$OUT/registries-empty.expect" "$MR_EMPTY"

# An absent block is created whole.
MR_ABSENT="$OUT/registries-absent.yaml"
printf 'project:\n  name: unit\n' > "$MR_ABSENT"
cat > "$OUT/registries-absent.expect" <<'EOF'
project:
  name: unit

registries:
  - "https://h/new.git"
EOF
registries_add "$MR_ABSENT" "https://h/new.git"
chk diff "$OUT/registries-absent.expect" "$MR_ABSENT"

echo "== sources_remove_entry =="
M5="$OUT/m5.yaml"
cat > "$M5" <<'EOF'
project:
  name: unit

sources:
  rules:
    - "intelligence/rules"
    - ".intelligence/packages/@acme/x/rules"
  skills:
    - ".intelligence/packages/@acme/x/rules"
    - .intelligence/packages/@acme/x/skills

targets:
  agents: { enabled: true }
EOF
chk section_has "$M5" skills ".intelligence/packages/@acme/x/skills"
sources_remove_entry "$M5" rules ".intelligence/packages/@acme/x/rules"
chknot section_has "$M5" rules "@acme/x/rules"
chk section_has "$M5" skills "@acme/x/rules"   # identical entry elsewhere untouched
chk section_has "$M5" rules "intelligence/rules"
chk eq "$(grep -c '@acme/x/rules' "$M5")" "1"
sources_remove_entry "$M5" skills ".intelligence/packages/@acme/x/skills"
chknot section_has "$M5" skills "@acme/x/skills"   # unquoted entry form
chk section_has "$M5" skills "@acme/x/rules"

echo "== assert_valid_pkg_name =="
chk name_ok "@scope/name"
chk name_ok "@a.b/c-d_e"
chknot name_ok "scope/name"
chknot name_ok "@scopeonly"
chknot name_ok "@a/b/c"
chknot name_ok "@a/b c"
chknot name_ok "@a/b:c"

echo "== target manifest editors =="
target_name_ok() { ( assert_valid_target_name "$1" ); }
chk target_name_ok "myide"
chk target_name_ok "tool_2"
chknot target_name_ok "MyIDE"
chknot target_name_ok "my-ide"
chknot target_name_ok "../tool"

MT="$OUT/targets.yaml"
cat > "$MT" <<'EOF'
project:
  name: target-unit

targets:
  agents:
    enabled: true
    output: "AGENTS.md"
    header: |
      # Intelligence

      Keep this header paragraph after its blank line.
  claude:
    enabled: false
    # preserve this field while toggling enabled
    output: ".custom-claude"
  codex: { enabled: true, output: ".codex", warn_project_doc_limit: false }

# Package examples follow the generated target list.
# packages:
#   "@acme/core":
#     version: "^1.0.0"
models:
  claude:
    heavy: opus
EOF
chk target_exists "$MT" agents
chk target_exists "$MT" claude
chknot target_exists "$MT" cursor
target_set_enabled "$MT" agents false "AGENTS.md"
chk eq "$(is_target_enabled "$MT" agents)" "0"
chk eq "$(get_target_output "$MT" agents)" "AGENTS.md"
chk eq "$(agents_output_path "")" ".agents/AGENTS.md"
chk eq "$(agents_output_path "docs/")" "docs/AGENTS.md"
chk eq "$(agents_output_path "CUSTOM.md")" "CUSTOM.md"
target_set_enabled "$MT" claude true ".claude"
chk eq "$(is_target_enabled "$MT" claude)" "1"
chk eq "$(get_target_output "$MT" claude)" ".custom-claude"
chk grep -q 'output: ".custom-claude"' "$MT"
chk eq "$(get_target_field "$MT" codex warn_project_doc_limit)" "false"
chk eq "$(get_target_field "$MT" claude output)" ".custom-claude"
target_set_enabled "$MT" codex false ".codex"
chk grep -q '^  codex: { enabled: false, output: ".codex", warn_project_doc_limit: false }$' "$MT"
target_set_enabled "$MT" cursor true ".cursor"
chk target_exists "$MT" cursor
chk eq "$(is_target_enabled "$MT" cursor)" "1"
chk eq "$(get_target_output "$MT" cursor)" ".cursor"
chk eq "$(grep -c '^targets:' "$MT")" "1"
chk grep -q '^models:' "$MT"
if ! awk '
    /Keep this header paragraph/ { header=NR }
    /^  cursor:/ { target=NR }
    /^# Package examples/ { comment=NR }
    END { exit !(header && target > header && comment > target) }
' "$MT"; then
    echo "FAIL: missing target did not preserve the preceding block scalar"
    fail=1
fi

MT_DEFAULT="$OUT/targets-default.yaml"
cat > "$MT_DEFAULT" <<'EOF'
targets:
  agents: { enabled: true }
  codex: { enabled: true, output: ".codex" }
other:
  nested:
    output: "must-not-leak"
EOF
chk eq "$(get_target_output "$MT_DEFAULT" agents)" ""
load_targets_cache "$MT_DEFAULT"
target_output_var "$MT_DEFAULT" agents
chk eq "$IS_TGT_OUTPUT" ""
chk eq "$(agents_output_path "$IS_TGT_OUTPUT")" ".agents/AGENTS.md"
cp "$MT" "$OUT/targets.once"
target_set_enabled "$MT" cursor true ".cursor"
chk diff "$OUT/targets.once" "$MT"

MT2="$OUT/no-targets.yaml"
printf 'project:\n  name: none\n' > "$MT2"
target_set_enabled "$MT2" agents true "AGENTS.md"
chk target_exists "$MT2" agents
chk eq "$(is_target_enabled "$MT2" agents)" "1"
chk eq "$(get_target_output "$MT2" agents)" "AGENTS.md"

echo "== top_scalar =="
M6="$OUT/m6.yaml"
cat > "$M6" <<'EOF'
lockfile_version: 1
engine_version: "9.9.9"
note: hello world  # trailing
EOF
chk eq "$(top_scalar "$M6" engine_version)" "9.9.9"
chk eq "$(top_scalar "$M6" lockfile_version)" "1"
chk eq "$(top_scalar "$M6" note)" "hello world"
chk eq "$(top_scalar "$M6" absent)" ""

echo "== lockfile round-trip =="
LOCK="$OUT/intelligence.lock"
# @acme/one has an EMPTY path — the middle column must survive round-trips
# without shifting the columns after it.
lock_upsert "$LOCK" "@acme/one" "^1.0.0" "https://h/one.git" "" "v1.2.0" "aaa111"
lock_upsert "$LOCK" "@acme/two" "~2.0.0" "https://h/two.git" "skills" "v2.0.3" "bbb222"
chk test -f "$LOCK"
chk eq "$(top_scalar "$LOCK" lockfile_version)" "1"
chk eq "$(top_scalar "$LOCK" engine_version)" "$(bundled_engine_version)"
chk eq "$(lock_to_tsv "$LOCK" | grep -c .)" "2"
chk tsv_fields_ok "$LOCK"
chk row_is "$LOCK" "@acme/one" 4 ""
chk row_is "$LOCK" "@acme/one" 5 "v1.2.0"
chk row_is "$LOCK" "@acme/one" 6 "aaa111"
chk row_is "$LOCK" "@acme/two" 4 "skills"
chk eq "$(qmap_field "$LOCK" packages "@acme/one" url)" "https://h/one.git"
chk eq "$(qmap_field "$LOCK" packages "@acme/one" resolved)" "v1.2.0"
chk eq "$(qmap_field "$LOCK" packages "@acme/one" sha)" "aaa111"
chk eq "$(qmap_field "$LOCK" packages "@acme/one" path)" ""
chk eq "$(qmap_field "$LOCK" packages "@acme/two" sha)" "bbb222"

# Full write -> read cycle reproduces the row stream exactly.
lock_to_tsv "$LOCK" > "$OUT/rows1.tsv"
lock_write_from_tsv "$OUT/lock2" "$OUT/rows1.tsv"
lock_to_tsv "$OUT/lock2" > "$OUT/rows2.tsv"
chk diff "$OUT/rows1.tsv" "$OUT/rows2.tsv"

lock_upsert "$LOCK" "@acme/one" "^1.0.0" "https://h/one.git" "" "v1.3.0" "ccc333"
chk eq "$(grep -c '"@acme/one"' "$LOCK")" "1"   # replaced, not duplicated
chk eq "$(qmap_keys "$LOCK" packages | tr '\n' ',')" "@acme/one,@acme/two,"   # in place
chk eq "$(qmap_field "$LOCK" packages "@acme/one" sha)" "ccc333"
chk eq "$(lock_to_tsv "$LOCK" | grep -c .)" "2"

lock_remove "$LOCK" "@acme/one"
chk eq "$(qmap_keys "$LOCK" packages | tr '\n' ',')" "@acme/two,"
chk eq "$(qmap_field "$LOCK" packages "@acme/two" sha)" "bbb222"
lock_remove "$LOCK" "@acme/two"
chknot test -f "$LOCK"                          # last removal deletes the file
chk lock_remove "$OUT/absent.lock" "@x/y"       # missing lock: rc 0

echo "== lock validation: generated shape and complete identity =="
VALID_LOCK="$OUT/valid.lock"
SHA40=0123456789012345678901234567890123456789
SHA64="${SHA40}012345678901234567890123"
lock_upsert "$VALID_LOCK" "@acme/one" "^1.0.0" "https://h/one.git" "" "v1.2.0" "$SHA40"
lock_upsert "$VALID_LOCK" "@acme/two" "" "git@host:repo.git" "skills/team" "main" "$SHA64"
chk lock_validate "$VALID_LOCK"
chk lock_validate "$VALID_LOCK" --restore
cp "$VALID_LOCK" "$OUT/valid-before.lock"
chk lock_validate "$VALID_LOCK"
chk cmp -s "$VALID_LOCK" "$OUT/valid-before.lock"

echo "== writer escapes decode once through every reader =="
ESCAPED_LOCK="$OUT/escaped.lock"
escaped_request='a\b "quoted" # literal'
escaped_url='https://h/a\b.git'
escaped_path='sub\dir'
lock_upsert "$ESCAPED_LOCK" "@acme/escaped" "$escaped_request" "$escaped_url" "$escaped_path" "main" "$SHA40"
chk lock_validate "$ESCAPED_LOCK"
chk eq "$(qmap_field "$ESCAPED_LOCK" packages "@acme/escaped" requested)" "$escaped_request"
chk eq "$(qmap_field "$ESCAPED_LOCK" packages "@acme/escaped" url)" "$escaped_url"
chk eq "$(qmap_field "$ESCAPED_LOCK" packages "@acme/escaped" path)" "$escaped_path"
lock_to_tsv "$ESCAPED_LOCK" > "$OUT/escaped.rows"
IFS="$SEP" read -r _ escape_req escape_url escape_path _ _ < "$OUT/escaped.rows"
chk eq "$escape_req" "$escaped_request"
chk eq "$escape_url" "$escaped_url"
chk eq "$escape_path" "$escaped_path"
lock_write_from_tsv "$OUT/escaped-roundtrip.lock" "$OUT/escaped.rows"
chk cmp -s "$ESCAPED_LOCK" "$OUT/escaped-roundtrip.lock"
for iteration in 1 2 3; do
    lock_upsert "$ESCAPED_LOCK" "@acme/other$iteration" "^1.0.0" "https://h/other.git" "" "main" "$SHA40"
    lock_remove "$ESCAPED_LOCK" "@acme/other$iteration"
    chk cmp -s "$ESCAPED_LOCK" "$OUT/escaped-roundtrip.lock"
done
EDITED_MAP="$OUT/escaped-map.yaml"
printf 'packages:\nregistries:\n' > "$EDITED_MAP"
qmap_set "$EDITED_MAP" packages "@acme/escaped" requested "$escaped_request"
qmap_set_value "$EDITED_MAP" registries "@acme" "$escaped_request"
chk eq "$(qmap_field "$EDITED_MAP" packages "@acme/escaped" requested)" "$escaped_request"
chk eq "$(qmap_value "$EDITED_MAP" registries "@acme")" "$escaped_request"
printf 'note: "a\\\\b \\"quoted\\" # literal"\n' > "$OUT/escaped-top.yaml"
chk eq "$(top_scalar "$OUT/escaped-top.yaml" note)" "$escaped_request"

# Accepted scalar metadata is additive; CRLF and comments do not change identity.
awk '{ print } /^    url:/ { print "    note: metadata # comment" } END { print "extension: \"informational\"" }' \
    "$VALID_LOCK" | awk '{ printf "%s\r\n", $0 }' > "$OUT/extended.lock"
chk lock_validate "$OUT/extended.lock"
awk '{ gsub(/"/, ""); if ($0 ~ /^  @/) sub(/^  /, "  \""); if ($0 ~ /^  "@/) sub(/:$/, "\":"); print }' \
    "$VALID_LOCK" > "$OUT/plain.lock"
chk lock_validate "$OUT/plain.lock"
awk '/^packages:/ { print "packages:\t# comment"; next } { print }' "$VALID_LOCK" > "$OUT/tab-header.lock"
chk lock_validate "$OUT/tab-header.lock"
chk eq "$(qmap_keys "$OUT/tab-header.lock" packages)" "$(qmap_keys "$VALID_LOCK" packages)"

for invalid_mode in '' --restroe --restore=1; do
    chknot lock_validate "$VALID_LOCK" "$invalid_mode"
done
cat > "$OUT/future.lock" <<'EOF'
packages:
  - future-container
lockfile_version: 2
EOF
future_output="$(lock_validate "$OUT/future.lock" 2>&1)" && { echo "FAIL: accepted future lock"; fail=1; }
chk grep -qF "unsupported or missing lockfile_version '2'" <<< "$future_output"
chknot grep -qF 'malformed lock structure' <<< "$future_output"

# Token errors still identify the affected scalar and never expose partial rows.
cp "$VALID_LOCK" "$OUT/scalar-context.lock"
printf '    note: "invalid\\qescape"\n' >> "$OUT/scalar-context.lock"
if _qmap_read lock "$OUT/scalar-context.lock" packages '' '' "$LOCKFILE_VERSION" \
    > "$OUT/scalar-context.rows" 2> "$OUT/scalar-context.error"; then
    echo "FAIL: accepted invalid escape"; fail=1
fi
chknot test -s "$OUT/scalar-context.rows"
chk grep -qF "$OUT/scalar-context.lock:" "$OUT/scalar-context.error"
chk grep -qF 'package @acme/two, field note:' "$OUT/scalar-context.error"
cp "$VALID_LOCK" "$OUT/top-context.lock"
printf 'note: "invalid\\qescape"\n' >> "$OUT/top-context.lock"
top_error="$(lock_validate "$OUT/top-context.lock" 2>&1)" && { echo "FAIL: accepted invalid top escape"; fail=1; }
chk grep -qF 'field note:' <<< "$top_error"

# Empty is meaningful for a standalone generated lock, but cannot stand in for
# the identities of packages already requested by a project.
: > "$OUT/empty.rows"
lock_write_from_tsv "$OUT/empty.lock" "$OUT/empty.rows"
chk lock_validate "$OUT/empty.lock"
chknot lock_validate "$OUT/empty.lock" --metadata "$M1"

# Each malformed document must be refused, including entries the forgiving
# field readers would otherwise skip or interpret using only the first value.
for defect in version missing-version engine missing-engine no-packages inline-map \
    unquoted-name empty-name duplicate-name duplicate-field duplicate-top \
    missing-url missing-ref bad-sha missing-sha absolute-path parent-path drive-path \
    backslash-path option-ref option-url missing-quote trailing-scalar list-scalar \
    block-scalar null-scalar orphan-field bad-indent control; do
    awk -v defect="$defect" '
        defect == "version" && /^lockfile_version:/ { print "lockfile_version: 2"; next }
        defect == "missing-version" && /^lockfile_version:/ { next }
        defect == "engine" && /^engine_version:/ { print "engine_version: \"banana\""; next }
        defect == "missing-engine" && /^engine_version:/ { next }
        defect == "no-packages" && /^packages:/ { next }
        defect == "inline-map" && /^packages:/ { print "packages: {}"; next }
        defect == "unquoted-name" && /^  "@acme\/one"/ { print "  @acme/one:"; next }
        defect == "empty-name" && /^  "@acme\/one"/ { print "  \"\":"; next }
        defect == "duplicate-name" && /^  "@acme\/two"/ { print "  \"@acme/one\":"; next }
        defect == "duplicate-field" && /^    url:/ { print }
        defect == "duplicate-top" && /^lockfile_version:/ { print }
        defect == "missing-url" && /^    url:/ { next }
        defect == "missing-ref" && /^    resolved:/ { next }
        defect == "bad-sha" && /^    sha:/ { print "    sha: \"not-a-commit\""; next }
        defect == "missing-sha" && /^    sha:/ { next }
        defect == "absolute-path" && /^    path:/ { print "    path: \"/tmp/outside\""; next }
        defect == "parent-path" && /^    path:/ { print "    path: \"../outside\""; next }
        defect == "drive-path" && /^    path:/ { print "    path: \"C:/outside\""; next }
        defect == "backslash-path" && /^    path:/ { print "    path: \"..\\outside\""; next }
        defect == "option-ref" && /^    resolved:/ { print "    resolved: \"--help\""; next }
        defect == "option-url" && /^    url:/ { print "    url: \"--help\""; next }
        defect == "missing-quote" && /^    resolved:/ { print "    resolved: \"main"; next }
        defect == "trailing-scalar" && /^    resolved:/ { print "    resolved: \"main\" other"; next }
        defect == "list-scalar" && /^    resolved:/ { print "    resolved: [main]"; next }
        defect == "block-scalar" && /^    resolved:/ { print "    resolved: |"; next }
        defect == "null-scalar" && /^    resolved:/ { print "    resolved: null"; next }
        defect == "orphan-field" && /^packages:/ { print; print "    url: \"https://host/repo\""; next }
        defect == "bad-indent" && /^    url:/ { sub(/^    /, "   ") }
        defect == "control" && /^    resolved:/ { printf "    resolved: \"main%cother\"\n", 31; next }
        { print }
    ' "$VALID_LOCK" > "$OUT/$defect.lock"
    chknot lock_validate "$OUT/$defect.lock"
done
for defect in version engine; do
    if validation_error="$(lock_validate "$OUT/$defect.lock" 2>&1)"; then
        echo "FAIL: accepted invalid $defect metadata"; fail=1
    fi
    chk grep -qF "$OUT/$defect.lock has" <<< "$validation_error"
done
context_error="$(lock_validate "$OUT/parent-path.lock" 2>&1)" && { echo "FAIL: accepted unsafe path"; fail=1; }
chk grep -qF "$OUT/parent-path.lock:" <<< "$context_error"
chk grep -qF 'package @acme/two, field path:' <<< "$context_error"
chknot lock_validate "$OUT/no-such.lock"
mkdir "$OUT/directory.lock"
chknot lock_validate "$OUT/directory.lock"

echo "== bundle metadata exception does not authorize a cross-version restore =="
BUNDLE_LOCK="$OUT/bundle.lock"
lock_upsert "$BUNDLE_LOCK" "$SYNC_PKG_NAME" "$(bundled_engine_version)" \
    "$SYNC_PKG_URL" "$SYNC_PKG_PATH" "v$(bundled_engine_version)" ""
chk lock_validate "$BUNDLE_LOCK" --restore
awk '/^engine_version:/ { print "engine_version: \"0.0.1\""; next }
    /^    resolved:/ { print "    resolved: \"v0.0.1\""; next } { print }' \
    "$BUNDLE_LOCK" > "$OUT/older-bundle.lock"
chk lock_validate "$OUT/older-bundle.lock"
chknot lock_validate "$OUT/older-bundle.lock" --restore
awk '/^engine_version:/ { print "engine_version: \"0.0.2\""; next } { print }' \
    "$OUT/older-bundle.lock" > "$OUT/rewritten-bundle.lock"
chk lock_validate "$OUT/rewritten-bundle.lock"
chknot lock_validate "$OUT/rewritten-bundle.lock" --restore
major_version="$(bundled_engine_version)"
different_major="$(( ${major_version%%.*} + 1 )).0.0"
awk -v version="$different_major" '/^    resolved:/ { print "    resolved: \"v" version "\""; next } { print }' \
    "$BUNDLE_LOCK" > "$OUT/other-major-bundle.lock"
chknot lock_validate "$OUT/other-major-bundle.lock"
for field in url path resolved; do
    awk -v field="$field" '$0 ~ "^    " field ":" { print "    " field ": \"wrong\""; next } { print }' \
        "$BUNDLE_LOCK" > "$OUT/mismatched-bundle.lock"
    chknot lock_validate "$OUT/mismatched-bundle.lock"
done

echo "== pkg-name segment guards (names become rm -rf paths) =="
for bad in "@scope/" "@/x" "@a/.." "@../x" "@a/." "@./x"; do
    if ( assert_valid_pkg_name "$bad" ) >/dev/null 2>&1; then
        echo "FAIL: accepted dangerous name '$bad'"; fail=1
    fi
done

echo "== sources_add_entry_first: package entries precede project entries =="
SRC="$OUT/src-order.yaml"
printf 'sources:\n  rules:\n    - "intelligence/rules"\n' > "$SRC"
sources_add_entry_first "$SRC" "rules" ".intelligence/packages/@a/p/rules"
chk grep -q '.intelligence/packages/@a/p/rules' "$SRC"
first_entry="$(grep -m1 '^    - ' "$SRC")"
[ "$first_entry" = '    - ".intelligence/packages/@a/p/rules"' ] || { echo "FAIL: package entry is not first: $first_entry"; fail=1; }
sources_add_entry_first "$SRC" "rules" ".intelligence/packages/@a/p/rules"
n="$(grep -c '@a/p/rules' "$SRC")"
[ "$n" = "1" ] || { echo "FAIL: sources_add_entry_first not idempotent ($n entries)"; fail=1; }
sources_add_entry_first "$SRC" "skills" ".intelligence/packages/@a/p/skills"
chk grep -q '  skills:' "$SRC"


echo "== sources_add_entry: placement, exactness, refusal =="
POS="$OUT/src-pos.yaml"
# entries_of <file> <section> — the section's entries as the engine reads them.
entries_of() {
    awk -v sec="$2" '
        { sub(/\r$/, "") }
        /^sources:[ \t]*$/ { ins = 1; next }
        ins && /^[^ #]/ { ins = 0; f = 0 }
        ins && $0 ~ "^  " sec ":[ \t]*$" { f = 1; next }
        ins && /^  [A-Za-z_]/ { f = 0 }
        f && /^[ \t]*-/ { v = $0; sub(/^[ \t]*-[ \t]*/, "", v); gsub(/["\047]/, "", v); print v }
    ' "$1" | paste -sd, -
}
seed_pos() {
    cat > "$POS" <<'YAML'
project:
  name: unit

sources:
  rules:
    - ".intelligence/packages/@a/p/rules"
    - "intelligence/rules"

  agents:

targets:
  agents: { enabled: true }
YAML
}

seed_pos
sources_add_entry "$POS" rules "backend/intelligence/rules"
chk eq "$(entries_of "$POS" rules)" ".intelligence/packages/@a/p/rules,intelligence/rules,backend/intelligence/rules"
# The blank line separating the sections stays a separator: `last` lands after
# the final entry, not after the blank line.
chk grep -qx '    - "backend/intelligence/rules"' "$POS"
chk awk '/backend\/intelligence\/rules/ { getline; exit ($0 == "" ? 0 : 1) }' "$POS"

sources_add_entry "$POS" rules "packs/local/rules" before "intelligence/rules"
chk eq "$(entries_of "$POS" rules)" ".intelligence/packages/@a/p/rules,packs/local/rules,intelligence/rules,backend/intelligence/rules"
sources_add_entry "$POS" rules "after/rules" after "intelligence/rules"
chk eq "$(entries_of "$POS" rules)" ".intelligence/packages/@a/p/rules,packs/local/rules,intelligence/rules,after/rules,backend/intelligence/rules"
sources_add_entry "$POS" rules "top/rules" first
chk eq "$(entries_of "$POS" rules)" "top/rules,.intelligence/packages/@a/p/rules,packs/local/rules,intelligence/rules,after/rules,backend/intelligence/rules"

# A declared but empty section takes an entry without growing a second header.
sources_add_entry "$POS" agents "intelligence/agents"
chk eq "$(entries_of "$POS" agents)" "intelligence/agents"
chk eq "$(grep -c '^  agents:$' "$POS")" "1"

# An absent section is created; an absent sources: block is created whole.
sources_add_entry "$POS" skills "intelligence/skills"
chk eq "$(entries_of "$POS" skills)" "intelligence/skills"
BARE="$OUT/src-bare.yaml"
printf 'project:\n  name: bare\n' > "$BARE"
sources_add_entry "$BARE" rules "intelligence/rules"
chk eq "$(entries_of "$BARE" rules)" "intelligence/rules"

echo "== sources_add_entry: exact, section-scoped idempotence =="
seed_pos
cp "$POS" "$OUT/src-pos.once"
sources_add_entry "$POS" rules "intelligence/rules"
chk diff "$OUT/src-pos.once" "$POS"
# The same directory may legitimately feed two sections — a whole-file check
# would silently drop the second one.
sources_add_entry "$POS" agents "intelligence/rules"
chk eq "$(entries_of "$POS" agents)" "intelligence/rules"
# A bare entry must not match by substring: `docs` is not `docs/api`.
SUB="$OUT/src-substring.yaml"
printf 'sources:\n  rules:\n    - docs/api\n' > "$SUB"
sources_add_entry "$SUB" rules "docs"
chk eq "$(entries_of "$SUB" rules)" "docs/api,docs"

echo "== normalize_source_dir: one spelling per directory =="
norm_is() { [ "$(normalize_source_dir "$1")" = "$2" ] || { echo "FAIL: normalize '$1' — want '$2', got '$(normalize_source_dir "$1")'"; fail=1; }; }
norm_is "intelligence/rules" "intelligence/rules"
norm_is "./intelligence/rules/" "intelligence/rules"
norm_is "intelligence/./rules" "intelligence/rules"
norm_is "intelligence/rules/." "intelligence/rules"
norm_is "a/././b" "a/b"
# Everything that names the repository root reduces to one shape, so the
# classifier judges it once instead of guessing at five spellings.
norm_is "." "."
norm_is "./" "."
norm_is "" "."
# A leading slash survives: normalizing it away would turn an absolute path
# into a relative one and hide it from the classifier.
norm_is "/abs/rules" "/abs/rules"
norm_is "//abs//rules/" "/abs/rules"
chk grep -q "absolute path" <<< "$(source_entry_problem "$OUT" "/abs/rules")"
chk grep -q "absolute path" <<< "$(source_entry_problem "$OUT" "//abs/rules")"
chk grep -q . <<< "$(source_entry_problem "$OUT" ".")"
chk grep -q "repository root" <<< "$(source_entry_problem "$OUT" "./")"
chknot grep -q . <<< "$(source_entry_problem "$OUT" "intelligence/rules")"

echo "== sources_has_entry =="
chk sources_has_entry "$SUB" rules "docs/api"
chknot sources_has_entry "$SUB" rules "docs/ap"
chknot sources_has_entry "$SUB" agents "docs/api"
chknot sources_has_entry "$OUT/does-not-exist.yaml" rules "docs"

echo "== sources_add_entry: an unplaceable anchor refuses without writing =="
seed_pos
cp "$POS" "$OUT/src-anchor.before"
( sources_add_entry "$POS" rules "x/rules" before "not/listed" ) >/dev/null 2>&1 \
    && { echo "FAIL: a missing anchor was accepted"; fail=1; }
chk diff "$OUT/src-anchor.before" "$POS"
chknot ls "$POS.cli.tmp"

echo "== qmap_preload: one pass answers every read as the reader alone does =="
# Outputs, statuses and strict errors, remembered for documents read together;
# a document the pass cannot hold (empty, absent) keeps the ordinary path.
PRE_BAD="$OUT/preload-bad.lock"
printf 'lockfile_version: 1\nengine_version: "1.0.0"\npackages:\n  "@a/x":\n    url: "https://h/x.git"\n    url: "dup"\n' > "$PRE_BAD"
PRE_EMPTY="$OUT/preload-empty.lock"
: > "$PRE_EMPTY"
PRE_KEYS="$OUT/preload-keys.yaml"
printf 'packages:\n  "@a/one":\n    version: "1"\n  "":\n    version: "2"\n' > "$PRE_KEYS"
pre_requests=(
    "tops${SEP}$CLI_DIR/engine-package.yaml${SEP}${SEP}name url path default_registry${SEP}${SEP}"
    "keys${SEP}$M1${SEP}packages${SEP}${SEP}${SEP}"
    "fieldrows${SEP}$M1${SEP}packages${SEP}${SEP}url path version${SEP}"
    "value${SEP}$M1${SEP}registries${SEP}@acme${SEP}${SEP}"
    "field${SEP}$M1${SEP}packages${SEP}@acme/two${SEP}version${SEP}"
    "lock${SEP}$VALID_LOCK${SEP}packages${SEP}${SEP}${SEP}$LOCKFILE_VERSION"
    "rows${SEP}$VALID_LOCK${SEP}packages${SEP}${SEP}${SEP}"
    "lock${SEP}$PRE_BAD${SEP}packages${SEP}${SEP}${SEP}$LOCKFILE_VERSION"
    "rows${SEP}$PRE_BAD${SEP}packages${SEP}${SEP}${SEP}"
    "keys${SEP}$PRE_KEYS${SEP}packages${SEP}${SEP}${SEP}"
    "lock${SEP}$PRE_EMPTY${SEP}packages${SEP}${SEP}${SEP}$LOCKFILE_VERSION"
    "keys${SEP}$OUT/preload-absent.yaml${SEP}packages${SEP}${SEP}${SEP}"
)
# answer <request> — stdout, then status, then stderr, as one comparable text.
answer() {
    local out rc=0 saved_ifs="$IFS"
    local -a a=()
    IFS="$SEP"
    # shellcheck disable=SC2206
    a=($1)
    IFS="$saved_ifs"
    # The trailing x keeps trailing newlines; the status is the reader's.
    out="$(rc=0; _qmap_read "${a[@]}" 2> "$OUT/answer.err" || rc=$?; printf x; exit "$rc")" || rc=$?
    printf '%s|%s|%s' "${out%x}" "$rc" "$(cat "$OUT/answer.err")"
}
answer_var() {
    local rc=0 saved_ifs="$IFS"
    local -a a=()
    IFS="$SEP"
    # shellcheck disable=SC2206
    a=($1)
    IFS="$saved_ifs"
    _qmap_read_var "${a[@]}" 2> "$OUT/answer.err" || rc=$?
    printf '%s|%s|%s' "$IS_QMAP_OUT" "$rc" "$(cat "$OUT/answer.err")"
}
qmap_memo_reset
want=()
want_var=()
for request in "${pre_requests[@]}"; do
    want+=("$(answer "$request")")
    want_var+=("$(answer_var "$request")")
done
qmap_preload "${pre_requests[@]}"
# Every request except the empty and the absent document is remembered.
chk eq "${#QMAP_MEMO_KEYS[@]}" "$(( ${#pre_requests[@]} - 2 ))"
i=0
for request in "${pre_requests[@]}"; do
    eq "$(answer "$request")" "${want[i]}" || { echo "FAIL: preloaded answer differs for request $i"; fail=1; }
    eq "$(answer_var "$request")" "${want_var[i]}" || { echo "FAIL: preloaded variable answer differs for request $i"; fail=1; }
    i=$((i + 1))
done
# A write forgets every remembered answer: none may outlive its bytes.
cp "$M1" "$OUT/preload-edit.yaml"
qmap_preload "keys${SEP}$OUT/preload-edit.yaml${SEP}packages${SEP}${SEP}${SEP}"
chk test "${#QMAP_MEMO_KEYS[@]}" -gt 0
qmap_set "$OUT/preload-edit.yaml" packages "@acme/new" version "1.0.0"
chk eq "${#QMAP_MEMO_KEYS[@]}" "0"
chk has_key "$OUT/preload-edit.yaml" packages "@acme/new"
# Output that is not one complete answer per request remembers nothing.
qmap_preload_plan "keys${SEP}$M1${SEP}packages${SEP}${SEP}${SEP}"
qmap_preload_store $'\0360 1\n>@acme/one'
chk eq "${#QMAP_MEMO_KEYS[@]}" "0"
qmap_memo_reset

# --- package references and aliases (decision 0019) -------------------------
REFS="$OUT/refs"
mkdir -p "$REFS/.intelligence/packages/@ainova-systems/sync/rules" \
    "$REFS/.intelligence/packages/@ainova-systems/sync/skills" \
    "$REFS/.intelligence/packages/@acme/tools/rules"
seed_refs() {
    cat > "$REFS/intelligence.yaml" <<'YAML'
project:
  name: unit

sources:
  rules:
    # by alias, then by full name
    - "sync:rules"
    - '@acme/tools/rules'
    - ".intelligence/packages/@acme/tools/extra"
    - "acme:deep/rules"
    - "nope:rules"
    - "intelligence/rules"
  agents:
    - "@ainova-systems/sync/agents"
    - "intelligence/agents"
  skills:
    - ".intelligence/packages/@ainova-systems/sync/skills"
    - "acme:skills"

# outside sources: "sync:rules" and "@acme/tools/rules" stay as written
registries:
  - "https://example.invalid/registry.git"

packages:
  "@ainova-systems/sync":
    version: "0.19.0"
    alias: "sync"
  "@acme/tools":
    ref: "HEAD"
    alias: "acme"
YAML
}

echo "== sources_classify_entry: an entry judged against the declared packages =="
seed_refs
chk eq "$(sources_classify_entry "$REFS/intelligence.yaml" "sync:rules")" "ok${SEP}.intelligence/packages/@ainova-systems/sync/rules"
chk eq "$(sources_classify_entry "$REFS/intelligence.yaml" "@acme/tools/a/b")" "ok${SEP}.intelligence/packages/@acme/tools/a/b"
chk eq "$(sources_classify_entry "$REFS/intelligence.yaml" "@acme/other/rules")" "path${SEP}@acme/other/rules"
chk eq "$(sources_classify_entry "$REFS/intelligence.yaml" "nope:rules")" "unknown${SEP}"
chk eq "$(sources_classify_entry "$REFS/intelligence.yaml" "sync:../escape")" "invalid${SEP}"
chk eq "$(sources_classify_entry "$OUT/does-not-exist.yaml" "sync:rules")" "unknown${SEP}"

echo "== sources_find_entry: any spelling finds the entry as written =="
chk eq "$(sources_find_entry "$REFS/intelligence.yaml" rules ".intelligence/packages/@ainova-systems/sync/rules")" "sync:rules"
chk eq "$(sources_find_entry "$REFS/intelligence.yaml" rules "@ainova-systems/sync/rules")" "sync:rules"
chk eq "$(sources_find_entry "$REFS/intelligence.yaml" rules "acme:rules")" "@acme/tools/rules"
chk eq "$(sources_find_entry "$REFS/intelligence.yaml" skills "sync:skills")" ".intelligence/packages/@ainova-systems/sync/skills"
chk eq "$(sources_find_entry "$REFS/intelligence.yaml" rules "intelligence/rules")" "intelligence/rules"
# An entry that renders nothing matches only itself.
chk eq "$(sources_find_entry "$REFS/intelligence.yaml" rules "nope:rules")" "nope:rules"
chknot sources_find_entry "$REFS/intelligence.yaml" rules "other:rules"
chknot sources_find_entry "$REFS/intelligence.yaml" agents "sync:rules"

echo "== package_source_listed: every spelling counts as listed =="
chk package_source_listed "$REFS/intelligence.yaml" rules ".intelligence/packages/@ainova-systems/sync/rules"
chk package_source_listed "$REFS/intelligence.yaml" agents ".intelligence/packages/@ainova-systems/sync/agents"
chk package_source_listed "$REFS/intelligence.yaml" skills ".intelligence/packages/@acme/tools/skills"
chknot package_source_listed "$REFS/intelligence.yaml" agents ".intelligence/packages/@acme/tools/agents"
chknot package_source_listed "$OUT/does-not-exist.yaml" rules ".intelligence/packages/@ainova-systems/sync/rules"

echo "== wire_package_sources: a package named by full name or alias is not wired again =="
cp "$REFS/intelligence.yaml" "$OUT/refs.before"
wire_package_sources "$REFS/intelligence.yaml" "@ainova-systems/sync" ".intelligence/packages/@ainova-systems/sync" "$REFS"
wire_package_sources "$REFS/intelligence.yaml" "@acme/tools" ".intelligence/packages/@acme/tools" "$REFS"
chk diff "$OUT/refs.before" "$REFS/intelligence.yaml"
# Without its alias declared, sync:rules names nothing, and the store path is
# wired first as it always was.
awk '!/^    alias: "sync"$/' "$OUT/refs.before" > "$REFS/intelligence.yaml"
wire_package_sources "$REFS/intelligence.yaml" "@ainova-systems/sync" ".intelligence/packages/@ainova-systems/sync" "$REFS"
chk eq "$(entries_of "$REFS/intelligence.yaml" rules)" ".intelligence/packages/@ainova-systems/sync/rules,sync:rules,@acme/tools/rules,.intelligence/packages/@acme/tools/extra,acme:deep/rules,nope:rules,intelligence/rules"

echo "== sources_remove_package: one package's entries go, in every spelling =="
seed_refs
unwire_package_sources "$REFS/intelligence.yaml" "@acme/tools"
chk eq "$(entries_of "$REFS/intelligence.yaml" rules)" "sync:rules,nope:rules,intelligence/rules"
chk eq "$(entries_of "$REFS/intelligence.yaml" agents)" "@ainova-systems/sync/agents,intelligence/agents"
chk eq "$(entries_of "$REFS/intelligence.yaml" skills)" ".intelligence/packages/@ainova-systems/sync/skills"
# Comments, quoting and every line outside sources: survive byte for byte.
chk grep -qx '    # by alias, then by full name' "$REFS/intelligence.yaml"
chk grep -qx '    - "sync:rules"' "$REFS/intelligence.yaml"
chk grep -qx '# outside sources: "sync:rules" and "@acme/tools/rules" stay as written' "$REFS/intelligence.yaml"
chk grep -qx '    alias: "acme"' "$REFS/intelligence.yaml"
chknot ls "$REFS/intelligence.yaml.cli.tmp"
# Nothing of the package is left: a second pass changes nothing and does not
# rewrite the file.
cp "$REFS/intelligence.yaml" "$OUT/refs.once"
unwire_package_sources "$REFS/intelligence.yaml" "@acme/tools"
chk diff "$OUT/refs.once" "$REFS/intelligence.yaml"
# With sections, only each section's own directory goes (an update that lost it).
seed_refs
unwire_package_sources "$REFS/intelligence.yaml" "@acme/tools" skills
chk eq "$(entries_of "$REFS/intelligence.yaml" skills)" ".intelligence/packages/@ainova-systems/sync/skills"
chk eq "$(entries_of "$REFS/intelligence.yaml" rules)" "sync:rules,@acme/tools/rules,.intelligence/packages/@acme/tools/extra,acme:deep/rules,nope:rules,intelligence/rules"
unwire_package_sources "$REFS/intelligence.yaml" "@ainova-systems/sync" rules agents
chk eq "$(entries_of "$REFS/intelligence.yaml" rules)" "@acme/tools/rules,.intelligence/packages/@acme/tools/extra,acme:deep/rules,nope:rules,intelligence/rules"
chk eq "$(entries_of "$REFS/intelligence.yaml" agents)" "intelligence/agents"
unwire_package_sources "$OUT/does-not-exist.yaml" "@acme/tools"
chknot ls "$OUT/does-not-exist.yaml"

echo "== aliases: read through the engine's parser, validated, unique =="
seed_refs
chk eq "$(package_alias_of "$REFS/intelligence.yaml" "@acme/tools")" "acme"
chk eq "$(package_alias_of "$REFS/intelligence.yaml" "@not/declared")" ""
for a in sync ab A1 a.b a_b a-b 0day; do
    chk pkg_alias_valid "$a"
done
for a in "" s 1 a/b a:b @a "a b" "a\"b" "a'b" -ab .ab _ab "a\\b" 'a$b' sÿnc; do
    chknot pkg_alias_valid "$a"
done
chk eq "$( ( assert_valid_alias "a/b" ) 2>&1 >/dev/null | head -1)" "ERROR: invalid alias 'a/b' — expected two or more of A-Z a-z 0-9 . _ -, starting with a letter or digit"
( assert_alias_free "$REFS/intelligence.yaml" "@acme/new" "sync" ) >/dev/null 2>&1 \
    && { echo "FAIL: an alias another package holds was accepted"; fail=1; }
chk eq "$( ( assert_alias_free "$REFS/intelligence.yaml" "@acme/new" "sync" ) 2>&1 | head -1)" \
    "ERROR: alias 'sync' already names @ainova-systems/sync — one alias names one package; choose another"
chk assert_alias_free "$REFS/intelligence.yaml" "@ainova-systems/sync" "sync"
chk assert_alias_free "$REFS/intelligence.yaml" "@acme/new" "free"
chk eq "$(sources_alias_users "$REFS/intelligence.yaml" acme | paste -sd'|' -)" "sources.rules 'acme:deep/rules'|sources.skills 'acme:skills'"
chk eq "$(sources_alias_users "$REFS/intelligence.yaml" ac)" ""
( assert_alias_unused "$REFS/intelligence.yaml" "@acme/tools" acme remove ) >/dev/null 2>&1 \
    && { echo "FAIL: removing an alias sources: uses was accepted"; fail=1; }
chk grep -q "sources.skills 'acme:skills'" <( ( assert_alias_unused "$REFS/intelligence.yaml" "@acme/tools" acme remove ) 2>&1 )
chk assert_alias_unused "$REFS/intelligence.yaml" "@acme/tools" unused replace

echo "== sources editors read an entry exactly as the engine does =="
# One reading (decision 0009, point 7): the editors match an item through the
# engine's yaml_item. They used to cut ` #...` after removing quotes, so a `#`
# inside quotes ended the value for them but not for the engine.
CM="$OUT/comments.yaml"
seed_comments() {
    cat > "$CM" <<'YAML'
sources:
  rules:
    - ".intelligence/packages/@acme/tools/rules"  # the package
    - "a #b"
    - "intelligence/rules"  # project rules
  agents:
    - "acme:agents" # by alias
packages:
  "@acme/tools":
    alias: "acme"
YAML
}
seed_comments
chk eq "$(sources_list_entries "$CM" rules | paste -sd'|' -)" ".intelligence/packages/@acme/tools/rules|a #b|intelligence/rules"
chk sources_has_entry "$CM" rules "intelligence/rules"
chk sources_has_entry "$CM" rules "a #b"
chknot sources_has_entry "$CM" rules "a"
# An anchor behind a comment is found, and the comment stays on its line.
sources_add_entry "$CM" rules "docs/rules" after "intelligence/rules"
chk eq "$(sources_list_entries "$CM" rules | paste -sd'|' -)" ".intelligence/packages/@acme/tools/rules|a #b|intelligence/rules|docs/rules"
chk grep -qx '    - "intelligence/rules"  # project rules' "$CM"
sources_add_entry "$CM" rules "first/rules" before "a #b"
chk eq "$(sources_list_entries "$CM" rules | paste -sd'|' -)" ".intelligence/packages/@acme/tools/rules|first/rules|a #b|intelligence/rules|docs/rules"
# Removal matches the value, never the comment; "a" is not "a #b".
sources_remove_entry "$CM" rules "a"
chk sources_has_entry "$CM" rules "a #b"
sources_remove_entry "$CM" rules "a #b"
sources_remove_entry "$CM" rules "intelligence/rules"
chk eq "$(sources_list_entries "$CM" rules | paste -sd'|' -)" ".intelligence/packages/@acme/tools/rules|first/rules|docs/rules"
# The package's entries go in every spelling, comments and all.
chk package_source_listed "$CM" agents ".intelligence/packages/@acme/tools/agents"
unwire_package_sources "$CM" "@acme/tools"
chk eq "$(sources_list_entries "$CM" rules | paste -sd'|' -)" "first/rules|docs/rules"
chk eq "$(sources_list_entries "$CM" agents)" ""
chknot grep -q 'the package\|by alias' "$CM"

# An in-process writer invalidates the engine view as well as qmap answers.
VIEW="$OUT/view.yaml"
printf 'sources:\n  rules:\n    - before/rules\n' > "$VIEW"
load_yaml_lists "$VIEW" rules
sources_add_entry "$VIEW" rules after/rules
load_yaml_list "$VIEW" rules
chk eq "$IS_YAML_LIST" $'before/rules\nafter/rules'

[ "$fail" -eq 0 ] && echo "CLI-UNIT-MANIFEST: ALL OK"
exit "$fail"
