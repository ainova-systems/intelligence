#!/bin/bash
# intelligence-sync: Core library functions
# Source this file — never execute directly.
#
# Usage: source "$(dirname "$0")/lib/common.sh"

# --- File Utilities ---

# Convert CRLF to LF in a file (safe for Windows/Git Bash)
normalize_file_to_lf() {
    local target="$1"
    local tmp_file="$target.tmp"
    awk '{ sub(/\r$/, ""); print }' "$target" > "$tmp_file"
    mv "$tmp_file" "$target"
}

# --- Layout tokens -----------------------------------------------------------
#
# The content directory is named by the project (`intelligence/`,
# `Intelligence/`, a codename), so package-shipped artifacts cannot hardcode
# it. Layout-sensitive paths and commands use tokens expanded at output time,
# in EVERY generated file, frontmatter and body alike, so a scoped rule reaches
# Claude's `paths:`, Cursor's `globs:` and Copilot's `applyTo:` already
# carrying the project's real folder name.
#
# IS_LAYOUT_TOKENS is the one declaration of them, a `<name> <variable>
# <default>` row per token: `<name>` renders as the value of <variable>, which
# the CLI derives from the detected layout (never hardcoded) and exports
# before any adapter runs, or as <default>, the rest of the row, while that
# variable is unset or empty. Expansion (fin_line), the backslash that keeps a
# token as written (fin_keep, token_keep_var) and the source lint that warns
# about a token reading as ordinary text (_IS_AWK_LINT) all derive from these
# rows, so a new token is one row here plus its entry in the reference tables
# (packages/sync/references/conventions.md and adapters.md). A name is
# lowercase letters, digits and `-`: it is spliced into awk text and a Bash
# pattern.
#
# A row whose variable is written `@<variable>` belongs to the artifact the
# text came from (decision 0030): in a package artifact it renders as the
# repository-relative root of that package in the store
# (.intelligence/packages/@scope/name), and in a project artifact, or in text
# no artifact wrote, as the variable's value. IS_AWK_LIB follows the artifact
# by fin_at. The row is last, so it expands first: text another token renders
# is never read for it.
IS_LAYOUT_TOKENS=(
    'content-dir IS_CONTENT_REL intelligence'
    'module IS_MODULE_REL .intelligence/packages/@ainova-systems/sync'
    'manifest IS_MANIFEST_NAME intelligence.yaml'
    'sync-cmd IS_SYNC_CMD intelligence sync'
    'package-dir @IS_CONTENT_REL intelligence'
)
IS_LAYOUT_NAMES=()
_is_names=""
_is_art=""
_is_k=0
for _is_row in "${IS_LAYOUT_TOKENS[@]}"; do
    _is_k=$((_is_k + 1))
    IS_LAYOUT_NAMES+=("${_is_row%% *}")
    _is_names="$_is_names${_is_names:+ }${_is_row%% *}"
    case "${_is_row#* }" in @*) _is_art="$_is_art${_is_art:+ }$_is_k" ;; esac
done

# Process spawns dominate sync time on Git Bash for Windows: one fork costs
# tens of milliseconds against ~1ms on Linux, so a helper that runs awk per
# file turns a large project into minutes of pure process creation. Every hot
# helper therefore has a batched form that handles N files in ONE awk process,
# and adapters MUST use the batched forms inside per-file loops. The shared
# function library below keeps token expansion and frontmatter semantics in
# exactly one place across those batch programs.
#
# fin_line() uses literal (index-based) substitution, not gsub: a regex
# replacement would give `&` in a path its special meaning, and POSIX awk has
# no way to pass a replacement string verbatim. The token names are part of
# the program text, so fin_keep works in every program that includes this
# library; the values are read in BEGIN from the environment variables that
# is_fin_awk_vars fills and names in IS_FIN_V.
IS_AWK_LIB='
    function is_repl(s, from, to,   out, i) {
        out = ""
        while ((i = index(s, from)) > 0) {
            out = out substr(s, 1, i - 1) to
            s = substr(s, i + length(from))
        }
        return out s
    }
    # FIN_TOK[k] is the k-th token of IS_LAYOUT_TOKENS, FIN_VAL[k] its value,
    # FIN_ESC[k] the token escaped and FIN_HOLD[k] what fin_keep turns that into.
    BEGIN {
        FIN_N = split("'"$_is_names"'", is_tn, " ")
        for (is_tk = 1; is_tk <= FIN_N; is_tk++) {
            FIN_TOK[is_tk] = "<" is_tn[is_tk] ">"
            FIN_ESC[is_tk] = "\\" FIN_TOK[is_tk]
            FIN_HOLD[is_tk] = "\034" is_tn[is_tk] ">"
            if (FIN_ENV != "") FIN_VAL[is_tk] = ENVIRON[FIN_ENV is_tk]
        }
        # FIN_ARTK lists the rows that follow the artifact, FIN_BASE their
        # value outside a package. FIN_SRC_OF maps an output file, or the
        # directory holding it, to the source it was copied from: the
        # `<output> US <source>` lines of ENVIRON["IS_FIN_SRC_MAP"].
        FIN_ARTN = split("'"$_is_art"'", FIN_ARTK, " ")
        for (is_tk = 1; is_tk <= FIN_ARTN; is_tk++) FIN_BASE[FIN_ARTK[is_tk]] = FIN_VAL[FIN_ARTK[is_tk]]
        FIN_STORE = "/.intelligence/packages/"
        is_fs_n = split(ENVIRON["IS_FIN_SRC_MAP"], is_fs_rows, "\n")
        for (is_tk = 1; is_tk <= is_fs_n; is_tk++) {
            is_fs_p = index(is_fs_rows[is_tk], sprintf("%c", 31))
            if (is_fs_p > 0) {
                FIN_SRC_OF[substr(is_fs_rows[is_tk], 1, is_fs_p - 1)] = substr(is_fs_rows[is_tk], is_fs_p + 1)
                FIN_SRC_N++
            }
        }
    }
    # fin_pkg_root(path) - the repository-relative root of the package the
    # file at <path> came from, "" outside the package store. The store holds
    # each package at .intelligence/packages/@scope/name, the path a package
    # reference in sources: expands to (decision 0019), so an alias or a full
    # name reaches the same root. An output file is first traced to its
    # source through FIN_SRC_OF, nearest directory first.
    function fin_pkg_root(p,   q, i, j, s) {
        if (FIN_SRC_N) {
            q = p
            while (q != "" && !(q in FIN_SRC_OF)) {
                j = 0
                while ((i = index(substr(q, j + 1), "/")) > 0) j += i
                q = (j > 1) ? substr(q, 1, j - 1) : ""
            }
            if (q != "") p = FIN_SRC_OF[q]
        }
        p = "/" p
        i = index(p, FIN_STORE "@")
        if (!i) return ""
        p = substr(p, i + length(FIN_STORE))
        s = index(p, "/")
        if (s < 3) return ""
        q = substr(p, s + 1)
        j = index(q, "/")
        if (j) q = substr(q, 1, j - 1)
        if (q == "") return ""
        return substr(FIN_STORE, 2) substr(p, 1, s) q
    }
    # fin_at() - point the rows that follow the artifact at the one the text
    # comes from: FIN_CUR when a program names it, FILENAME otherwise. A
    # program that writes one file only after reading the next sets FIN_CUR.
    function fin_at(   p, j) {
        p = (FIN_CUR != "") ? FIN_CUR : FILENAME
        if (p == FIN_AT) return
        FIN_AT = p
        FIN_PKG = fin_pkg_root(p)
        for (j = 1; j <= FIN_ARTN; j++)
            FIN_VAL[FIN_ARTK[j]] = (FIN_PKG != "") ? FIN_PKG : FIN_BASE[FIN_ARTK[j]]
    }
    # fin_own(line) - for a reader whose text lands in a file several
    # artifacts share (AGENTS.md, an override, an index row): expand the rows
    # that follow the artifact now, while the artifact is known, and only in
    # a package artifact. An escaped token, every other token and the token
    # in a project artifact, whose value is the one fin_line gives the whole
    # file, wait for fin_line.
    function fin_own(s,   j, t, out, i) {
        if (!FIN_ARTN || !index(s, "<")) return s
        fin_at()
        if (FIN_PKG == "") return s
        for (j = 1; j <= FIN_ARTN; j++) {
            t = FIN_TOK[FIN_ARTK[j]]
            out = ""
            while ((i = index(s, t)) > 0) {
                out = out substr(s, 1, i - 1) ((i > 1 && substr(s, i - 1, 1) == "\\") ? t : FIN_PKG)
                s = substr(s, i + length(t))
            }
            s = out s
        }
        return s
    }
    # A backslash keeps a token as written: `\<module>` renders as `<module>`.
    # The escaped token waits on a control character while the others expand.
    # A writer that doubles backslashes for YAML or TOML calls fin_keep (or
    # token_keep_var) first: once escaped, `\\<module>` no longer reads as one.
    function fin_keep(s,   k) {
        if (!index(s, "\\<")) return s
        for (k = 1; k <= FIN_N; k++) s = is_repl(s, FIN_ESC[k], FIN_HOLD[k])
        return s
    }
    # Every line of every rendered file passes here, and most hold no `<`, so
    # those skip the token loop. Tokens expand from the last declared to the
    # first, the order the engine has always used: a value that itself holds a
    # token renders as it always did.
    function fin_line(s,   k) {
        if (index(s, "<")) {
            if (FIN_ARTN) fin_at()
            s = fin_keep(s)
            for (k = FIN_N; k > 0; k--) s = is_repl(s, FIN_TOK[k], FIN_VAL[k])
        }
        if (index(s, "\034")) s = is_repl(s, "\034", "<")
        return s
    }
    function fm_value_strip(val,   n, first, last) {
        sub(/^[[:space:]]+/, "", val)
        sub(/[[:space:]]+$/, "", val)
        n = length(val)
        if (n >= 2) {
            first = substr(val, 1, 1)
            last = substr(val, n, 1)
            if ((first == "\"" && last == "\"") || (first == "\047" && last == "\047")) {
                val = substr(val, 2, n - 2)
            }
        }
        return val
    }
    # FM_KW holds the frontmatter keys whose value the engine reads as one
    # keyword: tier, access and effort for every renderer, context, agent
    # and model for the source lint too, and disable-model-invocation for the
    # Codex skill policy. A YAML comment after such a value, a # after
    # whitespace and outside quotes, is no part of it. Every other key,
    # description and name among them, keeps its whole text.
    BEGIN {
        split("tier access effort context agent model disable-model-invocation", is_kw, " ")
        for (is_kw_i in is_kw) FM_KW[is_kw[is_kw_i]] = 1
    }
    # fm_value(key, raw) - the value of frontmatter key <key>, <raw> being
    # the text after its first colon: fm_value_strip, and for a keyword key
    # fm_scalar, which removes the comment after the value first.
    function fm_value(k, val) {
        if (!(k in FM_KW)) return fm_value_strip(val)
        return fm_scalar(val)
    }
    # fm_scalar(raw) - one YAML scalar written as <raw>, a keyword value or
    # a list item: a comment after it, a # after whitespace and outside
    # quotes, is no part of it. A value that is quoted and then commented is
    # the quoted text; one with anything else after its closing quote reads
    # as fm_value_strip reads it.
    function fm_scalar(val,   t, q, i) {
        t = val
        sub(/^[[:space:]]+/, "", t)
        q = substr(t, 1, 1)
        if (q == "\"" || q == "\047") {
            i = index(substr(t, 2), q)
            if (i > 0 && substr(t, i + 2) ~ /^([[:space:]]+#.*)?[[:space:]]*$/) return substr(t, 2, i - 1)
            return fm_value_strip(val)
        }
        sub(/[[:space:]]+#.*$/, "", val)
        return fm_value_strip(val)
    }
    function base_name(p,   q, m) { m = split(p, q, "/"); return q[m] }
    # The name a source renders under (decision 0021) comes from the source
    # catalog, which hands a batch its `<path> US <name>` lines through
    # ENVIRON["IS_NAME_MAP"]. A path the map does not hold keeps its own name.
    BEGIN {
        is_nm_n = split(ENVIRON["IS_NAME_MAP"], is_nm_rows, "\n")
        for (is_nm_i = 1; is_nm_i <= is_nm_n; is_nm_i++) {
            is_nm_p = index(is_nm_rows[is_nm_i], sprintf("%c", 31))
            if (is_nm_p > 0) ART_NAME[substr(is_nm_rows[is_nm_i], 1, is_nm_p - 1)] = substr(is_nm_rows[is_nm_i], is_nm_p + 1)
        }
    }
    # art_file(path, ext) — the output file name: the catalog name plus <ext>,
    # or the source file name itself.
    function art_file(p, ext) { return (p in ART_NAME) ? ART_NAME[p] ext : base_name(p) }
    # art_name(path) — the catalog name, or the file name without `.md`.
    function art_name(p,   b) {
        if (p in ART_NAME) return ART_NAME[p]
        b = base_name(p); sub(/\.md$/, "", b); return b
    }
    # tgt_drop(line) — whether a frontmatter line belongs to `targets:` or
    # `exclude_targets:` (decision 0021), which select adapters and are
    # removed from every rendered copy. Call tgt_reset() at the start of each
    # file and tgt_drop() for each of its frontmatter lines in order: a block
    # list, or a flow list spanning lines, goes with its key.
    function tgt_reset() { split("", TGT_ST) }
    function tgt_drop(s) { return fm_key_drop(s, "^(targets|exclude_targets):", TGT_ST) }
    # fm_key_drop(line, re, st) — tgt_drop for any key matching <re>: whether
    # the frontmatter line is such a key or the block or flow list that
    # continues one. A block list continues on indented lines, blank ones and
    # items at the indent of the key itself (`- Read`), which YAML allows.
    # <st> holds the state of one caller, cleared per file with
    # split("", st), so two callers in one program never share it.
    function fm_key_drop(s, re, st,   v) {
        if (st["c"] == "block") {
            if (s ~ /^[ \t]/ || s == "" || s ~ /^-([ \t]|$)/) return 1
            st["c"] = ""
        } else if (st["c"] == "flow") {
            if (index(s, "]")) st["c"] = ""
            return 1
        }
        if (s !~ re) return 0
        v = substr(s, index(s, ":") + 1)
        sub(/[ \t]+#.*$/, "", v)
        gsub(/^[ \t]+|[ \t]+$/, "", v)
        if (v == "") st["c"] = "block"
        else if (substr(v, 1, 1) == "[" && !index(v, "]")) st["c"] = "flow"
        return 1
    }
'
unset _is_row _is_names _is_art _is_k

# is_fin_awk_vars — export each token's value as IS_LAYOUT_VALUE_<k>, <k> its
# row in IS_LAYOUT_TOKENS, and set the global IS_FIN_V to the -v binding that
# points IS_AWK_LIB at those variables; a program run without IS_FIN_V
# expands every token to nothing, as it always did. The values travel through
# the environment, which awk reads verbatim: a -v value has its backslashes
# read as escapes, and BSD awk refuses one that holds a newline. One variable
# per token, so no byte a value holds can split it into two. Rebuilt on every
# call: the IS_* env contract is exported after this file is sourced, and a
# caller may set one variable for a single call. A row that follows the
# artifact exports its value outside a package.
is_fin_awk_vars() {
    local row rest var def k=0
    for row in "${IS_LAYOUT_TOKENS[@]}"; do
        rest="${row#* }"
        var="${rest%% *}"
        var="${var#@}"
        def=""
        case "$rest" in *' '*) def="${rest#* }" ;; esac
        k=$((k + 1))
        export "IS_LAYOUT_VALUE_$k=${!var:-$def}"
    done
    IS_FIN_V=(-v FIN_ENV=IS_LAYOUT_VALUE_)
}

# finalize_output_files <file>...
# The single exit gate for every file an adapter writes: expand layout tokens,
# then normalize CRLF -> LF, for any number of files in one awk process. Each
# file is buffered in full and written back in place when the input moves to
# the next file, so no temp files and no per-file mv are needed; a failed run
# is covered by sync.sh's transaction restore.
finalize_output_files() {
    [ "$#" -gt 0 ] || return 0
    is_fin_awk_vars
    awk "${IS_FIN_V[@]}" "$IS_AWK_LIB"'
        function flush_file(   i) {
            if (out_file == "") return
            for (i = 1; i <= line_n; i++) print buf[i] > out_file
            close(out_file)
        }
        FNR == 1 { flush_file(); out_file = FILENAME; line_n = 0 }
        { sub(/\r$/, ""); buf[++line_n] = fin_line($0) }
        END { flush_file() }
    ' "$@"
}

# finalize_output_file <file> — single-file form, kept for cold paths and
# project adapters. A missed call ships a literal `<content-dir>` into an IDE.
finalize_output_file() {
    finalize_output_files "$1"
}

# finalize_copy_files <dst_dir> <src>...
# Copy every source file to <dst_dir>/<basename> with the finalize transform
# applied on the way, all in one awk process. Replaces per-file cp+finalize
# in adapter rule loops.
finalize_copy_files() {
    local dst="$1"
    shift
    finalize_copy_named "$dst" "" "$@"
}

# finalize_copy_named <dst_dir> <name-map> <src>... — finalize_copy_files with
# each source written as <dst_dir>/<name>.md when <name-map> holds it: the
# rendered names source_artifacts_var leaves in IS_SOURCE_NAME_MAP, so
# `.draft.md` and `me.local.md` land as `draft.md` and `me.md`.
finalize_copy_named() {
    local dst="$1" map="$2" f
    shift 2
    [ "$#" -gt 0 ] || return 0
    # awk never reads a record from an empty source, so pre-create those to
    # keep the old cp behavior of producing an empty output file.
    for f in "$@"; do
        [ -s "$f" ] && continue
        if source_name_map_var "$map" "$f"; then
            : > "$dst/$IS_MAPPED_NAME.md"
        else
            : > "$dst/${f##*/}"
        fi
    done
    is_fin_awk_vars
    IS_NAME_MAP="$map" awk "${IS_FIN_V[@]}" -v dst="$dst" "$IS_AWK_LIB"'
        FNR == 1 {
            if (out_file != "") close(out_file)
            out_file = dst "/" art_file(FILENAME, ".md")
            tgt_reset()
        }
        { sub(/\r$/, "") }
        FNR == 1 { cp_fm = ($0 == "---") }
        FNR > 1 && cp_fm == 1 {
            if ($0 == "---") cp_fm = 2
            else if (tgt_drop($0)) next
        }
        { print fin_line($0) > out_file }
    ' "$@"
}

# source_name_map_var <name-map> <path> — set IS_MAPPED_NAME to the name the
# map gives <path>; return 1 when it gives none. A map is "\n" followed by one
# `<path> US <name>` line per source.
source_name_map_var() {
    source_name_map_names_var "$1" "$2"
    IS_MAPPED_NAME="${IS_MAPPED_NAMES[0]}"
    [ -n "$IS_MAPPED_NAME" ]
}

# source_name_map_names_var <name-map> <path>... — set IS_MAPPED_NAMES to the
# name the map gives each path, in argument order, or to an empty string for a
# path it does not name. The map is split once: Bash retries a pattern at every
# offset of the string it matches, so a lookup matched across the whole map
# cost time quadratic in its length, once per skill, and dominated the sync of
# a project with a hundred-odd skills. Callers pass paths in map order, so each
# search starts after the previous match; a path names one source, so the
# first match found is the only one.
source_name_map_names_var() {
    local map="$1" path entry saved_ifs="$IFS" noglob=0 at=0 i j=0 k n
    local -a entries map_keys=() map_names=()
    shift
    case $- in *f*) noglob=1 ;; esac
    set -f
    IFS=$'\n'
    # shellcheck disable=SC2206  # split on newlines only, with globbing off
    entries=($map)
    IFS="$saved_ifs"
    [ "$noglob" = 1 ] || set +f
    for entry in ${entries[@]+"${entries[@]}"}; do
        map_keys+=("${entry%%$'\x1f'*}")
        map_names+=("${entry#*$'\x1f'}")
    done
    n=${#map_keys[@]}
    IS_MAPPED_NAMES=()
    for path in "$@"; do
        IS_MAPPED_NAMES[j]=""
        for ((k = 0; k < n; k++)); do
            i=$(((at + k) % n))
            [ "${map_keys[i]}" = "$path" ] || continue
            IS_MAPPED_NAMES[j]="${map_names[i]}"
            at=$((i + 1))
            break
        done
        j=$((j + 1))
    done
}

# frontmatter_index <keys-csv> <file>...
# One awk pass over many files; prints one row per file, in argument order:
# the path, then one value per requested key, all separated by \x1f (ASCII
# unit separator — never present in frontmatter values). Value semantics are
# get_frontmatter_value's exactly: first frontmatter block only, first key
# occurrence wins, first-colon split, symmetric quote strip, and no comment
# after the value of a keyword key (fm_value in IS_AWK_LIB). The special key
# `paths#` yields the has_paths count. The first paths list is read once, here,
# for every consumer (decision 0021 routes on it): `paths[]` folds it into one
# display value, preserving YAML quotes and inline list syntax and dropping
# comments, and `paths*`
# gives its patterns, each read as fm_scalar reads a value, separated by \x1d
# (ASCII group separator). Both take a block list indented or at the key's own
# indent, skipping comment lines, a flow list on one line or several, and a
# single value. A file without
# frontmatter (or an empty file) still gets a row, with empty values. A value
# often lands in a file several artifacts share (an AGENTS.md table row), so
# a layout token that follows its artifact arrives expanded (fin_own), as it
# does from get_frontmatter_value.
frontmatter_index() {
    local keys="$1"
    shift
    [ "$#" -gt 0 ] || return 0
    awk -v keys="$keys" "$IS_AWK_LIB"'
        BEGIN {
            US = sprintf("%c", 31); GS = sprintf("%c", 29); nk = split(keys, K, ",")
            for (ki = 1; ki <= nk; ki++) if (K[ki] == "paths[]" || K[ki] == "paths*") want_list = 1
        }
        # fm_flow_items(s, out) - the items of the flow list <s> holds from
        # its first [ to the ] that closes it, each read by fm_scalar, into
        # out[1..n]; returns n. A comma or ] inside quotes belongs to its
        # item, and a # after whitespace outside quotes comments out the rest
        # of its line.
        function fm_flow_items(s, out,   n, i, m, c, q, item, prev, j) {
            n = 0; q = ""; item = ""; prev = "["; m = length(s)
            for (i = index(s, "[") + 1; i <= m; i++) {
                c = substr(s, i, 1)
                if (q != "") {
                    item = item c
                    if (q == "\"" && c == "\\" && i < m) { i++; item = item substr(s, i, 1) }
                    else if (c == q) q = ""
                } else if (c == "\"" || c == "\047") {
                    q = c; item = item c
                } else if (c == "#" && (prev == " " || prev == "\t" || prev == "\n")) {
                    j = index(substr(s, i), "\n")
                    if (!j) break
                    i += j - 1; c = "\n"
                } else if (c == "," || c == "]") {
                    item = fm_scalar(item)
                    if (item != "") out[++n] = item
                    item = ""
                    if (c == "]") return n
                } else item = item c
                prev = c
            }
            item = fm_scalar(item)
            if (item != "") out[++n] = item
            return n
        }
        # fm_uncomment(s) - <s> up to a comment, a # after whitespace and
        # outside quotes, with trailing whitespace dropped; quotes stay.
        function fm_uncomment(s,   i, m, c, q, prev) {
            q = ""; prev = " "; m = length(s)
            for (i = 1; i <= m; i++) {
                c = substr(s, i, 1)
                if (q != "") { if (c == q) q = "" }
                else if (c == "\"" || c == "\047") q = c
                else if (c == "#" && (prev == " " || prev == "\t")) { s = substr(s, 1, i - 1); break }
                prev = c
            }
            sub(/[[:space:]]+$/, "", s)
            return s
        }
        # pl_patterns() - the patterns of the paths list this file holds,
        # GS-joined: a block list and a single value collect them while the
        # list is read, a flow list splits once its text is complete.
        function pl_patterns(   n, i, s, it) {
            if (pl_mode != "flow") return pl_text
            split("", it)
            n = fm_flow_items(pl_text, it)
            s = ""
            for (i = 1; i <= n; i++) s = s (i > 1 ? GS : "") it[i]
            return s
        }
        function store(   i, row, pats) {
            if (cur == "") return
            row = cur
            pats = (pl_mode == "") ? "" : pl_patterns()
            for (i = 1; i <= nk; i++) row = row US ((K[i] == "paths*") ? pats : V[i])
            R[cur] = row
        }
        FNR == 1 {
            store()
            cur = FILENAME
            for (ri = 1; ri <= nk; ri++) { V[ri] = (K[ri] == "paths#") ? 0 : ""; delete SEEN[ri] }
            in_fm = 0; fm_done = 0; paths_list = 0; pl_mode = ""; pl_text = ""
        }
        { sub(/\r$/, "") }
        FNR == 1 && $0 == "---" { in_fm = 1; next }
        FNR == 1 { fm_done = 1 }
        in_fm && !fm_done && $0 == "---" { fm_done = 1; next }
        fm_done || !in_fm { next }
        {
            if (index($0, "<")) $0 = fin_own($0)
            if (paths_list && /^[[:space:]]*#/) next
            if (paths_list && (/^[[:space:]]+/ || /^-[[:space:]]+/ || /^\]/)) {
                item = $0
                sub(/^[[:space:]]*/, "", item)
                if (pl_mode == "flow") pl_text = pl_text "\n" item
                else if (pl_mode == "block" && item ~ /^-([[:space:]]|$)/) {
                    pat = item
                    sub(/^-[[:space:]]*/, "", pat)
                    pat = fm_scalar(pat)
                    if (pat != "") pl_text = pl_text (pl_text == "" ? "" : GS) pat
                }
                sub(/^-[[:space:]]+/, "", item)
                item = fm_uncomment(item)
                if (item != "") {
                    for (ki = 1; ki <= nk; ki++)
                        if (K[ki] == "paths[]") V[ki] = V[ki] (V[ki] == "" ? "" : " ") item
                }
                next
            }
            if ($0 !~ /^[[:space:]]*$/) paths_list = 0
            idx = index($0, ":")
            if (idx == 0) next
            k = substr($0, 1, idx - 1)
            if (k == "paths" && want_list && pl_mode == "") {
                # The first paths list: what follows the colon decides its
                # shape, and the lines after it continue it.
                paths_list = 1
                pl_raw = substr($0, idx + 1)
                sub(/^[[:space:]]+/, "", pl_raw)
                pl_text = pl_raw
                sub(/^#.*$/, "", pl_text)
                if (pl_text ~ /^[[:space:]]*$/) { pl_mode = "block"; pl_text = "" }
                else if (substr(pl_text, 1, 1) == "[") pl_mode = "flow"
                else { pl_mode = "scalar"; pl_text = fm_scalar(pl_text) }
            }
            for (ki = 1; ki <= nk; ki++) {
                if (K[ki] == "paths#") {
                    if (k == "paths") V[ki]++
                } else if (K[ki] == "paths[]" && k == "paths" && !(ki in SEEN)) {
                    SEEN[ki] = 1
                    V[ki] = fm_uncomment(pl_raw)
                } else if (k == K[ki] && !(ki in SEEN)) {
                    SEEN[ki] = 1
                    V[ki] = fm_value(k, substr($0, idx + 1))
                }
            }
        }
        END {
            store()
            for (ai = 1; ai < ARGC; ai++) {
                if (ARGV[ai] in R) print R[ARGV[ai]]
                else {
                    row = ARGV[ai]
                    for (ki = 1; ki <= nk; ki++) row = row US ((K[ki] == "paths#") ? 0 : "")
                    print row
                }
            }
        }
    ' "$@"
}

# token_keep_var <s> — fin_keep for the shell escapers below, whose output
# fin_line finalizes later: an escaped layout token gives up its backslash
# before they double backslashes. Sets IS_TOKEN_KEPT.
token_keep_var() {
    local s="$1" fs=$'\034' t
    case "$s" in
        *'\<'*)
            for t in "${IS_LAYOUT_NAMES[@]}"; do
                s="${s//\\<$t>/$fs$t>}"
            done
            ;;
    esac
    IS_TOKEN_KEPT="$s"
}

# Escape a string for safe interpolation into a TOML basic string ("..").
# Backslash and double-quote are escaped; control chars stripped.
# Fork-free form: sets IS_TOML_ESCAPED; the printing form wraps it.
toml_escape_var() {
    local s
    token_keep_var "$1"
    s="${IS_TOKEN_KEPT//\\/\\\\}"
    s="${s//\"/\\\"}"
    # Strip any literal newline / carriage return — TOML basic strings
    # do not allow them; multi-line content belongs in `"""..."""`.
    s="${s//$'\n'/ }"
    s="${s//$'\r'/}"
    IS_TOML_ESCAPED="$s"
}

toml_escape() {
    toml_escape_var "$1"
    printf '%s' "$IS_TOML_ESCAPED"
}

# Escape a string for safe interpolation into a YAML double-quoted scalar.
# Fork-free form: sets IS_YAML_ESCAPED; the printing form wraps it.
yaml_dq_escape_var() {
    local s
    token_keep_var "$1"
    s="${IS_TOKEN_KEPT//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/ }"
    s="${s//$'\r'/}"
    IS_YAML_ESCAPED="$s"
}

yaml_dq_escape() {
    yaml_dq_escape_var "$1"
    printf '%s' "$IS_YAML_ESCAPED"
}

# --- Source Resolution -------------------------------------------------------
#
# Every `sources.*` entry is a repo-relative path resolved as
# `$repo_root/<entry>`. Fetching, version resolution and pinning belong to the
# CLI: by the time the engine runs, an installed package is an ordinary
# directory under the store, indistinguishable from project content.

# Map an absolute file path to a repo-root-relative path for use as a link
# target inside a COMMITTED file (e.g. AGENTS.md). A file under $repo_root gets
# its repo-relative path; one resolved outside it has no stable, committable
# path, so this returns the empty string — callers MUST then emit the bare
# name, never the absolute path. The `${path#"$repo_root"/}` strip is a no-op
# when $path is not under $repo_root, which is how that case is detected.
repo_rel_link() {
    repo_rel_link_var "$1" "$2"
    printf '%s' "$IS_REPO_REL"
}

# repo_rel_link_var — fork-free form: sets IS_REPO_REL ("" when the path is
# not under the repo root) instead of printing.
repo_rel_link_var() {
    local repo_root="$1" path="$2" rel
    rel="${path#"$repo_root"/}"
    if [ "$rel" = "$path" ]; then
        IS_REPO_REL=""
    else
        IS_REPO_REL="$rel"
    fi
}

# Repo-root-relative path of an existing DIRECTORY — by identity, not spelling.
# `${dir#"$repo_root"/}` is a plain string strip, which silently yields the
# unchanged absolute path when the two were produced from different spellings of
# the same location. That is not hypothetical: Git Bash reaches the Windows temp
# dir through two mounts (`/tmp/...` and `/c/Users/.../Temp/...`) and `pwd`
# prints whichever one you arrived through, so `REPO_ROOT` (from `git
# rev-parse`) and `LS_UMBRELLA_DIR` (from the invocation path) can disagree
# character-by-character while naming the same directory. AGENTS.md is
# committed, so a failed strip would bake a machine-specific absolute path into
# version control.
#
# Walks up from <dir> comparing each ancestor to <repo_root> with `-ef`
# (device+inode — identity, immune to spelling), collecting basenames.
# Echoes "" when <dir> is not inside <repo_root>, or does not exist.
# Usage: rel="$(repo_rel_dir "$repo_root" "$LS_MODULE_DIR")"   # -> intelligence/sync
repo_rel_dir() {
    local repo_root="$1" dir="$2"
    local cur rel="" parent base depth=0
    cur="$(cd "$dir" 2>/dev/null && pwd)" || return 0
    [ -d "$repo_root" ] || return 0
    while [ "$depth" -lt 64 ]; do
        if [ "$cur" -ef "$repo_root" ]; then
            printf '%s' "$rel"
            return 0
        fi
        parent="$(dirname "$cur")"
        base="$(basename "$cur")"
        [ "$parent" = "$cur" ] && return 0      # reached the filesystem root
        rel="$base${rel:+/$rel}"
        cur="$parent"
        depth=$((depth + 1))
    done
}

# Resolve a single source entry to an absolute local directory. Every entry is
# a repo-relative path by the time it gets here: the CLI resolves, fetches and
# pins packages, so a package is just a directory under the store, and the list
# parser has already expanded a package reference to that directory.
# ALWAYS returns 0 (echoes nothing on failure) so `set -e` callers using
# `dir="$(resolve_source_dir ...)"` never abort; the caller's existing
# `[ -d "$dir" ] || continue` guard then skips an unresolved source.
# Usage: dir="$(resolve_source_dir "$repo_root" "$src")"
resolve_source_dir() {
    printf '%s' "$1/$2"
}

# emit_wrapped_bodies <spec>
# Batch writer for adapters that wrap each source body in generated
# header/tail lines: one awk process emits every output file. <spec> holds
# one \n-separated record per file, fields separated by \x1f:
#   src \x1f dst \x1f mode \x1f trim \x1f escape \x1f header \x1f tail
# where mode selects the body extraction (`strip` = strip_frontmatter
# semantics, `fence` = body only after a closed frontmatter fence, so a file
# without frontmatter yields nothing, `fence_nofm` = fence, or the whole file
# when it never opened one; in every mode only a `---` on line 1 opens
# frontmatter, so a later pair is body, and in `fence` no body at all),
# trim=1 drops trailing blank
# body lines and emits a single blank line for an empty body (the
# $(...)-capture-then-echo
# semantics the per-file code had), escape=toml applies the TOML triple-quote
# body escaping, and header/tail are literal output lines each prefixed with
# \x1e. Every output line passes through fin_line. The spec travels through
# the environment — awk -v would corrupt backslashes in escaped header values.
emit_wrapped_bodies() {
    local spec="$1"
    [ -n "$spec" ] || return 0
    local -a srcs=()
    local rec
    while IFS= read -r rec; do
        [ -n "$rec" ] || continue
        srcs+=("${rec%%$'\x1f'*}")
    done <<< "$spec"
    [ "${#srcs[@]}" -gt 0 ] || return 0
    is_fin_awk_vars
    IS_WRAP_SPEC="$spec" awk "${IS_FIN_V[@]}" "$IS_AWK_LIB"'
        BEGIN {
            US = sprintf("%c", 31); LS = sprintf("%c", 30)
            n = split(ENVIRON["IS_WRAP_SPEC"], recs, "\n")
            for (i = 1; i <= n; i++) {
                if (recs[i] == "") continue
                split(recs[i], f, US)
                DST[f[1]] = f[2]; MODE[f[1]] = f[3]; TRIM[f[1]] = f[4]
                ESC[f[1]] = f[5]; HEAD[f[1]] = f[6]; TAIL[f[1]] = f[7]
            }
        }
        function emit_lines(block,   m, parts, j) {
            m = split(block, parts, LS)
            for (j = 2; j <= m; j++) print fin_line(parts[j]) > out_file
        }
        # A file is written once the next one has started, so the source its
        # text came from is named for fin_line.
        function flush_file(   j, last) {
            if (out_file == "") return
            FIN_CUR = cur
            emit_lines(HEAD[cur])
            if (TRIM[cur] == "1") {
                last = 0
                for (j = 1; j <= body_n; j++) if (body[j] != "") last = j
                if (last == 0) print fin_line("") > out_file
                else for (j = 1; j <= last; j++) print fin_line(body[j]) > out_file
            } else {
                for (j = 1; j <= body_n; j++) print fin_line(body[j]) > out_file
            }
            emit_lines(TAIL[cur])
            close(out_file)
            out_file = ""
        }
        FNR == 1 {
            flush_file()
            cur = FILENAME; out_file = DST[cur]; SEENF[cur] = 1
            body_n = 0; in_fm = 0; past_fm = 0; no_body = 0
        }
        { sub(/\r$/, "") }
        FNR == 1 && (MODE[cur] == "strip" || MODE[cur] == "fence_nofm") && $0 != "---" { past_fm = 1 }
        FNR == 1 && MODE[cur] == "fence" && $0 != "---" { no_body = 1 }
        no_body { next }
        /^---$/ {
            if (!past_fm) { in_fm = !in_fm; if (!in_fm) past_fm = 1; next }
        }
        {
            if (MODE[cur] == "fence_nofm") { if (!past_fm && in_fm) next }
            else if (!past_fm) next
            line = $0
            if (ESC[cur] == "toml") {
                line = is_repl(fin_keep(line), "\\", "\\\\")
                line = is_repl(line, "\"\"\"", "\"\"\\\"")
            }
            body[++body_n] = line
        }
        END {
            flush_file()
            # An empty source never produces a record, so emit its header and
            # tail here — the per-file code still wrote the wrapper.
            for (i = 1; i < ARGC; i++) {
                if (ARGV[i] in SEENF) continue
                SEENF[ARGV[i]] = 1
                cur = ARGV[i]; out_file = DST[cur]; body_n = 0
                flush_file()
            }
        }
    ' "${srcs[@]}"
}

# emit_rule_bodies <file>... — every rule's body without its frontmatter, in
# one awk, a blank line after each: how AGENTS.md inlines always-on rules, and
# how Codex's AGENTS.override.md adds the ones AGENTS.md does not carry. Only
# a `---` on line 1 opens frontmatter: a rule without it keeps every `---` pair
# in its body, a YAML example in a code fence included. The file is finalized
# as a whole, so a token that follows its artifact is expanded here (fin_own).
emit_rule_bodies() {
    [ "$#" -gt 0 ] || return 0
    awk "$IS_AWK_LIB"'
        FNR == 1 { if (NR != 1) print ""; in_fm = 0; past_fm = 0 }
        { sub(/\r$/, "") }
        FNR == 1 && $0 != "---" { past_fm = 1 }
        /^---$/ {
            if (!past_fm) { in_fm = !in_fm; if (!in_fm) { past_fm = 1 }; next }
        }
        past_fm || !in_fm { print fin_own($0) }
        END { print "" }
    ' "$@"
}

# Copy a markdown file with frontmatter, ensuring free-text string fields are
# wrapped in double quotes. Used by adapters that feed strict-YAML consumers
# (Codex CLI rejects unquoted colons / booleans). Idempotent — already-quoted
# values pass through untouched. Operates only inside the first `---` ... `---`
# block; body is preserved verbatim.
#
# Quoted fields: description, argument-hint
# When wrapping an unquoted value, literal `\` and `"` inside it are escaped
# (`\\`, `\"`) so an inner quote — e.g. `Use as a quick "what do we have" view`
# — cannot prematurely terminate the generated double-quoted scalar. Values the
# author already wrapped (in `"` or `'`) pass through untouched. An escaped
# layout token is resolved first (fin_keep), so <dst> still needs
# finalize_output_file, as every emitted file does; a token that follows the
# artifact is expanded here, where the source is known (fin_own).
#
# Usage: copy_md_with_quoted_frontmatter "src.md" "dst.md"
copy_md_with_quoted_frontmatter() {
    local src="$1"
    local dst="$2"
    awk "$IS_AWK_LIB"'
        function yamlq(s,    out, i, c) {
            out = ""
            for (i = 1; i <= length(s); i++) {
                c = substr(s, i, 1)
                if (c == "\\") out = out "\\\\"
                else if (c == "\"") out = out "\\\""
                else out = out c
            }
            return out
        }
        BEGIN { state = "before" }
        { sub(/\r$/, ""); if (index($0, "<")) $0 = fin_own($0) }
        state == "before" {
            if (NR == 1 && $0 == "---") { state = "in_fm"; print; next }
            state = "after"; print; next
        }
        state == "in_fm" {
            if ($0 == "---") { state = "after"; print; next }
            idx = index($0, ":")
            if (idx == 0) { print; next }
            key = substr($0, 1, idx - 1)
            sub(/^[[:space:]]+/, "", key); sub(/[[:space:]]+$/, "", key)
            if (key != "description" && key != "argument-hint") { print; next }
            val = substr($0, idx + 1)
            sub(/^[[:space:]]+/, "", val); sub(/[[:space:]]+$/, "", val)
            if (val == "") { print; next }
            first = substr(val, 1, 1)
            last = substr(val, length(val), 1)
            if ((first == "\"" && last == "\"") || (first == "\047" && last == "\047")) { print; next }
            print key ": \"" yamlq(fin_keep(val)) "\""
            next
        }
        state == "after" { print }
    ' "$src" > "$dst"
}

# Copy a skill directory in full: SKILL.md plus any bundled resources
# (references/, scripts/, assets/ — the Agent Skills standard lets a skill
# ship support files beside SKILL.md, and SKILL.md bodies point at them by
# relative path, so dropping them breaks the skill at runtime). Markdown is
# normalized to LF; every other file is copied byte-for-byte so potentially
# binary assets survive. A symlink never reaches the output: the plan
# skill_source_inventory made turns a link inside its source into the regular
# file or directory it points at and leaves any other out, and the flush
# removes a link no plan covered (a copy from outside every skills source), so
# no host file outside the source is ever copied in (decision 0017).
#
# SKILL.md frontmatter is quoted for EVERY consumer, not only the strict-YAML
# ones. `argument-hint: [pr-number]` is a YAML *flow sequence*, so an unquoted
# hint arrives as a list and Claude Code refuses the whole skill with
# "argument-hint must be a string" — the skill silently disappears from the
# picker. Quoting is idempotent: an already-quoted value passes through
# untouched.
#
# The same pass renders SKILL.md's `effort:` for the tool that reads the copy
# (map_effort_var): the first `effort:` line becomes the tool's level, and is
# dropped — with every later one — when the tool has no level for it. The
# plain forms render for the shared `open` tree, which keeps a neutral level as
# written and drops only an empty or off-scale one.
# Usage: copy_skill_bundle "src/skill/dir" "dest/skill/dir"
copy_skill_bundle() {
    _skill_bundles_reset
    _skill_bundle_stage "$1" "$2" || return 1
    _skill_bundles_flush open
}

# copy_skill_bundle_dirs <dest_root> <src_dir>... — batch form: ONE cp -R
# copies every source skill directory into <dest_root>/<skill-name>, then one
# awk pass quotes and finalizes every bundled markdown file across all
# bundles. A later source with the same skill name overwrites file-by-file in
# order, exactly like the sequential per-bundle copies did. A skill with links
# to resolve is copied from its materialized stage, in the same order.
copy_skill_bundle_dirs() {
    copy_skill_bundle_dirs_for open "$@"
}

# copy_skill_bundle_dirs_for <tool> <dest_root> <src_dir>... — the batch form
# for a tree one tool reads, rendering `effort:` for that tool.
copy_skill_bundle_dirs_for() {
    local effort_tool="$1" dest_root="$2"
    shift 2
    copy_skill_bundle_dirs_named "$effort_tool" "$dest_root" "" "$@"
}

# copy_skill_bundle_dirs_named <tool> <dest_root> <name-map> <src_dir>... — the
# batch form with each skill copied to <dest_root>/<name> when <name-map> holds
# its directory: the rendered names source_artifacts_var leaves in
# IS_SOURCE_NAME_MAP, so `deploy.local/` lands as `deploy/` and still matches
# its own `name: deploy`. Only a skill whose name differs from its directory
# costs a copy of its own.
copy_skill_bundle_dirs_named() {
    local effort_tool="$1" dest_root="$2" map="$3"
    shift 3
    [ "$#" -gt 0 ] || return 0
    local src from name dest i linked=0 renamed=0
    local -a srcs=() names=()
    for src in "$@"; do
        srcs+=("${src%/}")
    done
    source_name_map_names_var "$map" "${srcs[@]}"
    for ((i = 0; i < ${#srcs[@]}; i++)); do
        src="${srcs[i]}"
        name="${src##*/}"
        if [ -n "${IS_MAPPED_NAMES[i]}" ] && [ "${IS_MAPPED_NAMES[i]}" != "$name" ]; then
            name="${IS_MAPPED_NAMES[i]}"
            renamed=1
        fi
        names+=("$name")
        ! _ski_planned "$src" || linked=1
    done
    mkdir -p "$dest_root"
    if [ "$linked" = 0 ] && [ "$renamed" = 0 ]; then
        cp -R "${srcs[@]}" "$dest_root/"
    else
        for ((i = 0; i < ${#srcs[@]}; i++)); do
            src="${srcs[i]}"
            from="$src"
            if _ski_planned "$src"; then
                _skill_bundle_materialize "$src" || return 1
                from="$IS_SKI_STAGED"
            fi
            dest="$dest_root/${names[i]}"
            if [ "${names[i]}" = "${src##*/}" ]; then
                cp -R "$from" "$dest_root/" || return 1
            elif [ -e "$dest" ]; then
                # A second skill of one name merges file by file, as the
                # batch copy of same-named directories does.
                cp -R "$from/." "$dest/" || return 1
            else
                cp -R "$from" "$dest" || return 1
            fi
            [ "$from" = "$src" ] || rm -rf "${IS_SKI_STAGED%/*}"
        done
    fi
    _skill_bundles_reset
    for ((i = 0; i < ${#names[@]}; i++)); do
        _skill_bundle_note "$dest_root/${names[i]}" "${srcs[i]}"
    done
    _skill_bundles_flush "$effort_tool"
}

_skill_bundles_reset() {
    _SB_QUOTE_LIST=""
    _SB_SEEN=""
    _SB_SRC_MAP=""
    _SB_DESTS=()
}

_skill_bundle_stage() {
    local src="${1%/}" dest="$2"
    mkdir -p "$dest"
    if _ski_planned "$src"; then
        _skill_bundle_materialize "$src" || return 1
        cp -R "$IS_SKI_STAGED/." "$dest/" || return 1
        rm -rf "${IS_SKI_STAGED%/*}"
    else
        cp -R "$src/." "$dest/"
    fi
    _skill_bundle_note "$dest" "$src"
}

# _skill_bundle_materialize <skill_dir> — copy a skill whose plan holds links
# into a fresh stage and apply the plan there, parents first: each planned link
# is replaced by a copy of the file or directory it resolves to inside its
# source, or removed. Sets IS_SKI_STAGED to <stage>/<name>; the caller copies
# it on and removes the stage. Spawns per link, never per file — a source
# without links never comes here.
_skill_bundle_materialize() {
    local src="$1" key stage out rec rel act phys first=1
    _ski_key_var "$src"
    key="$_SKI_KEY"
    stage="$(mktemp -d -t intelligence-skill-XXXXXX)" || return 1
    out="$stage/${key##*/}"
    while IFS= read -r rec; do
        case "$rec" in
            "$key$IS_SKI_US"*) ;;
            *) continue ;;
        esac
        rec="${rec#"$key$IS_SKI_US"}"
        rel="${rec%%"$IS_SKI_US"*}"
        rec="${rec#*"$IS_SKI_US"}"
        act="${rec%%"$IS_SKI_US"*}"
        phys="${rec#*"$IS_SKI_US"}"
        if [ "$first" = 1 ]; then
            first=0
            if [ -z "$rel" ]; then
                # The skill directory itself is the link.
                mkdir "$out" && cp -R "$phys/." "$out/" || return 1
                continue
            fi
            cp -R "$src" "$stage/" || return 1
        fi
        # The copy holds the link itself here; `rm -f` never follows it and
        # refuses a directory, so a plan that no longer matches stops the run.
        rm -f "$out/$rel" || return 1
        case "$act" in
            f) cp "$phys" "$out/$rel" || return 1 ;;
            d) mkdir "$out/$rel" && cp -R "$phys/." "$out/$rel/" || return 1 ;;
        esac
    done <<< "$IS_SKI_PLAN"
    IS_SKI_STAGED="$out"
}

# _skill_bundle_note <dest> <src> — record a staged bundle for the flush pass:
# mark its SKILL.md for frontmatter quoting, deduplicate the destination, and
# map it to the skill directory it was copied from, so a layout token that
# follows its artifact finds that skill's package (IS_FIN_SRC_MAP). A later
# source of one name maps last, as its files land last.
_skill_bundle_note() {
    local dest="$1"
    _SB_SRC_MAP="$_SB_SRC_MAP${dest%/}"$'\x1f'"$2"$'\n'
    if [ -f "$dest/SKILL.md" ]; then
        _SB_QUOTE_LIST="$_SB_QUOTE_LIST$dest/SKILL.md"$'\n'
    fi
    # The same skill name from a later source overwrites the earlier copy;
    # keep one dest entry so the flush does not process the files twice.
    case "${_SB_SEEN:-$'\n'}" in
        *$'\n'"$dest"$'\n'*) ;;
        *)
            _SB_DESTS+=("$dest")
            _SB_SEEN="${_SB_SEEN:-$'\n'}$dest"$'\n'
            ;;
    esac
}

# _skill_bundles_flush <effort-tool>
_skill_bundles_flush() {
    [ "${#_SB_DESTS[@]}" -gt 0 ] || return 0
    local -a mds=() links=()
    local f listing quote_list="$_SB_QUOTE_LIST" src_map="$_SB_SRC_MAP"
    # Captured, not streamed: a listing cut short could leave a link behind.
    listing="$(find "${_SB_DESTS[@]}" \( -type l -o -type f -name '*.md' \) -print)" || {
        echo "ERROR: could not list the skill copies under ${_SB_DESTS[0]%/*}" >&2
        return 1
    }
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        if [ -L "$f" ]; then links+=("$f"); else mds+=("$f"); fi
    done <<< "$listing"
    # A link only a copy from outside every skills source can bring: no plan
    # resolved it, so it is not followed but removed.
    if [ "${#links[@]}" -gt 0 ]; then
        rm -f "${links[@]}" || return 1
        for f in "${links[@]}"; do
            echo "WARNING: ${f#"${REPO_ROOT:-}"/} was copied as a symlink from outside every skills source — removed; generated output never holds one" >&2
        done
    fi
    _skill_bundles_reset
    [ "${#mds[@]}" -gt 0 ] || return 0
    effort_map_var "$1"
    # One awk: quote free-text frontmatter fields in each top-level SKILL.md
    # (strict-YAML consumers reject unquoted colons; `argument-hint:
    # [pr-number]` would otherwise arrive as a YAML flow sequence and the
    # skill silently vanishes from the picker), render its `effort:` for the
    # tool, and expand layout tokens in every bundled markdown file. Quoting is
    # idempotent — already-quoted values pass through untouched. The quote list
    # and the effort map travel through the environment, like
    # emit_wrapped_bodies specs. The effort key is matched exactly as
    # frontmatter_index reads it, so the line rewritten is the one the
    # lint judged. Each copy maps to its skill directory, so a token that
    # follows the artifact renders for the package the skill came from.
    is_fin_awk_vars
    IS_QUOTE_LIST="$quote_list" IS_EFFORT_MAP="$IS_EFFORT_MAP" IS_FIN_SRC_MAP="$src_map" \
        awk "${IS_FIN_V[@]}" "$IS_AWK_LIB"'
        BEGIN {
            qn = split(ENVIRON["IS_QUOTE_LIST"], QL, "\n")
            for (qi = 1; qi <= qn; qi++) if (QL[qi] != "") QUOTE[QL[qi]] = 1
            en = split(ENVIRON["IS_EFFORT_MAP"], EL, "\n")
            for (ei = 1; ei <= en; ei++) {
                eq = index(EL[ei], "=")
                if (eq > 0) EFFORT[substr(EL[ei], 1, eq - 1)] = substr(EL[ei], eq + 1)
            }
        }
        function yamlq(s,    out, i, c) {
            out = ""
            for (i = 1; i <= length(s); i++) {
                c = substr(s, i, 1)
                if (c == "\\") out = out "\\\\"
                else if (c == "\"") out = out "\\\""
                else out = out c
            }
            return out
        }
        function flush_file(   i) {
            if (out_file == "") return
            for (i = 1; i <= line_n; i++) print buf[i] > out_file
            close(out_file)
        }
        FNR == 1 {
            flush_file()
            out_file = FILENAME; line_n = 0
            state = (FILENAME in QUOTE) ? "before" : ""
            effort_seen = 0
            tgt_reset()
        }
        { sub(/\r$/, "") }
        state == "before" {
            if (FNR == 1 && $0 == "---") state = "in_fm"
            else state = "after"
        }
        state == "in_fm" && FNR > 1 && $0 != "---" && tgt_drop($0) { next }
        state == "in_fm" && FNR > 1 && substr($0, 1, 7) == "effort:" {
            if (effort_seen++) next
            val = fm_value("effort", substr($0, 8))
            if (!(val in EFFORT)) next
            # A comment after the level goes with the rewrite, so the copy
            # reads as the level alone.
            if (EFFORT[val] != val || val != fm_value_strip(substr($0, 8))) $0 = "effort: " EFFORT[val]
        }
        state == "in_fm" && FNR > 1 {
            if ($0 == "---") state = "after"
            else {
                idx = index($0, ":")
                if (idx > 0) {
                    key = substr($0, 1, idx - 1)
                    sub(/^[[:space:]]+/, "", key); sub(/[[:space:]]+$/, "", key)
                    if (key == "description" || key == "argument-hint") {
                        val = substr($0, idx + 1)
                        sub(/^[[:space:]]+/, "", val); sub(/[[:space:]]+$/, "", val)
                        if (val != "") {
                            first = substr(val, 1, 1)
                            last = substr(val, length(val), 1)
                            if (!((first == "\"" && last == "\"") || (first == "\047" && last == "\047"))) {
                                $0 = key ": \"" yamlq(fin_keep(val)) "\""
                            }
                        }
                    }
                }
            }
        }
        { buf[++line_n] = fin_line($0) }
        END { flush_file() }
    ' "${mds[@]}"
}

# Copy skill directories into an Agent Skills open-standard location.
# The destination is a directory whose immediate children are skill folders
# containing SKILL.md (e.g. .agents/skills/<name>/SKILL.md). Free-text
# frontmatter fields are quoted for strict YAML consumers; lenient consumers
# accept the result unchanged, so this one copy can be shared across tools.
#
# Owns the full lifecycle of `$output_dir`: removes every existing skill
# subfolder, recreates the directory, then populates it. Sibling FILES at
# `$output_dir` are preserved (only immediate subdirectories are pruned).
# Multiple adapters may target the same path (e.g. Codex + Pi both write to
# `.agents/skills/`); calls are idempotent because every caller writes the
# same content from `intelligence/skills/`. Adapters MUST NOT do their own
# clean / mkdir for this dir — the helper is the single owner.
#
# Usage: sync_open_skill_dirs "$REPO_ROOT" "$CONFIG_FILE" "$dest_dir"
sync_open_skill_dirs() {
    local repo_root="$1"
    local config_file="$2"
    local output_dir="$3"

    # Several adapters share this destination in one run (Codex, Pi and
    # opencode all feed .agents/skills/) and the contract requires them to
    # write identical content, so the second and later calls replay the first
    # call's output instead of pruning and re-copying every skill.
    if [ "${IS_OPEN_SKILLS_DEST:-}" = "$output_dir" ] && [ "${IS_OPEN_SKILLS_CFG:-}" = "$config_file" ]; then
        printf '%s' "$IS_OPEN_SKILLS_LOG"
        return 0
    fi

    if [ -d "$output_dir" ]; then
        # Prune both real subdirectories and symlinks (incl. dir-symlinks):
        # "-type d" alone would leave a stale symlinked skill in place and
        # break the "helper owns the full lifecycle" contract.
        find "$output_dir" -mindepth 1 -maxdepth 1 \( -type d -o -type l \) -exec rm -rf {} +
    fi
    mkdir -p "$output_dir"

    local count=0 log="" i rel
    local -a skill_dirs=()
    # Every tool that reads this directory reads all of it, so a skill lands
    # here when it is for any of them (decision 0021). The engine names the
    # enabled readers from their contracts.
    normalize_path_var "$output_dir"
    rel="${IS_NORM_PATH#"$repo_root"/}"
    source_artifacts_var "$repo_root" "$config_file" skills \
        "${IS_OPEN_SKILLS_READERS-antigravity codex opencode pi}" "$rel/{}"
    # Guard on the count, then expand quoted: Bash 3.2 (macOS) errors on an
    # empty array under `set -u`, and quoting keeps a path with a space or a
    # glob character intact.
    for ((i = 0; i < ${#IS_SOURCE_FILES[@]}; i++)); do
        skill_dirs+=("${IS_SOURCE_FILES[i]%/SKILL.md}/")
        count=$((count + 1))
        log+="  skill: ${IS_SOURCE_NAMES[i]}"$'\n'
    done
    # copy_skill_bundle_dirs owns the frontmatter-quoting pass, so every
    # target gets it — not just this open-standard dir.
    if [ "$count" -gt 0 ]; then
        copy_skill_bundle_dirs_named open "$output_dir" "$IS_SOURCE_NAME_MAP" "${skill_dirs[@]}"
        open_skill_invocation_policies "$output_dir" || return 1
    fi

    log+="  -> Skills: $count"$'\n'
    printf '%s' "$log"
    IS_OPEN_SKILLS_DEST="$output_dir"
    IS_OPEN_SKILLS_CFG="$config_file"
    IS_OPEN_SKILLS_LOG="$log"
}

# open_skill_invocation_policies <open_skills_dir> — `disable-model-invocation:
# true` keeps a skill out of automatic selection in Claude Code, Cursor and
# Copilot, but Codex ignores that key and reads the same intent from
# `agents/openai.yaml` beside SKILL.md. Source skills stay tool-neutral: the
# policy file is derived here, in the open-standard tree Codex reads, so every
# adapter sharing that tree writes the same bytes. A skill that ships its own
# `agents/openai.yaml` keeps the rest of it: the output copy gains the policy
# when the author's file sets none, and a file whose policy says otherwise, or
# that sync cannot read as saying it, refuses the render — an owner-only skill
# Codex can still select is the exact failure the field exists to prevent, so
# it never passes as a success. The tree holds no symlink — copy_skill_bundle_dirs
# renders a link inside its source as a regular file and leaves any other out —
# so a skill whose SKILL.md or agents/openai.yaml is a link in its source is
# read and enforced like any other.
open_skill_invocation_policies() {
    local output_dir="$1" path dir flag rows refusals
    local -a skill_mds=() policy_dirs=() policies=() authored=()
    for path in "$output_dir"/*/SKILL.md; do
        [ ! -f "$path" ] || skill_mds+=("$path")
    done
    [ "${#skill_mds[@]}" -gt 0 ] || return 0
    # Captured, not streamed: a reader cut short must fail the render rather
    # than quietly drop a policy and hand the skill back to the model.
    rows="$(frontmatter_index "disable-model-invocation" "${skill_mds[@]}")" || {
        echo "ERROR: could not read skill frontmatter under $output_dir" >&2
        return 1
    }
    while IFS=$'\x1f' read -r path flag; do
        [ "$flag" = "true" ] || continue
        dir="${path%/SKILL.md}"
        path="$dir/agents"
        if [ -s "$path/openai.yaml" ]; then
            authored+=("$path/openai.yaml")
            continue
        fi
        policy_dirs+=("$path")
        policies+=("$path/openai.yaml")
    done <<< "$rows"
    if [ "${#authored[@]}" -gt 0 ]; then
        refusals="$(enforce_authored_invocation_policies "${authored[@]}")" || {
            echo "ERROR: could not read or rewrite agents/openai.yaml under $output_dir" >&2
            return 1
        }
        if [ -n "$refusals" ]; then
            while IFS=$'\t' read -r path flag; do
                path="${path%/agents/openai.yaml}"
                echo "ERROR: ${path##*/} sets disable-model-invocation: true, but its agents/openai.yaml $flag — make them agree, or Codex can still select the skill" >&2
            done <<< "$refusals"
            return 1
        fi
    fi
    [ "${#policies[@]}" -gt 0 ] || return 0
    mkdir -p "${policy_dirs[@]}"
    for path in "${policies[@]}"; do
        printf '%s\n' '# Generated by intelligence-sync from disable-model-invocation in SKILL.md. Do not edit manually.' \
            'policy:' '  allow_implicit_invocation: false' > "$path"
    done
    finalize_output_files "${policies[@]}"
}

# enforce_authored_invocation_policies <openai.yaml>... — one awk pass over
# author-owned Codex files of skills that set `disable-model-invocation: true`.
# A file already setting `policy.allow_implicit_invocation: false` is left
# alone; one without that key gains it, inside an existing `policy:` block or
# as a new block, every other line kept. Only the plain boolean on a direct
# child of `policy:` counts — the key Codex reads. A file that sets it
# otherwise, or whose `policy:` sync cannot read or extend safely, is printed
# as `<file>\t<reason>` and left untouched for the caller to refuse.
enforce_authored_invocation_policies() {
    awk '
        function reset() {
            file = ""; n = 0; haspol = 0; inpol = 0; polline = 0
            inline = ""; child = ""; val = ""; hasval = 0; bad = ""
        }
        # A one-line policy counts only as a flat flow mapping of plain
        # scalars holding the key itself; a quoted or nested value is not read.
        function inline_ok(s,   body, parts, k, i, p) {
            if (s !~ /^\{.*\}$/) return 0
            body = substr(s, 2, length(s) - 2)
            if (body ~ /[{}"\047]/ || index(body, "[") || index(body, "]")) return 0
            k = split(body, parts, ",")
            for (i = 1; i <= k; i++) {
                p = parts[i]
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", p)
                if (p ~ /^allow_implicit_invocation[[:space:]]*:[[:space:]]*false$/) return 1
            }
            return 0
        }
        function finish(   i, ind) {
            if (file == "") return
            if (bad == "" && inline != "" && !inline_ok(inline))
                bad = "has policy: " inline ", which does not plainly set allow_implicit_invocation: false"
            if (bad == "" && hasval && val != "false")
                bad = "sets policy.allow_implicit_invocation: " (val == "" ? "null" : val)
            if (bad != "") { printf "%s\t%s\n", file, bad; reset(); return }
            if (inline != "" || hasval) { reset(); return }
            ind = (child != "") ? child : "  "
            for (i = 1; i <= n; i++) {
                print L[i] > file
                if (haspol && i == polline) print ind "allow_implicit_invocation: false" > file
            }
            if (!haspol) {
                print "policy:" > file
                print "  allow_implicit_invocation: false" > file
            }
            close(file)
            reset()
        }
        BEGIN { reset() }
        FNR == 1 { finish(); file = FILENAME }
        { sub(/\r$/, ""); L[++n] = $0 }
        /^["\047]?policy["\047]?[[:space:]]*:/ {
            if (haspol) bad = "has more than one policy: key"
            haspol = 1; polline = n; inpol = 1
            rest = $0
            sub(/^[^:]*:[[:space:]]*/, "", rest)
            sub(/[[:space:]]+#.*$/, "", rest)
            sub(/^#.*$/, "", rest)
            sub(/[[:space:]]+$/, "", rest)
            if (rest != "") { inline = rest; inpol = 0 }
            next
        }
        inpol && /^[^[:space:]#]/ { inpol = 0 }
        # The first indented line fixes the depth of the direct children of
        # policy:, and a deeper line belongs to another key, not the one Codex
        # reads.
        inpol && /^[[:space:]]+[^[:space:]#]/ {
            match($0, /^[[:space:]]+/)
            cur = substr($0, 1, RLENGTH)
            if (child == "") {
                child = cur
                if ($0 ~ /^[[:space:]]+-([[:space:]]|$)/) bad = "has a policy: that is not a mapping"
            } else if (length(cur) < length(child)) {
                bad = "has a policy: block indented inconsistently"
            }
            if (cur == child && $0 ~ /^[[:space:]]+["\047]?allow_implicit_invocation["\047]?[[:space:]]*:/) {
                v = $0
                sub(/^[^:]*:[[:space:]]*/, "", v)
                sub(/[[:space:]]+#.*$/, "", v)
                sub(/^#.*$/, "", v)
                sub(/[[:space:]]+$/, "", v)
                hasval = 1; val = v
            }
        }
        END { finish() }
    ' "$@"
}

# Lint YAML frontmatter for common pitfalls (unquoted colons, leading tabs).
# Print warnings to stderr; do not fail. Strict consumers (Codex CLI) reject
# these files with cryptic messages — catching them in sync gives better DX.
# Each finding is a `WARNING:` line: the author has to edit the source, so
# `sync --compact` (the first sync `init` runs) must keep it.
# Batched: one awk process lints every file passed.
# The engine lints every source once, so this is also where an `effort:` off
# IS_EFFORT_LEVELS is reported — read with frontmatter_index's semantics,
# first occurrence only. Adapters render it as absent and say nothing, so the
# warning names the source exactly once however many tools render it. Unlike
# the lint notes it is an unindented `WARNING:` line, because `sync --compact`
# (and so `init`) keeps only those (decision 0015).
# This form takes no repository root, so its warnings name each file as the
# caller passed it; the engine's pass, source_frontmatter_scan, names it
# relative to the root.
# Usage: lint_frontmatter_files "a.md" "b.md" ...
lint_frontmatter_files() {
    [ "$#" -gt 0 ] || return 0
    awk -v levels="$IS_EFFORT_LEVELS" "$IS_AWK_LIB$_IS_AWK_LINT" "$@"
}

# The word budgets of the authoring rule's Size table
# (packages/sync/rules/intelligence-authoring.md), one `<kind>=<words>` per
# kind: a rule, an agent and a skill's SKILL.md, each measured whole, and any
# paragraph, list item or table row. The source lint measures the project's
# own sources against them with the count of audit check R7
# (packages/sync/skills/intelligence-review-context/references/audit-checks.md),
# and cli/tests/unit-engine.sh holds the table, R7 and these numbers together.
IS_WORD_BUDGETS="rule=2000 agent=500 skill=1500 paragraph=150"

# The lint rules, shared with source_frontmatter_scan, which runs them in the
# same pass that reads routing fields. Every rule may end with `next`, so a
# program that joins them puts its own rules first. Every warning names the
# source as lint_src: relative to ENVIRON["IS_LINT_ROOT"] when the file lies
# under it, so a warning reads the same from any checkout, from the private
# copy `sync --check` renders in, and in the replay of an unchanged sync.
_IS_AWK_LINT='
        BEGIN {
            nl = split(levels, LV, " ")
            allowed = ""
            for (li = 1; li <= nl; li++) {
                LEVEL[LV[li]] = 1
                allowed = allowed (li > 1 ? ", " : "") LV[li]
            }
            lint_root = ENVIRON["IS_LINT_ROOT"]
            # The agent sources, the access values for which Claude Code
            # writes its own tools: or disallowedTools:, and those for which
            # Cursor writes its own readonly: (source_frontmatter_scan fills
            # them; the plain form lints no file as an agent).
            na = split(ENVIRON["IS_LINT_AGENTS"], LA, "\n")
            for (li = 1; li <= na; li++) if (LA[li] != "") LINT_AGENT[LA[li]] = 1
            na = split(ENVIRON["IS_LINT_TOOLS_ACCESS"], LA, " ")
            for (li = 1; li <= na; li++) TOOLS_ACCESS[LA[li]] = 1
            na = split(ENVIRON["IS_LINT_DENY_ACCESS"], LA, " ")
            for (li = 1; li <= na; li++) DENY_ACCESS[LA[li]] = 1
            na = split(ENVIRON["IS_LINT_RO_ACCESS"], LA, " ")
            for (li = 1; li <= na; li++) RO_ACCESS[LA[li]] = 1
            # Which of claude and cursor the project enables.
            na = split(ENVIRON["IS_LINT_TOOLS_ON"], LA, " ")
            for (li = 1; li <= na; li++) LINT_ON[LA[li]] = 1
            # The access vocabulary, IS_ACCESS_LEVELS, for the warning about a
            # value outside it.
            na = split(ENVIRON["IS_LINT_ACCESS_LEVELS"], LA, " ")
            access_allowed = ""
            for (li = 1; li <= na; li++) {
                ACCESS_LEVEL[LA[li]] = 1
                access_allowed = access_allowed (li > 1 ? ", " : "") LA[li]
            }
            na = split("agent model tier context access tools disallowedTools readonly", LA, " ")
            for (li = 1; li <= na; li++) FK_WANT[LA[li]] = 1
            # The word budgets, IS_WORD_BUDGETS: WB[<kind>] is its words.
            na = split(ENVIRON["IS_LINT_WORD_BUDGETS"], LA, " ")
            for (li = 1; li <= na; li++)
                if ((wb_i = index(LA[li], "=")) > 0) WB[substr(LA[li], 1, wb_i - 1)] = substr(LA[li], wb_i + 1) + 0
            WB_FENCE = sprintf("%c%c%c", 96, 96, 96)
        }
        # Word budgets, counted as audit check R7 of intelligence-review-context
        # counts: every word after the frontmatter counts toward the file, code
        # blocks and their fences included, and a paragraph runs between blank
        # lines, fences and code, with a heading, list item or table row
        # starting a new one. Only a project source is measured, the scope
        # tok_check reads: a package source is for its own authors to change.
        # A file over the budget of its kind warns once, and its longest
        # paragraph over the paragraph budget once more, when the file ends.
        function wb_line() {
            if (FNR == 1 && $0 ~ /^---[ \t]*$/) { wb_fm = 1; return }
            if (wb_fm) { if ($0 ~ /^---[ \t]*$/) wb_fm = 0; return }
            wb_w += NF
            if (index($1, WB_FENCE) == 1) { wb_code = !wb_code; wb_p = 0; return }
            if (wb_code || NF == 0) { wb_p = 0; return }
            if ($0 ~ /^[ \t]*(#|[-*] |[0-9]+\. |\|)/) wb_p = 0
            if (!wb_p) wb_at = FNR
            wb_p += NF
            if (wb_p > wb_max) { wb_max = wb_p; wb_max_at = wb_at }
        }
        function wb_report(   b) {
            if (!wb_on) return
            wb_on = 0
            b = WB[wb_kind]
            if (b != "" && wb_w > b)
                printf "WARNING: %s is %d words, over the %s budget of %d\n", lint_src, wb_w, wb_kind, b > "/dev/stderr"
            b = WB["paragraph"]
            if (b != "" && wb_max > b)
                printf "WARNING: %s:%d has a %d-word paragraph, over the budget of %d\n", lint_src, wb_max_at, wb_max, b > "/dev/stderr"
        }
        # Keys copied as written that do something other than they read, told
        # at the closing fence from the first occurrence of each key. On a
        # skill: agent: and model: without context: fork, and tier:, which only
        # an agent reads. On an agent: an access: outside the vocabulary, which
        # every adapter renders as full access; model:, which the tier
        # replaces in every tool; the tools: or disallowedTools: that Claude
        # Code replaces with what access: grants; and the readonly: that
        # Cursor replaces with what access: sets, each only where that tool
        # renders the agent. One warning per file and key, however many tools
        # render it.
        # fk_renders(tool) - the project enables <tool>, and the targets: and
        # exclude_targets: of the agent, read by source_frontmatter_scan, leave
        # it in; `committed` counts as in, since it depends on the Git policy.
        function fk_renders(t,   tl) {
            if (!(t in LINT_ON)) return 0
            tl = " " sx_v["targets"] " "
            if (sx_has["targets"] && !index(tl, " " t " ") && !index(tl, " committed ")) return 0
            if (sx_has["exclude_targets"] && index(" " sx_v["exclude_targets"] " ", " " t " ")) return 0
            return 1
        }
        function fk_report(   fork, acc) {
            if (is_skill) {
                fork = (FKV["context"] == "fork")
                if (FKV["agent"] != "" && !fork)
                    printf "WARNING: %s:%d agent: selects nothing without context: fork — fork the skill or remove the field\n", lint_src, FKL["agent"] > "/dev/stderr"
                if (FKV["model"] != "" && !fork)
                    printf "WARNING: %s:%d model: without context: fork switches the session model for the rest of the turn and drops the prompt cache — fork the skill or remove the field\n", lint_src, FKL["model"] > "/dev/stderr"
                if (FKV["tier"] != "")
                    printf "WARNING: %s:%d tier: is read on agents only — on a skill every tool receives it as written\n", lint_src, FKL["tier"] > "/dev/stderr"
            }
            if (is_agent) {
                acc = FKV["access"]
                if (acc != "" && !(acc in ACCESS_LEVEL))
                    printf "WARNING: %s:%d access \"%s\" is not one of %s — every tool renders it as full access\n", lint_src, FKL["access"], acc, access_allowed > "/dev/stderr"
                if (FKV["model"] != "")
                    printf "WARNING: %s:%d model: on an agent is not read — tier: selects its model in every tool; pin one under models.<tool>.<tier>\n", lint_src, FKL["model"] > "/dev/stderr"
                if (("tools" in FKL) && (acc in TOOLS_ACCESS) && fk_renders("claude"))
                    printf "WARNING: %s:%d tools: is replaced in Claude Code by the tools access: %s grants — set access: instead\n", lint_src, FKL["tools"], acc > "/dev/stderr"
                if (("disallowedTools" in FKL) && (acc in DENY_ACCESS) && fk_renders("claude"))
                    printf "WARNING: %s:%d disallowedTools: is replaced in Claude Code by what access: %s disallows — set access: instead\n", lint_src, FKL["disallowedTools"], acc > "/dev/stderr"
                if (("readonly" in FKL) && (acc in RO_ACCESS) && fk_renders("cursor"))
                    printf "WARNING: %s:%d readonly: is replaced in Cursor by what access: %s sets — set access: instead\n", lint_src, FKL["readonly"], acc > "/dev/stderr"
            }
        }
        # A layout token that cannot mean what it renders as: joined to a word
        # or a path around it, or an XML element closed on the same line. A
        # module-name placeholder `<module>_update_N` rendered as the package
        # path. Packages use tokens by design, so only project sources (under
        # the root, outside its package store) are read, and an escaped token
        # (`\<module>`) is literal. The tokens are FIN_TOK from IS_AWK_LIB.
        function tok_check(l,   k, t, n, at, p, b, a) {
            for (k = 1; k <= FIN_N; k++) {
                t = FIN_TOK[k]; n = length(t); at = 0
                while ((p = index(substr(l, at + 1), t)) > 0) {
                    at += p
                    b = (at > 1) ? substr(l, at - 1, 1) : ""
                    a = substr(l, at + n, 2)
                    at += n - 1
                    if (b == "\\") continue
                    if (b ~ /[[:alnum:]_]/ || b == "/" || a ~ /^([[:alnum:]_-]|[.][[:alnum:]_])/ \
                        || index(l, "</" substr(t, 2))) {
                        printf "WARNING: %s:%d %s is part of the text around it, but sync renders this layout token as %s; write \\%s to keep it as written\n", \
                            lint_src, FNR, t, FIN_VAL[k], t > "/dev/stderr"
                        break
                    }
                }
            }
        }
        FNR == 1 {
            wb_report()
            in_fm = 0; done = 0; effort_seen = 0
            lint_under = lint_root != "" && index(FILENAME, lint_root "/") == 1
            lint_src = lint_under ? substr(FILENAME, length(lint_root) + 2) : FILENAME
            tok_own = lint_under && index(FILENAME, lint_root "/.intelligence/") != 1
            is_skill = FILENAME ~ /(^|\/)SKILL\.md$/
            is_agent = FILENAME in LINT_AGENT
            split("", FKL); split("", FKV)
            wb_on = tok_own; wb_kind = is_agent ? "agent" : (is_skill ? "skill" : "rule")
            wb_fm = 0; wb_w = 0; wb_code = 0; wb_p = 0; wb_max = 0; wb_max_at = 0
        }
        { sub(/\r$/, "") }
        tok_own && index($0, ">") { tok_check($0) }
        wb_on { wb_line() }
        END { wb_report() }
        done { next }
        FNR == 1 && $0 != "---" { done = 1; next }
        FNR == 1 { in_fm = 1; next }
        in_fm && $0 == "---" { if (is_skill || is_agent) fk_report(); done = 1; next }
        in_fm && (is_skill || is_agent) && match($0, /^[A-Za-z]+:/) {
            fk = substr($0, 1, RLENGTH - 1)
            if ((fk in FK_WANT) && !(fk in FKL)) {
                FKL[fk] = FNR
                FKV[fk] = fm_value(fk, substr($0, RLENGTH + 1))
            }
        }
        in_fm && substr($0, 1, 7) == "effort:" && !effort_seen++ {
            effort = fm_value("effort", substr($0, 8))
            if (effort != "" && !(effort in LEVEL)) {
                printf "WARNING: %s:%d effort \"%s\" is not one of %s — ignored, so no tool receives an effort from this file\n", lint_src, FNR, effort, allowed > "/dev/stderr"
            }
        }
        in_fm && /^\t/ {
            printf "WARNING: %s:%d leading tab in frontmatter (use spaces)\n", lint_src, FNR > "/dev/stderr"
        }
        in_fm && /^[a-zA-Z0-9_-]+:[[:space:]]+[^"\047|>[{]/ {
            value_start = index($0, ":") + 1
            value = substr($0, value_start)
            sub(/^[[:space:]]+/, "", value)
            if (value ~ /:[[:space:]]/ || value ~ /:$/) {
                col = index(value, ":") + value_start
                printf "WARNING: %s:%d unquoted colon in value at column %d — wrap value in quotes\n", lint_src, FNR, col > "/dev/stderr"
            }
            if (value ~ /"/) {
                printf "WARNING: %s:%d literal double quote in unquoted value — wrap value in single quotes or escape as \\\" so strict-YAML targets accept it\n", lint_src, FNR > "/dev/stderr"
            }
        }
        # Field-length limits. Both Claude Code and the Agent Skills standard
        # reject an over-long description outright ("Skill description must be
        # at most 1024 characters") and the skill vanishes from the picker with
        # no other signal, so catching it at sync time is the only cheap warning
        # the author ever gets. Measured on the value, quotes excluded; a block
        # scalar (`description: |`) is skipped — its length is not on this line.
        in_fm && /^(description|name):[[:space:]]*[^|>[:space:]]/ {
            key = substr($0, 1, index($0, ":") - 1)
            val = substr($0, index($0, ":") + 1)
            sub(/^[[:space:]]+/, "", val); sub(/[[:space:]]+$/, "", val)
            first = substr(val, 1, 1); last = substr(val, length(val), 1)
            if ((first == "\"" && last == "\"") || (first == "\047" && last == "\047")) {
                val = substr(val, 2, length(val) - 2)
            }
            limit = (key == "name") ? 64 : 1024
            if (length(val) > limit) {
                printf "WARNING: %s:%d %s is %d chars — over the %d-char limit; the skill/agent will be REJECTED at load time\n", lint_src, FNR, key, length(val), limit > "/dev/stderr"
            }
        }
'

# lint_frontmatter <file> — single-file form for project adapters.
lint_frontmatter() {
    lint_frontmatter_files "$1"
}

# --- Frontmatter Parsing ---

# Extract a single value from YAML frontmatter by key.
# Splits on the FIRST colon only, so values containing additional colons
# (e.g. `description: "Use when: fixing APIs"`) are preserved. Reads only
# inside the first `---` ... `---` frontmatter block; body content is ignored.
# Strips surrounding double or single quotes from the value, and the comment
# after the value of a keyword key (fm_value). A layout token that follows
# its artifact arrives expanded, as from frontmatter_index.
# Usage: get_frontmatter_value "tier" "path/to/file.md"
get_frontmatter_value() {
    local key="$1"
    local file="$2"
    awk -v k="$key" "$IS_AWK_LIB"'
        { sub(/\r$/, "") }
        NR == 1 && $0 != "---" { exit }
        NR == 1 { in_fm = 1; next }
        in_fm && $0 == "---" { exit }
        !in_fm { next }

        {
            idx = index($0, ":")
            if (idx == 0) next
            line_key = substr($0, 1, idx - 1)
            if (line_key != k) next
            print fin_own(fm_value(k, substr($0, idx + 1)))
            exit
        }
    ' "$file"
}

# Check if a file starts with YAML frontmatter (---)
has_frontmatter() {
    local file="$1"
    awk 'NR==1 { sub(/\r$/, ""); if ($0 == "---") print 1; else print 0; exit }' "$file"
}

# Strip YAML frontmatter, print body only.
# Reads the first `---` ... `---` block at the top of the file and emits
# everything after the closing fence verbatim. CRLF-safe (trailing \r stripped
# per line). If the file has no frontmatter, the entire file is printed.
# Shared by adapters that wrap source agent bodies into IDE-native templates
# (currently pi.sh, opencode.sh) — do NOT inline-duplicate this awk block.
# A layout token that follows its artifact is expanded here, where the source
# is known (fin_own); the output still needs finalize_output_file.
# Usage: body="$(strip_frontmatter "path/to/file.md")"
strip_frontmatter() {
    local file="$1"
    awk "$IS_AWK_LIB"'
        BEGIN { in_fm = 0; past_fm = 0 }
        { sub(/\r$/, "") }
        # No frontmatter: first line is not a `---` fence — treat the whole
        # file as body so the helper honors its "print everything if no
        # frontmatter" contract instead of emitting nothing.
        NR == 1 && $0 != "---" { past_fm = 1 }
        /^---$/ {
            if (!past_fm) {
                in_fm = !in_fm
                if (!in_fm) { past_fm = 1 }
                next
            }
        }
        past_fm { print fin_own($0) }
    ' "$file"
}

# Check if a file has a paths: field in frontmatter.
# Scoped to the first `---` ... `---` block — body content like a code
# example referencing `paths: foo` will not be miscounted.
has_paths() {
    local file="$1"
    awk '
        { sub(/\r$/, "") }
        NR == 1 && $0 != "---" { print 0; done=1; exit }
        NR == 1 { in_fm = 1; next }
        in_fm && $0 == "---" { print c+0; done=1; exit }
        in_fm && /^paths:/ { c++ }
        END { if (!done) print c+0 }
    ' "$file"
}

# --- Tier/Access Mappings ---

# Hardcoded defaults: ide:tier -> model name. Where a tool has fewer models
# than there are tiers, tiers share one (decision 0013). cli/tests/unit-engine.sh
# pins this table independently and checks the tier mappings table in
# packages/sync/references/conventions.md against it, so a bump updates both;
# the repository's dev-update-model-defaults skill walks one. Each entry cites
# the page that backs it and the date it was last checked.
# When you bump these, re-run sync in projects; any project whose manifest
# `models:` section diverges from these will print a drift warning so users
# know their override is now stale.
# get_model_default_var sets IS_MODEL_DEFAULT; get_model_default prints it.
get_model_default_var() {
    case "$1:$2" in
        # Claude Code's aliases resolve to the current Fable, Opus, Sonnet and
        # Haiku (https://code.claude.com/docs/en/model-config, checked
        # 2026-12-15), so light takes `haiku` on every Claude-backed target
        # (decision 0029).
        claude:frontier)  IS_MODEL_DEFAULT="fable" ;;
        claude:heavy)     IS_MODEL_DEFAULT="opus" ;;
        claude:standard)  IS_MODEL_DEFAULT="sonnet" ;;
        claude:light)     IS_MODEL_DEFAULT="haiku" ;;
        # Cursor documents only `inherit` or a concrete model ID
        # (https://docs.grok.com/build/agents-window/subagents, where
        # cursor.com/docs/subagents now redirects, checked 2026-12-15), so
        # every tier follows the session model unless the manifest pins one.
        cursor:frontier)  IS_MODEL_DEFAULT="inherit" ;;
        cursor:heavy)     IS_MODEL_DEFAULT="inherit" ;;
        cursor:standard)  IS_MODEL_DEFAULT="inherit" ;;
        cursor:light)     IS_MODEL_DEFAULT="inherit" ;;
        # OpenAI has no model between Astra and Sol, so frontier and heavy
        # share Astra and render identically; reasoning effort comes from
        # `effort:`, never the tier. Codex recommends GPT-6.3 Astra and GPT-6.2
        # Sol and calls GPT-6 Luna its most efficient model
        # (https://learn.chatgpt.com/docs/models, checked 2026-12-15); Copilot
        # lists all three as GA
        # (https://docs.github.com/en/copilot/reference/ai-models/supported-models,
        # checked 2026-12-15).
        copilot:frontier) IS_MODEL_DEFAULT="gpt-6.3-astra" ;;
        copilot:heavy)    IS_MODEL_DEFAULT="gpt-6.3-astra" ;;
        copilot:standard) IS_MODEL_DEFAULT="gpt-6.2-sol" ;;
        copilot:light)    IS_MODEL_DEFAULT="gpt-6-luna" ;;
        codex:frontier)   IS_MODEL_DEFAULT="gpt-6.3-astra" ;;
        codex:heavy)      IS_MODEL_DEFAULT="gpt-6.3-astra" ;;
        codex:standard)   IS_MODEL_DEFAULT="gpt-6.2-sol" ;;
        codex:light)      IS_MODEL_DEFAULT="gpt-6-luna" ;;
        # Antigravity accepts only inherit|flash|pro
        # (https://antigravity.google/docs/subagents, checked 2026-12-15), and
        # flash and pro both ran Gemini 4 Hydrogen whatever the session ran
        # (observed 2026-12-15). inherit runs the session's model, Gemini 4
        # Neon or Carbon when the session has one, so frontier and heavy share
        # it and standard and light share `flash` (decision 0035).
        antigravity:frontier)  IS_MODEL_DEFAULT="inherit" ;;
        antigravity:heavy)     IS_MODEL_DEFAULT="inherit" ;;
        antigravity:standard)  IS_MODEL_DEFAULT="flash" ;;
        antigravity:light)     IS_MODEL_DEFAULT="flash" ;;
        # OpenCode takes catalog IDs from models.dev
        # (https://opencode.ai/docs/models/, checked 2026-12-15): the same
        # models Claude Code's aliases resolve to, which models.dev lists as
        # its newest Fable, Opus, Sonnet and Haiku (checked 2026-12-15).
        opencode:frontier) IS_MODEL_DEFAULT="anthropic/claude-fable-5-2" ;;
        opencode:heavy)    IS_MODEL_DEFAULT="anthropic/claude-opus-5-5" ;;
        opencode:standard) IS_MODEL_DEFAULT="anthropic/claude-sonnet-5-5" ;;
        opencode:light)    IS_MODEL_DEFAULT="anthropic/claude-haiku-5-5" ;;
        *)                IS_MODEL_DEFAULT="" ;;
    esac
}

get_model_default() {
    get_model_default_var "$1" "$2"
    echo "$IS_MODEL_DEFAULT"
}

# Read a nested key from config.yaml: section -> sub -> key.
# Resolves `models.<ide>.<tier>` overrides and `packs.<name>.<field>`.
#
# The value strip is anchored at the FIRST colon (`[^:]*:`), never a greedy
# `.*:` — a greedy match cuts at the LAST colon on the line, which turns
# `url: https://host/repo.git` into `//host/repo.git`. An unquoted value also
# drops a trailing ` # comment`, per YAML; inside quotes a `#` is content.
#
# The sub-key is matched LITERALLY (`index(...) == 1`), never interpolated into
# a regex: a pack name may contain `.`, which as a pattern is any character, so
# `packs.a.b` would happily read a pack named `axb`.
#
# _nested_yaml_values <plain|tagged> <file> <section> <sub> <key>... — one pass
# for any number of keys, first occurrence of each. `plain` prints the value
# alone (one key); `tagged` prints `key<US>value`, US being \037.
_nested_yaml_values() {
    local tagged=0 file="$2" section="$3" sub="$4"
    [ "$1" = tagged ] && tagged=1
    shift 4
    awk -v section="$section" -v subname="$sub" -v keys="$*" -v tagged="$tagged" '
        BEGIN { n = split(keys, want, " "); left = n }
        { sub(/\r$/, "") }
        $0 ~ "^" section ":[[:space:]]*$" { in_section=1; in_sub=0; next }
        in_section && /^[a-zA-Z]/ && $0 !~ "^" section ":" { in_section=0; in_sub=0 }
        in_section && index($0, "  " subname ":") == 1 {
            if (substr($0, length(subname) + 4) ~ /^[[:space:]]*$/) { in_sub=1; next }
        }
        in_section && in_sub && /^  [A-Za-z0-9_]/ { in_sub=0 }
        in_section && in_sub {
            for (k = 1; k <= n; k++) {
                if ((k in done) || index($0, "    " want[k] ":") != 1) continue
                val = $0
                sub(/^[[:space:]]*[^:]*:[[:space:]]*/, "", val)
                if (val ~ /^"/ || val ~ /^\047/) {
                    q = substr(val, 1, 1)
                    val = substr(val, 2)
                    i = index(val, q)
                    if (i > 0) val = substr(val, 1, i - 1)
                } else {
                    sub(/[[:space:]]+#.*$/, "", val)
                    sub(/[[:space:]]+$/, "", val)
                }
                if (tagged) printf "%s\037%s\n", want[k], val
                else print val
                done[k] = 1
                if (--left == 0) exit
                break
            }
        }
    ' "$file"
}

get_nested_yaml_value() {
    _nested_yaml_values plain "$1" "$2" "$3" "$4"
}

# Resolve a model: config.yaml `models:` override wins, otherwise default.
# Usage: get_model "$CONFIG_FILE" "claude" "$tier"
get_model() {
    local config_file="$1"
    local ide="$2"
    local tier="${3:-heavy}"
    local override
    if [ -n "$config_file" ] && [ -f "$config_file" ]; then
        override=$(get_nested_yaml_value "$config_file" "models" "$ide" "$tier")
    fi
    if [ -n "${override:-}" ]; then
        echo "$override"
    else
        get_model_default "$ide" "$tier"
    fi
}

# load_model_tiers <config_file> <ide> — resolve the four standard tiers
# once per adapter run (IS_MODEL_FRONTIER / IS_MODEL_HEAVY /
# IS_MODEL_STANDARD / IS_MODEL_LIGHT) so per-file loops map tier -> model
# without forking. resolve_model_var consumes them; a non-standard tier value
# still goes through get_model so a `models:` override for it keeps working.
# One manifest pass reads all four.
load_model_tiers() {
    local config_file="$1" ide="$2" overrides="" tier val frontier="" heavy="" standard="" light=""
    IS_MODEL_CFG="$config_file"
    IS_MODEL_IDE="$ide"
    if [ -n "$config_file" ] && [ -f "$config_file" ]; then
        overrides="$(_nested_yaml_values tagged "$config_file" "models" "$ide" frontier heavy standard light)"
    fi
    while IFS=$'\037' read -r tier val; do
        case "$tier" in
            frontier) frontier="$val" ;;
            heavy) heavy="$val" ;;
            standard) standard="$val" ;;
            light) light="$val" ;;
        esac
    done <<< "$overrides"
    get_model_default_var "$ide" frontier
    IS_MODEL_FRONTIER="${frontier:-$IS_MODEL_DEFAULT}"
    get_model_default_var "$ide" heavy
    IS_MODEL_HEAVY="${heavy:-$IS_MODEL_DEFAULT}"
    get_model_default_var "$ide" standard
    IS_MODEL_STANDARD="${standard:-$IS_MODEL_DEFAULT}"
    get_model_default_var "$ide" light
    IS_MODEL_LIGHT="${light:-$IS_MODEL_DEFAULT}"
}

# resolve_model_var <tier> — set IS_MODEL from the tiers load_model_tiers
# resolved. An empty tier resolves to heavy, like get_model's default. A tier
# the tool has no default for and the manifest overrides nowhere — a typo, as a
# rule — still renders an empty model, but never silently: the run warns once
# per tool and tier, unindented on purpose because `sync --compact` keeps only
# `WARNING:` lines (decision 0016).
# shellcheck disable=SC2034  # IS_MODEL is the return channel read by adapters
resolve_model_var() {
    case "$1" in
        frontier) IS_MODEL="$IS_MODEL_FRONTIER" ;;
        heavy|"") IS_MODEL="$IS_MODEL_HEAVY" ;;
        standard) IS_MODEL="$IS_MODEL_STANDARD" ;;
        light)    IS_MODEL="$IS_MODEL_LIGHT" ;;
        *)
            IS_MODEL="$(get_model "$IS_MODEL_CFG" "$IS_MODEL_IDE" "$1")"
            [ -n "$IS_MODEL" ] && return 0
            case "${IS_MODEL_WARNED:-|}" in
                *"|$IS_MODEL_IDE:$1|"*) ;;
                *)
                    IS_MODEL_WARNED="${IS_MODEL_WARNED:-|}$IS_MODEL_IDE:$1|"
                    echo "WARNING: no $IS_MODEL_IDE model for tier '$1' — agents with it get an empty model; use frontier, heavy, standard or light, or set models.$IS_MODEL_IDE.$1" >&2
                    ;;
            esac
            ;;
    esac
}

# Print info message for each model override that differs from the
# hardcoded default. Helps users notice when a script update brings new
# defaults that their config still overrides with the old value.
# One awk pass extracts every `<ide>.<tier>=<value>` triple under `models:`;
# comparison against defaults happens in shell.
report_model_drift() {
    local config_file="$1"
    [ -f "$config_file" ] || return 0

    local triples
    triples=$(awk '
        { sub(/\r$/, "") }
        /^models:[[:space:]]*$/ { in_models=1; next }
        in_models && /^[a-zA-Z]/ { in_models=0; in_ide="" }
        in_models && /^  [a-zA-Z][a-zA-Z0-9_-]*:[[:space:]]*$/ {
            line=$0
            sub(/^  /, "", line); sub(/:[[:space:]]*$/, "", line)
            in_ide=line
            next
        }
        in_models && in_ide && /^    [a-zA-Z][a-zA-Z0-9_-]*:/ {
            line=$0; sub(/^    /, "", line)
            key=line; sub(/:.*/, "", key)
            val=line; sub(/[^:]+:[[:space:]]*/, "", val)
            gsub(/^["\047]|["\047][[:space:]]*$/, "", val)
            print in_ide "\t" key "\t" val
        }
    ' "$config_file")

    [ -z "$triples" ] && return 0

    local printed_header=0
    while IFS=$'\t' read -r ide tier from_config; do
        [ -z "$from_config" ] && continue
        local default
        get_model_default_var "$ide" "$tier"
        default="$IS_MODEL_DEFAULT"
        [ "$from_config" = "$default" ] && continue
        if [ $printed_header -eq 0 ]; then
            echo ""
            echo "=== Model overrides (${config_file##*/} differs from the engine's defaults) ==="
            printed_header=1
        fi
        printf "  %-8s %-9s config=%-20s default=%s\n" "$ide" "$tier" "\"$from_config\"" "\"$default\""
    done <<< "$triples"

    if [ $printed_header -eq 1 ]; then
        echo "  (To accept a default, remove its entry from the \`models:\` section of ${config_file##*/}.)"
    fi
}

# The `access:` values an agent source may use (decision 0026): `full`,
# `readonly` (read and search, no edits, no commands) and `runner` (read,
# search and run commands, no edit tools). The source lint warns about any
# other value, and every adapter renders one as `full`. A reader that needs
# to know what a value renders as asks the map_access_* functions below for
# each of these, never a list of its own.
IS_ACCESS_LEVELS="full readonly runner"

# Map access level to Claude tools string (fork-free form: sets
# IS_CLAUDE_TOOLS; the printing form wraps it for compatibility)
# `tools` is an allowlist and `disallowedTools` a denylist, applied first
# (code.claude.com/docs/en/sub-agents, "Restrict which tools a subagent can
# use", checked 2026-11-10). `runner` takes the read and search tools plus
# Bash, with the edit tools denied. `readonly` renders the same until
# decision 0026's breaking half drops its Bash.
map_access_to_claude_tools_var() {
    case "$1" in
        readonly|runner) IS_CLAUDE_TOOLS="Read, Grep, Glob, Bash" ;;
        # full: emit NO tools list at all. Confirmed empirically in Copilot (VSCode,
        # reading .claude/agents): a closed tools list restricts the agent to exactly
        # those tools and loses MCP; omitting the field lets it inherit every session
        # tool, MCP servers included. tools: ["*"] did NOT enable MCP - omission does.
        # (Claude Code behaves the same: no tools field = inherit all incl MCP.)
        # NOTE: omission also inherits Pylance + all built-ins, which can push the
        # request over Copilot's 128-tool cap and trigger virtual-tools grouping that
        # intermittently hides MCP. The durable fix is an explicit allowlist that
        # NAMES the MCP servers (umbraco-mcp/*, figma/*) and stays under 128; that
        # needs the project's MCP server list, so it is tracked, not encoded here yet.
        *)        IS_CLAUDE_TOOLS="" ;;
    esac
}

# Map access level to Claude disallowedTools (empty if full access)
map_access_to_claude_disallowed_var() {
    case "$1" in
        readonly|runner) IS_CLAUDE_DISALLOWED="Write, Edit" ;;
        *)        IS_CLAUDE_DISALLOWED="" ;;
    esac
}

# Map access level to the value of Cursor's `readonly` key (fork-free form:
# sets IS_CURSOR_READONLY, empty when Cursor gets no such key). Cursor's
# `readonly` blocks file edits and state-changing shell commands, and no
# other field controls access (cursor.com/docs/subagents, checked
# 2026-11-10), so `runner` takes the one restriction it has.
map_access_to_cursor_readonly_var() {
    case "$1" in
        readonly|runner) IS_CURSOR_READONLY="true" ;;
        *)               IS_CURSOR_READONLY="" ;;
    esac
}

map_access_to_claude_tools() {
    map_access_to_claude_tools_var "$1"
    echo "$IS_CLAUDE_TOOLS"
}

map_access_to_claude_disallowed() {
    map_access_to_claude_disallowed_var "$1"
    echo "$IS_CLAUDE_DISALLOWED"
}

# --- Effort Mapping ---

# `effort:` is the tool-neutral reasoning effort an agent or skill asks for,
# lowest first (decision 0015). It is independent of `tier`, which selects the
# model only. A value off this scale — matched exactly, case included — is an
# absent effort: lint_frontmatter_files warns about it and no tool receives
# one, because a typo in another source's package must not block a sync.
IS_EFFORT_LEVELS="low medium high xhigh max ultra"

# effort_levels_var <tool> — set IS_EFFORT_TOOL_LEVELS to the levels the tool's
# native effort field accepts, in scale order; empty for a tool without one.
# `open` is the shared Agent Skills tree (.agents/skills/), which keeps the
# neutral value for the tools that read it.
effort_levels_var() {
    case "$1" in
        claude)     IS_EFFORT_TOOL_LEVELS="low medium high xhigh max" ;;
        codex|open) IS_EFFORT_TOOL_LEVELS="$IS_EFFORT_LEVELS" ;;
        # Copilot, Cursor, OpenCode, Antigravity and Pi have no per-agent
        # effort field: the tool's own setting applies.
        *)          IS_EFFORT_TOOL_LEVELS="" ;;
    esac
}

# map_effort_var <tool> <effort> — set IS_EFFORT to the level the tool receives:
# the same level, or the nearest lower one the tool has (`ultra` is `max` for
# Claude Code). Empty when the effort is absent or off the scale, or the tool
# has no field. Which levels a particular model supports is the tool's call: a
# manifest may override the model, and the tools fall back on their own.
map_effort_var() {
    local level best=""
    IS_EFFORT=""
    effort_levels_var "$1"
    for level in $IS_EFFORT_LEVELS; do
        case " $IS_EFFORT_TOOL_LEVELS " in *" $level "*) best="$level" ;; esac
        if [ "$level" = "${2-}" ]; then
            IS_EFFORT="$best"
            return 0
        fi
    done
}

map_effort() {
    map_effort_var "$1" "$2"
    echo "$IS_EFFORT"
}

# effort_map_var <tool> — set IS_EFFORT_MAP to one `<neutral>=<native>` line per
# level the tool maps, so a batched awk pass rewrites `effort:` in place with
# map_effort_var's answers instead of a second copy of the mapping.
effort_map_var() {
    local level map=""
    for level in $IS_EFFORT_LEVELS; do
        map_effort_var "$1" "$level"
        [ -z "$IS_EFFORT" ] || map+="$level=$IS_EFFORT"$'\n'
    done
    IS_EFFORT_MAP="$map"
}

# --- Validation ---

# Lexically canonicalize a path: collapse `//`, `.` and `..` by pure string
# surgery, so a path that does not exist yet still normalizes (realpath -m is
# not POSIX and `cd` only works on dirs that exist). Symlinks are NOT resolved
# — validate_output_path pairs this with a `cd -P` check for paths that do
# exist.
# Usage: canon="$(normalize_path "/repo/a/../b")"   # -> /repo/b
normalize_path() {
    normalize_path_var "$1"
    printf '%s' "$IS_NORM_PATH"
}

# normalize_path_var <path> — fork-free form: sets IS_NORM_PATH instead of
# printing, so hot validation loops avoid a command-substitution subshell.
# Components are split by parameter expansion, never by `read`: a line-oriented
# read stops at the first newline, and a link target or file name may carry one
# anywhere, trailing included.
normalize_path_var() {
    local rest="$1/" p out=""
    while [ -n "$rest" ]; do
        p="${rest%%/*}"
        rest="${rest#*/}"
        case "$p" in
            ""|".") ;;
            "..")   out="${out%/*}" ;;
            *)      out="$out/$p" ;;
        esac
    done
    IS_NORM_PATH="${out:-/}"
}

# read_exact_output_var <file> — the exact answer of one `readlink` or `pwd -P`
# whose output went to <file>, followed by a NUL its caller appended only after
# that reader succeeded: `readlink -- "$p" > f && printf '\0' >> f`. Command
# substitution drops every trailing newline, and a link target or physical path
# may end in some, so the read must reach the NUL and the text must end in the
# one newline the reader prints, which is removed. Anything else is a read cut
# short and returns 1. Builtins only. Sets IS_EXACT_OUTPUT.
read_exact_output_var() {
    IS_EXACT_OUTPUT=""
    IFS= read -r -d '' IS_EXACT_OUTPUT < "$1" || return 1
    case "$IS_EXACT_OUTPUT" in
        *$'\n') IS_EXACT_OUTPUT="${IS_EXACT_OUTPUT%$'\n'}" ;;
        *) return 1 ;;
    esac
}

# Refuse to operate on output paths that could clobber content.
# Adapters `rm -rf` subdirectories of $output_dir, and the `agents` adapter
# overwrites whatever single file it is pointed at; if config.yaml aims an
# adapter at the repo root, outside the repo, at the intelligence source tree
# (whatever the user named it), or at any configured source directory, that
# write would destroy real work. Call this from sync.sh before invoking EVERY
# adapter — `agents` included: writing one file to an arbitrary path is a
# config-file-to-arbitrary-write path, no less than a cleanup is.
#
# All forbidden paths are derived dynamically — no folder name is
# hardcoded, so projects that renamed `intelligence/` (capital I, custom
# name) are protected the same way.
#
# Exits 1 with a clear message on rejection.
# Usage: validate_output_path "$REPO_ROOT" "$CONFIG_FILE" "$adapter" "$output_dir"
validate_output_path() {
    local repo_root="$1"
    local config_file="$2"
    local adapter="$3"
    local output_dir="$4"

    # A full sync validates the same path several times (preflight, snapshot,
    # the adapter run itself, and shared paths like `.agents/skills` once per
    # adapter that manages them). Success depends only on the inputs below —
    # failures exit and are never memoized — so repeats return immediately.
    local memo_key="$repo_root|$config_file|$output_dir"
    case "${IS_VOP_MEMO:-$'\n'}" in
        *$'\n'"$memo_key"$'\n'*) return 0 ;;
    esac

    # Canonicalize FIRST. Every check below is a string comparison, so a `../`
    # left in the raw value would walk straight past all of them.
    local canon
    normalize_path_var "$output_dir"
    canon="$IS_NORM_PATH"

    case "$canon" in
        ""|"/"|"$repo_root")
            echo "ERROR: targets.$adapter.output resolves to repo root or empty path: '$output_dir'" >&2
            echo "  Refusing to run — the adapter would destroy repository content." >&2
            exit 1
            ;;
    esac

    # Must stay inside the repository.
    case "$canon" in
        "$repo_root"/*) ;;
        *)
            echo "ERROR: targets.$adapter.output escapes the repository: '$output_dir'" >&2
            echo "  Resolves to '$canon', outside '$repo_root'." >&2
            exit 1
            ;;
    esac

    # A symlink ANYWHERE on the path can still lead out of the repo, which the
    # lexical pass above cannot see. The output itself usually does not exist on
    # a first sync, so checking only an existing final directory would miss the
    # common case (`.cursor` absent, but its parent `generated/` symlinked out).
    # Walk up to the deepest component that does exist and resolve THAT
    # physically. `-L` in the loop guard so a broken symlink is caught rather
    # than stepped over.
    local probe="$canon" parent
    while [ ! -e "$probe" ] && [ ! -L "$probe" ]; do
        parent="${probe%/*}"
        [ -n "$parent" ] || parent="/"
        [ "$parent" = "$probe" ] && break
        probe="$parent"
    done

    if [ -e "$probe" ] || [ -L "$probe" ]; then
        # A symlinked FILE target (e.g. `AGENTS.md` -> /etc/hosts, or a dangling
        # link) would be written straight through. Refuse rather than follow it;
        # a generated output is never legitimately a file symlink.
        if [ -L "$probe" ] && [ ! -d "$probe" ]; then
            echo "ERROR: targets.$adapter.output ('$output_dir') resolves through a symlink ('$probe')." >&2
            echo "  Refusing to write through it." >&2
            exit 1
        fi
        # Symlinked directory: allowed only while its physical target stays
        # inside the repo (`pwd -P` on both sides so a symlinked repo root
        # resolves consistently).
        local probe_dir phys repo_phys
        if [ -d "$probe" ]; then probe_dir="$probe"; else probe_dir="${probe%/*}"; [ -n "$probe_dir" ] || probe_dir="/"; fi
        phys="$(cd "$probe_dir" 2>/dev/null && pwd -P)" || phys=""
        if [ "${IS_VOP_REPO_PHYS_ROOT:-}" = "$repo_root" ]; then
            repo_phys="$IS_VOP_REPO_PHYS"
        else
            repo_phys="$(cd "$repo_root" && pwd -P)"
            IS_VOP_REPO_PHYS_ROOT="$repo_root"
            IS_VOP_REPO_PHYS="$repo_phys"
        fi
        case "${phys:-/nonexistent}" in
            "$repo_phys"|"$repo_phys"/*) ;;
            *)
                echo "ERROR: targets.$adapter.output ('$output_dir') resolves through a symlink to '$phys'," >&2
                echo "  which is outside the repository. Refusing to run." >&2
                exit 1
                ;;
        esac
    fi

    local rel="${canon#"$repo_root"/}"

    # Reject the intelligence source directory itself (parent of config.yaml).
    # Folder name is whatever the user chose — we read it from the filesystem.
    local intel_dir intel_rel
    if [ "${IS_VOP_INTEL_KEY:-}" = "$config_file" ]; then
        intel_dir="$IS_VOP_INTEL_DIR"
    else
        intel_dir="$(cd "$(dirname "$config_file")" && pwd)"
        IS_VOP_INTEL_KEY="$config_file"
        IS_VOP_INTEL_DIR="$intel_dir"
    fi
    intel_rel="${intel_dir#"$repo_root"/}"
    if [ -n "$intel_rel" ] && [ "$intel_rel" != "$intel_dir" ]; then
        case "$rel" in
            "$intel_rel"|"$intel_rel"/*)
                echo "ERROR: targets.$adapter.output points into the intelligence source tree ('$intel_rel'): '$rel'" >&2
                echo "  The adapter would overwrite or delete rules / agents / skills source files." >&2
                exit 1
                ;;
        esac
    fi

    # Explicitly protected directories (colon-separated, repo-relative). In CLI
    # mode the manifest sits at the repo root, so the parent-of-config
    # derivation above degrades to a no-op — the CLI names the source tree and
    # the package store here instead. Unset (every vendored setup) → inert.
    if [ -n "${IS_PROTECTED_DIRS:-}" ]; then
        local -a prot_arr=()
        local prot
        IFS=':' read -r -a prot_arr <<< "$IS_PROTECTED_DIRS"
        for prot in "${prot_arr[@]+"${prot_arr[@]}"}"; do
            [ -n "$prot" ] || continue
            case "$rel" in
                "$prot"|"$prot"/*)
                    echo "ERROR: targets.$adapter.output points into a protected directory ('$prot'): '$rel'" >&2
                    echo "  The adapter would overwrite or delete source or package content." >&2
                    exit 1
                    ;;
            esac
        done
    fi

    # Reject any configured source directory (rules, agents, skills).
    local section src src_rel src_list
    for section in rules agents skills; do
        load_yaml_list "$config_file" "$section"
        src_list="$IS_YAML_LIST"
        while IFS= read -r src; do
            [ -z "$src" ] && continue
            normalize_path_var "$repo_root/$src"
            src_rel="${IS_NORM_PATH#"$repo_root"/}"
            case "$rel" in
                "$src_rel"|"$src_rel"/*)
                    echo "ERROR: targets.$adapter.output ('$rel') overlaps a configured source ('$src')." >&2
                    echo "  The adapter would overwrite or delete source content." >&2
                    exit 1
                    ;;
            esac
        done <<< "$src_list"
    done

    IS_VOP_MEMO="${IS_VOP_MEMO:-$'\n'}$memo_key"$'\n'
}

# Warn about prompt directories not listed in sources.
# Scans for `rules/` / `agents/` / `skills/` directories anywhere under the
# intelligence source tree and any sibling tree with the same basename
# (e.g. nested per-component intelligence folders). Anything found that is
# not in `sources.*` is flagged. No folder name is hardcoded — the
# intelligence directory is whatever holds `config.yaml`.
warn_unsynced() {
    local repo_root="$1"
    local config_file="$2"

    local all_sources=()
    local src ign section
    for section in rules agents skills; do
        load_yaml_list "$config_file" "$section"
        while IFS= read -r src; do
            [ -z "$src" ] && continue
            normalize_path_var "$repo_root/$src"
            all_sources+=("${IS_NORM_PATH#"$repo_root/"}")
        done <<< "$IS_YAML_LIST"
    done

    # `ignore:` and `submodules:` entries leave the walk instead of its
    # results: a project's working copies, temp checkouts and submodules can
    # hold more directories than the project itself. A name matches at any
    # depth, a path matches as a suffix, and `Temp/**` means `Temp`.
    local prune=()
    for section in ignore submodules; do
        load_yaml_list "$config_file" "$section"
        while IFS= read -r ign; do
            ign="${ign%/\*\*}"
            while [ "${ign%/}" != "$ign" ]; do ign="${ign%/}"; done
            while [ "${ign#./}" != "$ign" ]; do ign="${ign#./}"; done
            while [ "${ign#/}" != "$ign" ]; do ign="${ign#/}"; done
            [ -z "$ign" ] && continue
            case "$ign" in
                */*) prune+=(-o -path "*/$ign") ;;
                *) prune+=(-o -name "$ign") ;;
            esac
        done <<< "$IS_YAML_LIST"
    done

    # The manifest sits at the repo root, so the content dir cannot be derived
    # from its location — it comes from the env contract the CLI exports.
    local intel_basename
    if [ "${IS_CLI:-0}" = "1" ]; then
        intel_basename="${IS_CONTENT_REL:-intelligence}"
        intel_basename="${intel_basename##*/}"
    else
        intel_basename="$(dirname "$config_file")"
        intel_basename="${intel_basename##*/}"
    fi

    local warnings=0

    # Prune instead of post-filtering: the old scan walked every directory in
    # the repository — .git object stores and node_modules trees included —
    # and then discarded the hits, which alone took minutes in a large
    # monorepo. Results under these names were never actionable: generated
    # tool outputs, the package store, dependency and build trees.
    while IFS= read -r found_dir; do
        local rel_dir="${found_dir#$repo_root/}"

        # Skip generated output directories and common excludes. The package
        # store (.intelligence/) is CLI-managed content reached through its own
        # sources entries — flagging it would warn on every installed package.
        case "$rel_dir" in
            .claude/*|.cursor/*|.github/*|.codex/*|.agents/*|.intelligence/*|*/node_modules/*|*/vendor/*|*/dist/*) continue ;;
        esac
        # Initial onboarding backups are immutable migration evidence, never
        # source directories. Suggesting one would reintroduce legacy content.
        case "/$rel_dir/" in
            *"/$intel_basename/_backup/"*) continue ;;
        esac

        # Only flag directories whose ancestry includes a folder with the
        # same basename as the intelligence source dir (so we catch
        # `Intelligence/rules`, `apps/billing/intelligence/rules`, etc.,
        # but not unrelated `rules/` / `agents/` directories elsewhere).
        case "/$rel_dir/" in
            *"/$intel_basename/"*) ;;
            *) continue ;;
        esac

        # Check if directory has content worth syncing (globs, no subprocess:
        # any *.md directly inside, or a SKILL.md at depth one or two —
        # `-e` because the old `find -name` matched any entry type).
        local has_content=false f
        for f in "$found_dir"/*.md; do
            [ -e "$f" ] && has_content=true
            break
        done
        if [ "$has_content" = false ] && [ -e "$found_dir/SKILL.md" ]; then
            has_content=true
        fi
        if [ "$has_content" = false ]; then
            for f in "$found_dir"/*/SKILL.md; do
                [ -e "$f" ] && has_content=true
                break
            done
        fi
        [ "$has_content" = false ] && continue

        # Check if this directory is in any source array.
        local matched=false
        for src in "${all_sources[@]+"${all_sources[@]}"}"; do
            if [ "$rel_dir" = "$src" ]; then
                matched=true
                break
            fi
        done

        if [ "$matched" = false ]; then
            echo "WARNING: NOT SYNCED: $rel_dir" >&2
            warnings=$((warnings + 1))
        fi
    done < <(find "$repo_root" \( -name ".git" -o -name "node_modules" -o -name "vendor" -o -name "dist" -o -name ".claude" -o -name ".cursor" -o -name ".github" -o -name ".codex" -o -name ".agents" -o -name ".intelligence" ${prune[@]+"${prune[@]}"} \) -prune -o -type d \( -name "rules" -o -name "agents" -o -name "skills" -o -name "Rules" -o -name "Agents" -o -name "Skills" \) -print 2>/dev/null)

    if [ $warnings -gt 0 ]; then
        # Name the command that does it. A diagnostic that ends in "edit this
        # file yourself" is the one step nobody repeats the same way twice —
        # and hand-placing an entry in an ordered list decides which artifact
        # wins. The engine may also run without the CLI around it.
        if [ "${IS_CLI:-0}" = "1" ]; then
            echo "WARNING: Wire one in: intelligence source add <rules|agents|skills> <path>" >&2
        else
            echo "WARNING: Add these paths to sources: in ${config_file##*/}" >&2
        fi
    fi
}

# --- Skill sources and the symlinks inside them (decision 0017) ---
#
# A symlink in a skills source renders as the regular file or directory it
# resolves to while that stays inside the same source, and is left out with a
# WARNING: line when it resolves outside it, nowhere, or to a directory that
# encloses it. Generated output never holds a link, and nothing is ever copied
# from outside the source (decision 0006). Every consumer takes that decision
# from here, once per run: the skill list read_source_artifact_files returns,
# which the source catalog reads, the membership skill_source_rendered
# answers, and the plan copy_skill_bundle_dirs applies to its copy. A skill
# rendered from a link is an ordinary skill from then on — quoting, token
# expansion, the effort rendering and the Codex invocation policy all run on
# the output copy.
#
# skill_source_inventory <repo_root> <config_file> fills, in the caller's
# shell and fail-closed like read_source_artifact_files:
#   IS_SKI_LIST  <source>/<skill>/SKILL.md of every rendered skill, one a line,
#                sources in manifest order, names in byte order;
#   IS_SKI_KEYS  "\n<source>/<skill>\n…", the same skills as a membership set;
#   IS_SKI_PLAN  "\n" + one record a line for every link in a rendered skill,
#                parents first: <source>/<skill> US <path in the skill copy>
#                US f|d|x US <physical target>. f and d materialize the file or
#                directory at that path, x leaves the link out; an empty path
#                is the skill directory itself.
# The resolution spawns processes only for a source that holds a link, and
# then per source and per link-chain hop, never per file.
IS_SKI_US=$'\x1f'

skill_source_inventory() {
    local repo_root="$1" config_file="$2" memo_key src dir listing
    memo_key="$repo_root"$'\n'"$config_file"
    if [ "${IS_SOURCE_FILES_MEMO:-0}" = 1 ] && [ "${IS_SKI_KEY:-}" = "$memo_key" ]; then
        return 0
    fi
    IS_SKI_KEY=""
    IS_SKI_LIST=""
    IS_SKI_KEYS=$'\n'
    IS_SKI_PLAN=$'\n'
    load_yaml_list "$config_file" "skills"
    while IFS= read -r src; do
        [ -n "$src" ] || continue
        dir="$repo_root/$src"
        while [ "${dir%/}" != "$dir" ]; do dir="${dir%/}"; done
        [ -d "$dir" ] || continue
        # Every directory and link at any depth: the top level holds the
        # skills, and a link anywhere below one is part of its bundle. -H
        # lists a source that is itself a link through it, as a glob does.
        # Command substitution, so find or sort failing stops the run here
        # instead of yielding a short list.
        listing="$(find -H "$dir" -mindepth 1 \( -type d -o -type l \) -print | LC_ALL=C sort)" || {
            echo "ERROR: cannot enumerate skills under '$dir' — refusing to render a partial list." >&2
            exit 1
        }
        [ -n "$listing" ] || continue
        _ski_source "$repo_root" "$dir" "$listing"
    done <<< "$IS_YAML_LIST"
    [ "${IS_SOURCE_FILES_MEMO:-0}" != 1 ] || IS_SKI_KEY="$memo_key"
}

# skill_source_rendered <skill_dir> — the inventory renders this skill. No
# built-in adapter calls it: they read skills through source_artifacts_var
# (decision 0021). It stays for a project adapter written against earlier
# releases that still lists a skills source with its own glob — that adapter
# keeps skipping skills sync leaves out, but not local or targeted ones.
skill_source_rendered() {
    _ski_key_var "$1"
    case "${IS_SKI_KEYS:-}" in
        *$'\n'"$_SKI_KEY"$'\n'*) return 0 ;;
    esac
    return 1
}

# _ski_key_var <skill_dir> — the key a skill is listed and planned under, its
# source and name joined by one slash however the caller spelled a trailing
# slash on either.
_ski_key_var() {
    local path="$1" parent
    while [ "${path%/}" != "$path" ]; do path="${path%/}"; done
    parent="${path%/*}"
    while [ -n "$parent" ] && [ "${parent%/}" != "$parent" ]; do parent="${parent%/}"; done
    _SKI_KEY="$parent/${path##*/}"
}

# _ski_planned <skill_dir> — the skill has links the copy has to resolve.
_ski_planned() {
    _ski_key_var "$1"
    case "${IS_SKI_PLAN:-}" in
        *$'\n'"$_SKI_KEY$IS_SKI_US"*) return 0 ;;
    esac
    return 1
}

# _ski_source <repo_root> <source_dir> <listing> — inventory one skills source.
_ski_source() {
    local repo_root="$1" f rel
    local -a tops=() links=()
    _SKI_DIR="$2"
    _SKI_ROOT_REL="${2#"$repo_root"/}"
    _SKI_REPO="$repo_root"
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        rel="${f#"$_SKI_DIR"/}"
        case "$rel" in
            */*) [ ! -L "$f" ] || links+=("$f") ;;
            *)
                tops+=("$f")
                [ ! -L "$f" ] || links+=("$f")
                ;;
        esac
    done <<< "$3"
    _SKI_LREL=(); _SKI_LSTAT=(); _SKI_LKIND=(); _SKI_LTREL=(); _SKI_LPHYS=()
    [ "${#links[@]}" -eq 0 ] || _ski_classify_links "${links[@]}"
    for f in "${tops[@]+"${tops[@]}"}"; do
        _ski_skill "${f##*/}"
    done
}

# _ski_classify_links <link>... — resolve every link of the current source and
# record where it leads: ok (inside the source), outside, dangling, or other
# (neither a file nor a directory). A link that cannot be resolved stops the
# run, like any enumeration that cannot answer.
_ski_classify_links() {
    local out root_phys rec kind phys i=0 link
    local -a recs=()
    out="$(_ski_physical "$_SKI_DIR" "$@")" || {
        echo "ERROR: cannot resolve the symlinks under '$_SKI_DIR' — refusing to render a partial list." >&2
        exit 1
    }
    while IFS= read -r rec; do recs+=("$rec"); done <<< "$out"
    if [ "${#recs[@]}" -ne $(($# + 1)) ]; then
        echo "ERROR: cannot resolve the symlinks under '$_SKI_DIR' — refusing to render a partial list." >&2
        exit 1
    fi
    root_phys="${recs[0]%/}"
    for link in "$@"; do
        rec="${recs[i + 1]}"
        kind="${rec%%"$IS_SKI_US"*}"
        phys="${rec#*"$IS_SKI_US"}"
        _SKI_LREL[i]="${link#"$_SKI_DIR"/}"
        _SKI_LKIND[i]="$kind"
        _SKI_LPHYS[i]="$phys"
        _SKI_LTREL[i]=""
        case "$kind" in
            d|f)
                case "$phys" in
                    "$root_phys"/*) _SKI_LSTAT[i]=ok; _SKI_LTREL[i]="${phys#"$root_phys"/}" ;;
                    "${root_phys:-/}") _SKI_LSTAT[i]=ok ;;
                    *) _SKI_LSTAT[i]=outside ;;
                esac
                ;;
            o) _SKI_LSTAT[i]=other ;;
            *) _SKI_LSTAT[i]=dangling ;;
        esac
        i=$((i + 1))
    done
}

# _ski_physical <source_dir> <link>... — print the source's physical path,
# then one "<kind> US <physical target>" line per link: d (directory), f
# (regular file), o (anything else) or x (dangling, or a link loop). Runs in a
# subshell so it can change directory: `cd -P` resolves a directory, and a
# file's chain is read with one readlink per hop for all links at once (no
# readlink -f on macOS).
_ski_physical() (
    local dir="$1" link target targets i k n hops=0 parent
    local -a kind=() cur=() phys=() pend=() next=() paths=()
    shift
    n=$#
    cd -P -- "$dir" 2>/dev/null || exit 1
    printf '%s\n' "$PWD"
    i=0
    for link in "$@"; do
        kind[i]=x; phys[i]=""; cur[i]="$link"
        if [ -d "$link" ]; then
            cd -P -- "$link" 2>/dev/null || exit 1
            kind[i]=d; phys[i]="$PWD"
        elif [ -f "$link" ]; then
            kind[i]=f; pend+=("$i")
        elif [ -e "$link" ]; then
            kind[i]=o
        fi
        i=$((i + 1))
    done
    while [ "${#pend[@]}" -gt 0 ]; do
        hops=$((hops + 1))
        [ "$hops" -le 40 ] || exit 1
        paths=()
        for i in "${pend[@]}"; do paths+=("${cur[i]}"); done
        targets="$(readlink "${paths[@]}")" || exit 1
        next=(); k=0
        while IFS= read -r target; do
            # More lines than links: a target held a newline.
            [ "$k" -lt "${#pend[@]}" ] || exit 1
            i="${pend[k]}"
            case "$target" in
                /*) cur[i]="$target" ;;
                *) cur[i]="${cur[i]%/*}/$target" ;;
            esac
            [ ! -L "${cur[i]}" ] || next+=("$i")
            k=$((k + 1))
        done <<< "$targets"
        [ "$k" -eq "${#pend[@]}" ] || exit 1
        pend=("${next[@]+"${next[@]}"}")
    done
    for ((i = 0; i < n; i++)); do
        if [ "${kind[i]}" = f ]; then
            parent="${cur[i]%/*}"
            cd -P -- "${parent:-/}" 2>/dev/null || exit 1
            phys[i]="${PWD%/}/${cur[i]##*/}"
        fi
        printf '%s%s%s\n' "${kind[i]}" "$IS_SKI_US" "${phys[i]}"
    done
)

# _ski_link_var <path in source> — set _SKI_K to the index of the link at that
# path, or -1.
_ski_link_var() {
    local k=0
    _SKI_K=-1
    while [ "$k" -lt "${#_SKI_LREL[@]}" ]; do
        if [ "${_SKI_LREL[k]}" = "$1" ]; then
            _SKI_K="$k"
            return 0
        fi
        k=$((k + 1))
    done
}

# _ski_loops <target> <open> — materializing the directory at <target> would
# copy one of the <open> paths (newline-separated) being materialized, the
# link itself included, so it would never end.
_ski_loops() {
    local target="$1" open
    [ -n "$target" ] || return 0
    while IFS= read -r open; do
        case "$open" in "$target"|"$target"/*) return 0 ;; esac
    done <<< "$2"
    return 1
}

# _ski_skill <name> — decide one top-level entry of the current source: a
# rendered skill (with its plan and warnings), a skill left out, or no skill.
_ski_skill() {
    local name="$1" key content open="" state rel link reason nl=$'\n'
    key="$_SKI_DIR/$name"
    _SKI_ENTRIES="$nl"
    _SKI_DROPS=""
    _ski_link_var "$name"
    if [ "$_SKI_K" -ge 0 ]; then
        # The skill directory is itself a link. A test through one that
        # leaves the source only stats it; nothing is read from outside.
        case "${_SKI_LSTAT[_SKI_K]}:${_SKI_LKIND[_SKI_K]}" in
            ok:d) ;;
            outside:d)
                _ski_warn "$name" "" "$name" outside
                return 0
                ;;
            dangling:*)
                _ski_warn "$name" "" "$name" dangling
                return 0
                ;;
            *) return 0 ;;
        esac
        content="${_SKI_LTREL[_SKI_K]}"
        if _ski_loops "$content" ""; then
            [ ! -f "$_SKI_DIR/$name/SKILL.md" ] || _ski_warn "$name" "" "$name" loop
            return 0
        fi
        _SKI_ENTRIES="$_SKI_ENTRIES$key$IS_SKI_US${IS_SKI_US}d$IS_SKI_US${_SKI_LPHYS[_SKI_K]}$nl"
        open="$nl"
    else
        content="$name"
    fi
    _ski_expand "$key" "$content" "" "$open"
    # A skill is a directory whose SKILL.md renders as a regular file.
    case "$_SKI_ENTRIES" in
        *"$nl$key${IS_SKI_US}SKILL.md${IS_SKI_US}f$IS_SKI_US"*) state=ok ;;
        *"$nl$key${IS_SKI_US}SKILL.md${IS_SKI_US}x$IS_SKI_US"*) state=dropped ;;
        *"$nl$key${IS_SKI_US}SKILL.md$IS_SKI_US"*) state=none ;;
        *)
            state=none
            [ ! -f "$_SKI_DIR/$content/SKILL.md" ] || state=ok
            ;;
    esac
    case "$state" in
        none) return 0 ;;
        dropped)
            while IFS="$IS_SKI_US" read -r rel link reason; do
                [ "$rel" != "SKILL.md" ] || _ski_warn "$name" "" "$link" "$reason"
            done <<< "$_SKI_DROPS"
            return 0
            ;;
    esac
    IS_SKI_LIST="$IS_SKI_LIST$_SKI_DIR/$name/SKILL.md$nl"
    IS_SKI_KEYS="$IS_SKI_KEYS$key$nl"
    IS_SKI_PLAN="$IS_SKI_PLAN${_SKI_ENTRIES#"$nl"}"
    while IFS="$IS_SKI_US" read -r rel link reason; do
        [ -z "$rel" ] || _ski_warn "$name" "$rel" "$link" "$reason"
    done <<< "$_SKI_DROPS"
}

# _ski_expand <key> <content> <prefix> <open> — plan every link inside the
# source directory <content> as it lands at <prefix> in the skill copy,
# recursing into each directory a link materializes. <open> holds the
# locations of the links already being materialized, for _ski_loops.
_ski_expand() {
    local key="$1" content="$2" prefix="$3" open="$4" k=0 rel out location
    while [ "$k" -lt "${#_SKI_LREL[@]}" ]; do
        rel="${_SKI_LREL[k]}"
        case "$rel" in
            "$content"/*) ;;
            *) k=$((k + 1)); continue ;;
        esac
        out="${prefix:+$prefix/}${rel#"$content"/}"
        case "${_SKI_LSTAT[k]}:${_SKI_LKIND[k]}" in
            ok:f)
                _SKI_ENTRIES="$_SKI_ENTRIES$key$IS_SKI_US$out${IS_SKI_US}f$IS_SKI_US${_SKI_LPHYS[k]}"$'\n'
                ;;
            ok:d)
                location="${rel%/*}"
                if _ski_loops "${_SKI_LTREL[k]}" "$open$location"; then
                    _ski_drop "$key" "$out" "$rel" loop
                else
                    _SKI_ENTRIES="$_SKI_ENTRIES$key$IS_SKI_US$out${IS_SKI_US}d$IS_SKI_US${_SKI_LPHYS[k]}"$'\n'
                    _ski_expand "$key" "${_SKI_LTREL[k]}" "$out" "$open$location"$'\n'
                fi
                ;;
            *) _ski_drop "$key" "$out" "$rel" "${_SKI_LSTAT[k]}" ;;
        esac
        k=$((k + 1))
    done
}

# _ski_drop <key> <path in copy> <path in source> <reason> — leave a link out.
_ski_drop() {
    _SKI_ENTRIES="$_SKI_ENTRIES$1$IS_SKI_US$2${IS_SKI_US}x$IS_SKI_US"$'\n'
    _SKI_DROPS="$_SKI_DROPS$2$IS_SKI_US$3$IS_SKI_US$4"$'\n'
}

# _ski_warn <skill> <path in copy> <path in source> <reason> — one WARNING:
# line naming the skill and the link by its own path. An empty <path in copy>
# means the whole skill is left out.
_ski_warn() {
    local link="$_SKI_ROOT_REL/$3" what
    case "$4" in
        outside) what="is a symlink that resolves outside $_SKI_ROOT_REL" ;;
        dangling) what="is a dangling symlink" ;;
        loop) what="is a symlink to a directory that encloses it" ;;
        *) what="is a symlink to neither a file nor a directory" ;;
    esac
    if [ -n "$2" ]; then
        echo "WARNING: skill '$1' renders without $2: $link $what" >&2
    else
        echo "WARNING: skill '$1' is left out of every output: $link $what" >&2
    fi
}

# Enumerate one manifest source kind using the same depth and ordering
# everywhere. Source-list order is significant; entries inside each directory
# use byte-order sorting for cross-platform determinism. The result lands in
# IS_SOURCE_FILES; callers read that array.
#
# It is deliberately not streamed out of a subshell. This list decides what
# every adapter renders, and a truncated one is indistinguishable from a
# smaller project: a short list renders an incomplete file and the run still
# reports IS_STATUS=ok. Streaming had two ways to truncate silently — a pipe
# write cut short (bash's printf surfaces EINTR as `write error: Interrupted
# system call` and drops the line) and a process substitution, which discards
# its writer's exit status entirely. Assembling in the caller's shell leaves no
# writer whose failure can be lost, and the remaining pipeline is checked. An
# enumeration that cannot answer must stop the run, never shorten the answer.
#
# With IS_SOURCE_FILES_MEMO=1 a section is enumerated once and later calls
# replay that answer. Only the engine sets it: a sync never writes into a
# source (validate_output_path refuses), so each caller would otherwise re-run
# the same find and sort for every source directory.
#
# Skills come from skill_source_inventory, which also decides what a symlink
# inside a skills source renders as.
read_source_artifact_files() {
    local repo_root="$1"
    local config_file="$2"
    local section="$3"
    local src f dir listing memo_key="" key_var="" list_var="" joined=""

    IS_SOURCE_FILES=()
    if [ "$section" = "skills" ]; then
        skill_source_inventory "$repo_root" "$config_file"
        while IFS= read -r f; do
            [ -n "$f" ] && IS_SOURCE_FILES+=("$f")
        done <<< "$IS_SKI_LIST"
        return 0
    fi
    case "${IS_SOURCE_FILES_MEMO:-0}:$section" in
        1:rules|1:agents)
            key_var="IS_SF_${section}_KEY"
            list_var="IS_SF_${section}_LIST"
            memo_key="$repo_root"$'\n'"$config_file"
            if [ "${!key_var:-}" = "$memo_key" ]; then
                listing="${!list_var:-}"
                while IFS= read -r f; do
                    [ -n "$f" ] && IS_SOURCE_FILES+=("$f")
                done <<< "$listing"
                return 0
            fi
            ;;
    esac
    load_yaml_list "$config_file" "$section"
    while IFS= read -r src; do
        [ -n "$src" ] || continue
        dir="$repo_root/$src"
        [ -d "$dir" ] || continue
        # Command substitution, so the pipeline's status is the assignment's:
        # `find` or `sort` failing aborts here instead of yielding a short list.
        # A link to a regular file is one too, read where it points, as the
        # adapters' globs always read it; a dangling one is no artifact.
        case "$section" in
            rules|agents)
                listing="$(find "$dir" -maxdepth 1 -name '*.md' \( -type f -o -type l \) -print | LC_ALL=C sort)" || {
                    echo "ERROR: cannot enumerate $section under '$dir' — refusing to render a partial list." >&2
                    exit 1
                }
                ;;
            *) continue ;;
        esac
        [ -n "$listing" ] || continue
        # A here-string redirect keeps this loop in the current shell, so the
        # array it fills survives and any failure inside it is this shell's.
        while IFS= read -r f; do
            [ -f "$f" ] || continue
            IS_SOURCE_FILES+=("$f")
            joined="$joined$f"$'\n'
        done <<< "$listing"
    done <<< "$IS_YAML_LIST"
    if [ -n "$memo_key" ]; then
        printf -v "$list_var" '%s' "$joined"
        printf -v "$key_var" '%s' "$memo_key"
    fi
}

# --- The source catalog (decision 0021) --------------------------------------
#
# Every renderer — AGENTS.md, every built-in adapter, the adapter template —
# reads sources through source_artifacts_var, so one place decides what an
# artifact is called, which artifact of a name renders, and where it may go:
#
#   name      the entry without a leading `.`, `.md` and a trailing `.local`:
#             `.environment.local.md` is the rule `environment`, `.draft.md`
#             the rule `draft`, the skill directory `deploy.local/` the skill
#             `deploy`. A leading dot means nothing.
#   local     a rule or agent named `*.local.md`, a skill directory named
#             `*.local` — exactly the patterns `init` writes to .gitignore, so
#             Git and the engine never disagree. A local artifact never renders
#             into an output Git tracks (`committed`).
#   override  across sources the later artifact of a name renders. Two of one
#             name in one directory, or a local and a non-local one anywhere,
#             refuse the sync: either would change what committed output holds
#             depending on which file a clone has.
#   targets   `targets:` lists the adapters an artifact is for, every enabled
#             one without it; `exclude_targets:` removes adapters from that
#             set. Both take adapter ids and the group `committed` — every
#             output path Git tracks — and a local artifact excludes
#             `committed` implicitly.
#
# source_catalog_build fills, in the caller's shell and fail-closed like the
# listing it reads, one row per source entry in listing order:
#   IS_CAT_SEC IS_CAT_PATH IS_CAT_NAME IS_CAT_LOCAL IS_CAT_WIN IS_CAT_HIDES
#   IS_CAT_SCOPED IS_CAT_HAS_T IS_CAT_T IS_CAT_HAS_X IS_CAT_X
# (section; the file, or a skill's SKILL.md; the rendered name; 1 when local;
# 1 when no later source overrides it; the earlier rows of its name it
# overrides, space-separated, a row of the same path among them when one
# directory is listed twice; 1 for a rule with `paths:`; whether `targets:` /
# `exclude_targets:` are set, and their ids, space-separated), IS_CAT_N, and
# IS_CAT_NEED_COMMITTED, 1 when rendering has to know which outputs Git
# tracks. With IS_SOURCE_FILES_MEMO=1 a second call replays the first.

# source_artifact_name_var <section> <entry> — IS_ART_NAME and IS_ART_LOCAL for
# one file (rules, agents) or skill directory (skills) name.
source_artifact_name_var() {
    local n="$2"
    IS_ART_LOCAL=0
    case "$1:$n" in
        skills:*.local|rules:*.local.md|agents:*.local.md) IS_ART_LOCAL=1 ;;
    esac
    n="${n#.}"
    [ "$1" = skills ] || n="${n%.md}"
    case "$n" in *.local) n="${n%.local}" ;; esac
    IS_ART_NAME="$n"
}

# shellcheck disable=SC2034  # IS_CAT_NEED_COMMITTED is read by engine/sync.sh
source_catalog_build() {
    local repo_root="$1" config_file="$2" lint="${3:-}" key section f entry dir name
    local seen=$'\n' errors="" i n=0 prev rest rows path scoped kind has_t t has_x x
    local -a files=()
    # Which sources the lint reads as agents, and which of the two tools whose
    # access keys it checks the project enables (source_frontmatter_scan).
    local IS_LINT_AGENT_FILES="" IS_LINT_TOOLS_ON="" tool
    key="$repo_root"$'\n'"$config_file"
    if [ "${IS_SOURCE_FILES_MEMO:-0}" = 1 ] && [ "${IS_CAT_KEY:-}" = "$key" ]; then
        return 0
    fi
    IS_CAT_KEY=""
    IS_CAT_SEC=(); IS_CAT_PATH=(); IS_CAT_NAME=(); IS_CAT_LOCAL=()
    IS_CAT_WIN=(); IS_CAT_HIDES=(); IS_CAT_SCOPED=()
    IS_CAT_HAS_T=(); IS_CAT_T=(); IS_CAT_HAS_X=(); IS_CAT_X=()
    IS_CAT_NEED_COMMITTED=0
    for section in rules agents skills; do
        read_source_artifact_files "$repo_root" "$config_file" "$section"
        for f in "${IS_SOURCE_FILES[@]+"${IS_SOURCE_FILES[@]}"}"; do
            if [ "$section" = skills ]; then
                dir="${f%/SKILL.md}"
                entry="${dir##*/}"
                dir="${dir%/*}"
                kind="skill"
            else
                entry="${f##*/}"
                dir="${f%/*}"
                kind="${section%s}"
                [ "$section" != agents ] || IS_LINT_AGENT_FILES+="$f"$'\n'
            fi
            source_artifact_name_var "$section" "$entry"
            name="$IS_ART_NAME"
            IS_CAT_SEC[n]="$section"
            IS_CAT_PATH[n]="$f"
            IS_CAT_NAME[n]="$name"
            IS_CAT_LOCAL[n]="$IS_ART_LOCAL"
            IS_CAT_WIN[n]=1
            IS_CAT_HIDES[n]=""
            IS_CAT_SCOPED[n]=0
            IS_CAT_HAS_T[n]=0; IS_CAT_T[n]=""; IS_CAT_HAS_X[n]=0; IS_CAT_X[n]=""
            [ "$IS_ART_LOCAL" = 0 ] || IS_CAT_NEED_COMMITTED=1
            case "$seen" in
                *$'\n'"$section/$name"$'\t'*)
                    rest="${seen##*$'\n'"$section/$name"$'\t'}"
                    prev="${rest%%$'\n'*}"
                    rest="${IS_CAT_PATH[prev]}"
                    [ "$section" != skills ] || rest="${rest%/SKILL.md}"
                    if [ "${IS_CAT_PATH[prev]}" = "$f" ]; then
                        # One directory listed twice: the same artifact.
                        IS_CAT_WIN[prev]=0
                        IS_CAT_HIDES[n]="${IS_CAT_HIDES[prev]}"
                    elif [ "${rest%/*}" = "$dir" ]; then
                        errors+="ERROR: ${IS_CAT_PATH[prev]#"$repo_root"/} and ${f#"$repo_root"/} are both the $kind '$name' in one directory — rename or remove one"$'\n'
                    elif [ "${IS_CAT_LOCAL[prev]}" != "$IS_ART_LOCAL" ]; then
                        errors+="ERROR: ${IS_CAT_PATH[prev]#"$repo_root"/} and ${f#"$repo_root"/} are both the $kind '$name', one local and one not — a local artifact cannot override or yield to a committed one; rename one"$'\n'
                    else
                        IS_CAT_WIN[prev]=0
                        IS_CAT_HIDES[n]="${IS_CAT_HIDES[prev]} $prev"
                    fi
                    ;;
            esac
            seen="$seen$section/$name"$'\t'"$n"$'\n'
            files+=("$f")
            n=$((n + 1))
        done
    done
    IS_CAT_N="$n"
    if [ -n "$errors" ]; then
        printf '%s' "$errors" >&2
        exit 1
    fi
    if [ -n "$lint" ]; then
        # The engine warms the targets cache first, so this starts no process.
        for tool in claude cursor; do
            target_enabled_var "$config_file" "$tool"
            [ "$IS_TGT_ENABLED" != 1 ] || IS_LINT_TOOLS_ON+=" $tool"
        done
    fi
    if [ "$n" -gt 0 ]; then
        # One pass reads what routing needs from every source's frontmatter
        # and, for the engine, lints it. Captured, not streamed: a short answer
        # must stop the run, not route the files it lost as always-on.
        rows="$(source_frontmatter_scan "${lint:+$repo_root}" "${files[@]}")" || {
            echo "ERROR: cannot read the frontmatter of the sources — refusing to render a partial list." >&2
            exit 1
        }
        i=0
        while IFS=$'\x1f' read -r path scoped has_t t has_x x; do
            [ "$i" -lt "$n" ] && [ "$path" = "${IS_CAT_PATH[i]}" ] || {
                echo "ERROR: cannot read the frontmatter of the sources — refusing to render a partial list." >&2
                exit 1
            }
            [ "${IS_CAT_SEC[i]}" != rules ] || [ "$scoped" = 0 ] || IS_CAT_SCOPED[i]=1
            IS_CAT_HAS_T[i]="$has_t"; IS_CAT_T[i]="$t"
            IS_CAT_HAS_X[i]="$has_x"; IS_CAT_X[i]="$x"
            case " $t $x " in *" committed "*) IS_CAT_NEED_COMMITTED=1 ;; esac
            i=$((i + 1))
        done <<< "$rows"
        if [ "$i" -ne "$n" ]; then
            echo "ERROR: cannot read the frontmatter of the sources — refusing to render a partial list." >&2
            exit 1
        fi
    fi
    [ "${IS_SOURCE_FILES_MEMO:-0}" != 1 ] || IS_CAT_KEY="$key"
}

# source_frontmatter_scan <lint-root> <file>... - one row per file in argument
# order, \x1f-separated: the path; its `paths:` line count, read with
# frontmatter_index's `paths#` semantics; then for `targets:` and for
# `exclude_targets:` whether it is set and its ids, space-separated. Both take
# the list syntax `paths:` takes — a block list or a flow list `[a, b]`, items
# optionally quoted — and a bare value is a one-item list. The first
# occurrence of a key wins, and a key with no value at all is not set
# (`targets: []` is: it is the empty list). With <lint-root>, the repository
# root, the same pass runs lint_frontmatter_files over every file and the
# layout-token check and the word budgets over the project's own (a file
# IS_LINT_AGENT_FILES does not name and that is no SKILL.md is measured as a
# rule); warnings go to stderr and name
# each source relative to that root. The lint reads the files listed in
# IS_LINT_AGENT_FILES (\n-separated) as agents, and IS_LINT_TOOLS_ON as the
# enabled ones of claude and cursor; source_catalog_build sets both.
source_frontmatter_scan() {
    local do_lint=0 root="$1" access tools_access="" deny_access="" ro_access=""
    [ -z "$root" ] || do_lint=1
    shift
    # The access values for which Claude Code and Cursor write their own
    # access keys, asked of the mappings themselves so a new value needs no
    # second list.
    for access in $IS_ACCESS_LEVELS; do
        map_access_to_claude_tools_var "$access"
        [ -z "$IS_CLAUDE_TOOLS" ] || tools_access+=" $access"
        map_access_to_claude_disallowed_var "$access"
        [ -z "$IS_CLAUDE_DISALLOWED" ] || deny_access+=" $access"
        map_access_to_cursor_readonly_var "$access"
        [ -z "$IS_CURSOR_READONLY" ] || ro_access+=" $access"
    done
    is_fin_awk_vars
    IS_LINT_ROOT="$root" IS_LINT_AGENTS="${IS_LINT_AGENT_FILES:-}" IS_LINT_TOOLS_ON="${IS_LINT_TOOLS_ON:-}" \
        IS_LINT_TOOLS_ACCESS="$tools_access" IS_LINT_WORD_BUDGETS="$IS_WORD_BUDGETS" \
        IS_LINT_DENY_ACCESS="$deny_access" IS_LINT_RO_ACCESS="$ro_access" IS_LINT_ACCESS_LEVELS="$IS_ACCESS_LEVELS" \
        awk -v levels="$IS_EFFORT_LEVELS" -v do_lint="$do_lint" "${IS_FIN_V[@]}" "$IS_AWK_LIB"'
        BEGIN { SX_US = sprintf("%c", 31) }
        function sx_items(s, k,   parts, m, j, v, q) {
            m = split(s, parts, ",")
            for (j = 1; j <= m; j++) {
                v = parts[j]
                gsub(/^[ \t]+|[ \t]+$/, "", v)
                q = substr(v, 1, 1)
                if (length(v) >= 2 && (q == "\"" || q == "\047") && substr(v, length(v), 1) == q)
                    v = substr(v, 2, length(v) - 2)
                if (v == "") continue
                sx_v[k] = (sx_v[k] == "") ? v : sx_v[k] " " v
                sx_n[k]++
            }
        }
        # The end of a block list: one without an item is a key with no value.
        function sx_close() {
            if (sx_mode == "block" && sx_n[sx_list] == 0) sx_has[sx_list] = 0
            sx_list = ""; sx_mode = ""
        }
        function sx_line(l,   c, k, v) {
            if (sx_mode == "flow") {
                c = index(l, "]")
                if (c) { sx_items(substr(l, 1, c - 1), sx_list); sx_list = ""; sx_mode = "" }
                else sx_items(l, sx_list)
                return
            }
            if (sx_mode == "block") {
                # An item may sit at the indent of its key, as fm_key_drop
                # reads it.
                if (l ~ /^[ \t]+-/ || l ~ /^-([ \t]|$)/) {
                    v = l
                    sub(/^[ \t]*-[ \t]*/, "", v)
                    sub(/[ \t]+#.*$/, "", v)
                    sx_items(v, sx_list)
                    return
                }
                if (l ~ /^[ \t]*$/ || l ~ /^[ \t]+#/) return
                sx_close()
            }
            c = index(l, ":")
            if (!c) return
            k = substr(l, 1, c - 1)
            if (k == "paths") { sx_paths++; return }
            if ((k != "targets" && k != "exclude_targets") || sx_seen[k]) return
            sx_seen[k] = 1; sx_has[k] = 1
            v = substr(l, c + 1)
            sub(/[ \t]+#.*$/, "", v)
            gsub(/^[ \t]+|[ \t]+$/, "", v)
            if (v == "") { sx_list = k; sx_mode = "block"; return }
            if (substr(v, 1, 1) == "[") {
                v = substr(v, 2)
                c = index(v, "]")
                if (c) sx_items(substr(v, 1, c - 1), k)
                else { sx_items(v, k); sx_list = k; sx_mode = "flow" }
                return
            }
            sx_items(v, k)
        }
        function sx_store() {
            if (sx_cur == "") return
            sx_close()
            SXR[sx_cur] = sx_cur SX_US sx_paths SX_US sx_has["targets"] SX_US sx_v["targets"] \
                SX_US sx_has["exclude_targets"] SX_US sx_v["exclude_targets"]
        }
        FNR == 1 {
            sx_store()
            sx_cur = FILENAME; sx_paths = 0; sx_fm = 0; sx_list = ""; sx_mode = ""
            sx_seen["targets"] = 0; sx_has["targets"] = 0; sx_v["targets"] = ""; sx_n["targets"] = 0
            sx_seen["exclude_targets"] = 0; sx_has["exclude_targets"] = 0
            sx_v["exclude_targets"] = ""; sx_n["exclude_targets"] = 0
        }
        {
            sx_l = $0
            sub(/\r$/, "", sx_l)
            if (FNR == 1) sx_fm = (sx_l == "---")
            else if (sx_fm == 1) {
                if (sx_l == "---") { sx_close(); sx_fm = 2 }
                else sx_line(sx_l)
            }
        }
        END {
            sx_store()
            for (sx_i = 1; sx_i < ARGC; sx_i++)
                print (ARGV[sx_i] in SXR) ? SXR[ARGV[sx_i]] : ARGV[sx_i] SX_US 0 SX_US 0 SX_US SX_US 0 SX_US
        }
        !do_lint { next }
    '"$_IS_AWK_LINT" "$@"
}

# The source catalog's committed check needs every enabled adapter's Git
# policy, which only the engine reads (sync.sh: IS_COMMIT_POLICY, one
# `adapter TAB kind TAB pattern` line per ignore and include record, and
# IS_COMMIT_POLICY_SET=1). It reads it only when IS_CAT_NEED_COMMITTED says a
# render depends on it, so a project without local artifacts never pays for
# the manifest read the Copilot contract makes (decision 0020).
#
# output_committed <adapter> <repo-relative path> — true when Git tracks that
# output: no `ignore` record of the adapter's contract covers it, or an
# `include` record takes it back. AGENTS.md always belongs here.
output_committed() {
    local adapter="$1" path="$2" a kind pat ignored=0 included=0
    [ "$adapter" != agents ] || return 0
    if [ "${IS_COMMIT_POLICY_SET:-0}" != 1 ]; then
        echo "ERROR: rendering a local artifact needs the Git policy of every enabled adapter; run it through the engine: intelligence sync" >&2
        exit 1
    fi
    while IFS=$'\t' read -r a kind pat; do
        [ "$a" = "$adapter" ] || continue
        case "$kind" in
            ignore) [ "$ignored" = 1 ] || ! policy_pattern_covers "$pat" "$path" || ignored=1 ;;
            include) [ "$included" = 1 ] || ! policy_pattern_covers "$pat" "$path" || included=1 ;;
        esac
    done <<< "$IS_COMMIT_POLICY"
    [ "$ignored" = 1 ] && [ "$included" = 0 ] && return 1
    return 0
}

# policy_pattern_covers <ignore-pattern> <path> — whether a contract's ignore
# or include pattern covers a repo-relative path or one of its parents: a
# trailing `/` names a directory, `*` and `?` match as Git's do inside one.
policy_pattern_covers() {
    local pat="${1#./}" path="$2"
    pat="${pat#/}"
    case "$pat" in
        */)
            pat="${pat%/}"
            case "$path" in "$pat"|"$pat"/*) return 0 ;; esac
            return 1
            ;;
    esac
    # shellcheck disable=SC2254  # the pattern is a glob on purpose
    case "$path" in
        $pat|$pat/*) return 0 ;;
    esac
    return 1
}

# _cat_member <index> <adapter> <repo-relative output path> — whether the
# catalog row renders into that adapter's output at that path: its targets
# name the adapter, or `committed` while Git tracks the path, or it has none;
# its exclusions name neither; and a local row never reaches a tracked path.
_cat_member() {
    local i="$1" a="$2" path="$3"
    if [ "${IS_CAT_HAS_T[i]}" = 1 ]; then
        case " ${IS_CAT_T[i]} " in
            *" $a "*) ;;
            *" committed "*) output_committed "$a" "$path" || return 1 ;;
            *) return 1 ;;
        esac
    fi
    if [ "${IS_CAT_HAS_X[i]}" = 1 ]; then
        case " ${IS_CAT_X[i]} " in *" $a "*) return 1 ;; esac
        case " ${IS_CAT_X[i]} " in
            *" committed "*) ! output_committed "$a" "$path" || return 1 ;;
        esac
    fi
    if [ "${IS_CAT_LOCAL[i]}" = 1 ]; then
        ! output_committed "$a" "$path" || return 1
    fi
    return 0
}

# _cat_routed <index> — the row selects its adapters: a local artifact, or one
# with `targets:` or `exclude_targets:`. Every other row renders everywhere,
# with no question asked.
_cat_routed() {
    [ "${IS_CAT_LOCAL[$1]}" = 1 ] || [ "${IS_CAT_HAS_T[$1]}" = 1 ] || [ "${IS_CAT_HAS_X[$1]}" = 1 ]
}

# source_artifacts_var <repo_root> <config> <section> <adapters> <output>
# — the artifacts of a section that render for one of <adapters> (space-
# separated ids) into <output>, a repo-relative path in which `{}` stands for
# the artifact's name (`.claude/rules/{}.md`, `.agents/skills/{}`). Fills, in
# catalog order — sources in manifest order, entries in byte order:
#   IS_SOURCE_FILES      the source file, or a skill's SKILL.md
#   IS_SOURCE_NAMES      the rendered name
#   IS_SOURCE_SCOPED     1 for a rule with `paths:`
#   IS_SOURCE_IN_AGENTS  1 when AGENTS.md carries the artifact too
#   IS_SOURCE_NAME_MAP   the name map finalize_copy_named and
#                        copy_skill_bundle_dirs_named take (a skill keyed by
#                        its directory)
source_artifacts_var() {
    local repo_root="$1" config_file="$2" section="$3" adapters="$4" output="$5"
    local i a pre post path member key ph='{}'
    source_catalog_build "$repo_root" "$config_file"
    IS_SOURCE_FILES=(); IS_SOURCE_NAMES=(); IS_SOURCE_SCOPED=(); IS_SOURCE_IN_AGENTS=()
    IS_SOURCE_NAME_MAP=$'\n'
    case "$output" in
        *"$ph"*) pre="${output%%"$ph"*}"; post="${output#*"$ph"}" ;;
        *) pre="$output"; post="" ;;
    esac
    for ((i = 0; i < IS_CAT_N; i++)); do
        [ "${IS_CAT_SEC[i]}" = "$section" ] && [ "${IS_CAT_WIN[i]}" = 1 ] || continue
        if _cat_routed "$i"; then
            case "$output" in *"$ph"*) path="$pre${IS_CAT_NAME[i]}$post" ;; *) path="$output" ;; esac
            member=0
            for a in $adapters; do
                if _cat_member "$i" "$a" "$path"; then member=1; break; fi
            done
            [ "$member" = 1 ] || continue
            # AGENTS.md is always committed, so its path decides nothing.
            if _cat_member "$i" agents AGENTS.md; then
                IS_SOURCE_IN_AGENTS+=(1)
            else
                IS_SOURCE_IN_AGENTS+=(0)
            fi
        else
            IS_SOURCE_IN_AGENTS+=(1)
        fi
        IS_SOURCE_FILES+=("${IS_CAT_PATH[i]}")
        IS_SOURCE_NAMES+=("${IS_CAT_NAME[i]}")
        IS_SOURCE_SCOPED+=("${IS_CAT_SCOPED[i]}")
        key="${IS_CAT_PATH[i]}"
        [ "$section" != skills ] || key="${key%/SKILL.md}"
        IS_SOURCE_NAME_MAP="$IS_SOURCE_NAME_MAP$key"$'\x1f'"${IS_CAT_NAME[i]}"$'\n'
    done
}

# The checks below run in the engine, after preflight read every enabled
# contract: IS_ENABLED_ADAPTERS and IS_AGENTS_READERS (the enabled adapters,
# and those that require `agents` and so read AGENTS.md), IS_OPEN_SKILLS_READERS
# and IS_ADAPTER_CLAIMS (every enabled adapter's owned and managed paths).

# source_catalog_check_ids <repo_root> <known adapter ids> — refuse a
# `targets:` or `exclude_targets:` id that is neither an adapter, built-in or
# the project's, nor `committed`. Every finding is printed before the refusal.
source_catalog_check_ids() {
    local repo_root="$1" known=" $2 committed " i id field ids bad=0
    local -a list=()
    for ((i = 0; i < IS_CAT_N; i++)); do
        [ "${IS_CAT_WIN[i]}" = 1 ] || continue
        for field in targets exclude_targets; do
            if [ "$field" = targets ]; then
                [ "${IS_CAT_HAS_T[i]}" = 1 ] || continue
                ids="${IS_CAT_T[i]}"
            else
                [ "${IS_CAT_HAS_X[i]}" = 1 ] || continue
                ids="${IS_CAT_X[i]}"
            fi
            read -r -a list <<< "$ids"
            for id in "${list[@]+"${list[@]}"}"; do
                case "$known" in *" $id "*) continue ;; esac
                echo "ERROR: ${IS_CAT_PATH[i]#"$repo_root"/}: $field names '$id', which is no adapter — use one of: ${2// /, }, or the group committed" >&2
                bad=1
            done
        done
    done
    return "$bad"
}

# _adapter_paths_var <adapter> — IS_AP_PATHS, the adapter's owned and managed
# paths as preflight registered them.
_adapter_paths_var() {
    local a kind p
    IS_AP_PATHS=()
    while IFS=$'\t' read -r a kind p; do
        if [ "$a" = "$1" ] && [ -n "$p" ]; then IS_AP_PATHS+=("$p"); fi
    done <<< "${IS_ADAPTER_CLAIMS:-}"
}

# _cat_adapter_member <index> <adapter> — the row renders into any output of
# the adapter: its set of adapters, read per path.
_cat_adapter_member() {
    local p
    _adapter_paths_var "$2"
    for p in "${IS_AP_PATHS[@]+"${IS_AP_PATHS[@]}"}"; do
        if _cat_member "$1" "$2" "$p"; then return 0; fi
    done
    return 1
}

# source_catalog_check_local <repo_root> — refuse a local artifact whose
# targets name a committed output: `committed` itself, `agents`, or an enabled
# adapter all of whose paths Git tracks. The source exists in no other clone
# and not in CI, which render that output without it.
source_catalog_check_local() {
    local repo_root="$1" i id p tracked bad=0
    local -a list=()
    for ((i = 0; i < IS_CAT_N; i++)); do
        [ "${IS_CAT_WIN[i]}" = 1 ] && [ "${IS_CAT_LOCAL[i]}" = 1 ] && [ "${IS_CAT_HAS_T[i]}" = 1 ] || continue
        read -r -a list <<< "${IS_CAT_T[i]}"
        for id in "${list[@]+"${list[@]}"}"; do
            tracked=0
            case "$id" in
                committed|agents) tracked=1 ;;
                *)
                    case " ${IS_ENABLED_ADAPTERS:-} " in *" $id "*) ;; *) continue ;; esac
                    _adapter_paths_var "$id"
                    [ "${#IS_AP_PATHS[@]}" -gt 0 ] || continue
                    tracked=1
                    for p in "${IS_AP_PATHS[@]}"; do
                        if ! output_committed "$id" "$p"; then tracked=0; break; fi
                    done
                    ;;
            esac
            [ "$tracked" = 1 ] || continue
            echo "ERROR: ${IS_CAT_PATH[i]#"$repo_root"/} is local, but its targets name $id, whose output Git tracks — a local artifact exists in no other clone, so it renders only into ignored output" >&2
            bad=1
        done
    done
    return "$bad"
}

# builtin_has_channel <adapter> <always|scoped|agent|skill> — whether a built-in
# adapter has a channel of its own for that kind of artifact, AGENTS.md aside.
# A project adapter's channels are its own business: it has one.
builtin_has_channel() {
    case "$1:$2" in
        opencode:always|opencode:scoped) return 1 ;;
    esac
    return 0
}

# source_catalog_warn <repo_root> — the WARNING: lines for an artifact that
# selects its adapters (decision 0021): a shared path — AGENTS.md, or
# .agents/skills/ — that delivers it to an enabled adapter outside its set, and
# an adapter in its set that no channel reaches. An artifact with neither field
# nor a `.local` name keeps the routing every sync had, and no new warning.
source_catalog_warn() {
    local repo_root="$1" i a rel kind in_agents outside unreach landed what
    for ((i = 0; i < IS_CAT_N; i++)); do
        [ "${IS_CAT_WIN[i]}" = 1 ] || continue
        _cat_routed "$i" || continue
        rel="${IS_CAT_PATH[i]#"$repo_root"/}"
        case "${IS_CAT_SEC[i]}" in
            rules) kind=always; [ "${IS_CAT_SCOPED[i]}" = 0 ] || kind=scoped ;;
            agents) kind=agent ;;
            *) kind=skill; rel="${rel%/SKILL.md}/" ;;
        esac
        in_agents=0
        case " ${IS_ENABLED_ADAPTERS:-} " in
            *" agents "*) if _cat_member "$i" agents AGENTS.md; then in_agents=1; fi ;;
        esac
        if [ "$in_agents" = 1 ]; then
            outside=""
            for a in ${IS_AGENTS_READERS:-}; do
                _cat_adapter_member "$i" "$a" || outside="$outside${outside:+, }$a"
            done
            if [ -n "$outside" ]; then
                echo "WARNING: $rel still reaches $outside through AGENTS.md, which they read, although its targets leave them out" >&2
            fi
        fi
        if [ "$kind" = skill ]; then
            landed=0
            outside=""
            for a in ${IS_OPEN_SKILLS_READERS:-}; do
                if _cat_member "$i" "$a" ".agents/skills/${IS_CAT_NAME[i]}"; then
                    landed=1
                else
                    outside="$outside${outside:+, }$a"
                fi
            done
            if [ "$landed" = 1 ] && [ -n "$outside" ]; then
                echo "WARNING: $rel still reaches $outside through .agents/skills/, which they read too, although its targets leave them out" >&2
            fi
        fi
        unreach=""
        for a in ${IS_ENABLED_ADAPTERS:-}; do
            [ "$a" != agents ] || continue
            _cat_adapter_member "$i" "$a" || continue
            if [ "$in_agents" = 1 ]; then
                case " ${IS_AGENTS_READERS:-} " in *" $a "*) continue ;; esac
            fi
            builtin_has_channel "$a" "$kind" || unreach="$unreach${unreach:+, }$a"
        done
        if [ -n "$unreach" ]; then
            what="an always-on rule"
            [ "$kind" != scoped ] || what="a scoped rule"
            echo "WARNING: $rel cannot reach $unreach: no channel there carries $what outside AGENTS.md" >&2
        fi
    done
}

# output_rel_var <repo_root> <absolute output path> — IS_OUTPUT_REL, the
# output's repo-relative path spelled as contracts and source_artifacts_var
# spell it.
# shellcheck disable=SC2034  # IS_OUTPUT_REL is the return channel read by adapters
output_rel_var() {
    normalize_path_var "$2"
    IS_OUTPUT_REL="${IS_NORM_PATH#"$1"/}"
}

# source_catalog_winners_var <repo_root> <config> <section> — every artifact of
# a section that renders anywhere, whatever its outputs: IS_SOURCE_FILES and
# IS_SOURCE_SCOPED, for the adapter-agnostic context report.
source_catalog_winners_var() {
    local i
    source_catalog_build "$1" "$2"
    IS_SOURCE_FILES=(); IS_SOURCE_SCOPED=()
    for ((i = 0; i < IS_CAT_N; i++)); do
        [ "${IS_CAT_SEC[i]}" = "$3" ] && [ "${IS_CAT_WIN[i]}" = 1 ] || continue
        IS_SOURCE_FILES+=("${IS_CAT_PATH[i]}")
        IS_SOURCE_SCOPED+=("${IS_CAT_SCOPED[i]}")
    done
}

# source_catalog_overrides_var <repo_root> <config> — every package artifact
# that never renders because a later source, the project or another package,
# has one of the same name (decision 0021): a change its package ships there
# never reaches the project. Only a hidden copy in the package store counts; a
# project directory overriding another is the project's own arrangement.
# IS_CAT_OVERRIDE_N counts the hidden store copies, and IS_CAT_OVERRIDES
# holds one line per name, \x1f-separated: the kind (rule, agent, skill), the
# name, the repository-relative path that renders, then every store path it
# hides, earliest source first. Paths are read without a leading `./`, however
# `sources:` spells them. A skill is named by its directory. One directory
# listed twice hides nothing. Sync counts them; `status --check` names them.
# Fail-closed like the catalog it reads.
# shellcheck disable=SC2034  # both are the return channel engine/sync.sh reads
source_catalog_overrides_var() {
    local i j n row hid path seen
    source_catalog_build "$1" "$2"
    IS_CAT_OVERRIDES="" IS_CAT_OVERRIDE_N=0
    for ((i = 0; i < IS_CAT_N; i++)); do
        [ "${IS_CAT_WIN[i]}" = 1 ] && [ -n "${IS_CAT_HIDES[i]}" ] || continue
        seen=$'\n'"${IS_CAT_PATH[i]}"$'\n'
        hid="" n=0
        for j in ${IS_CAT_HIDES[i]}; do
            case "$seen" in *$'\n'"${IS_CAT_PATH[j]}"$'\n'*) continue ;; esac
            seen="$seen${IS_CAT_PATH[j]}"$'\n'
            path="${IS_CAT_PATH[j]#"$1"/}"
            while [ "${path#./}" != "$path" ]; do path="${path#./}"; done
            case "$path" in .intelligence/packages/*) ;; *) continue ;; esac
            [ "${IS_CAT_SEC[j]}" != skills ] || path="${path%/SKILL.md}"
            hid="$hid"$'\x1f'"$path"
            n=$((n + 1))
        done
        [ -n "$hid" ] || continue
        path="${IS_CAT_PATH[i]#"$1"/}"
        while [ "${path#./}" != "$path" ]; do path="${path#./}"; done
        [ "${IS_CAT_SEC[i]}" != skills ] || path="${path%/SKILL.md}"
        row="${IS_CAT_SEC[i]%s}"$'\x1f'"${IS_CAT_NAME[i]}"$'\x1f'"$path$hid"
        IS_CAT_OVERRIDES="$IS_CAT_OVERRIDES$row"$'\n'
        IS_CAT_OVERRIDE_N=$((IS_CAT_OVERRIDE_N + n))
    done
}

# source_catalog_overrides <repo_root> <config> — IS_CAT_OVERRIDES printed,
# for a caller that must survive the catalog refusing: run it in a subshell.
source_catalog_overrides() {
    source_catalog_overrides_var "$1" "$2"
    printf '%s' "$IS_CAT_OVERRIDES"
}

# Apply the agents adapter's lexical output rule without consulting filesystem
# state. An omitted output is the target's default (target_default_output_var).
agents_output_path_var() {
    local output="${1:-}"
    if [ -z "$output" ]; then
        target_default_output_var agents
        output="$IS_TGT_DEFAULT_OUTPUT"
    fi
    if [[ "$output" == */ ]] || [[ "$output" != *.md ]]; then
        output="${output%/}/AGENTS.md"
    fi
    IS_AGENTS_OUTPUT_PATH="$output"
}

agents_output_path() {
    agents_output_path_var "$@"
    printf '%s\n' "$IS_AGENTS_OUTPUT_PATH"
}

# Report source prompt pressure independently of adapter formats. "Always-on"
# means rules without paths; "custom" means scoped rules, agent prompts and
# skill entry points. Supporting skill assets are excluded because tools load
# them only when a skill explicitly reads them. When the shared agents target
# exists, also report its rendered size; policy for any tool-specific limit
# stays in that tool's adapter.
# count_matching_files <dir> <name-glob> [<dir> <name-glob>]... — fill
# IS_FILE_COUNTS with one count per pair, what `find <dir> -name <glob> | wc -l`
# reports for each, from a single find. The directories must be siblings, not
# nested in one another; a missing one fails the call, as find would.
count_matching_files() {
    local -a dirs=() globs=() expr=()
    local listing path base i n
    while [ "$#" -ge 2 ]; do
        dirs+=("$1")
        globs+=("$2")
        shift 2
    done
    n=${#dirs[@]}
    IS_FILE_COUNTS=()
    for ((i = 0; i < n; i++)); do
        IS_FILE_COUNTS[i]=0
        [ "$i" -eq 0 ] || expr+=(-o)
        expr+=(-name "${globs[i]}")
    done
    [ "$n" -gt 0 ] || return 0
    listing="$(find "${dirs[@]}" \( "${expr[@]}" \) -print 2>/dev/null)" || return 1
    [ -n "$listing" ] || return 0
    while IFS= read -r path; do
        base="${path##*/}"
        for ((i = 0; i < n; i++)); do
            case "$path" in
                "${dirs[i]}"|"${dirs[i]}"/*) ;;
                *) continue ;;
            esac
            # shellcheck disable=SC2254  # the glob is the pattern being matched
            case "$base" in
                ${globs[i]}) IS_FILE_COUNTS[i]=$((IS_FILE_COUNTS[i] + 1)) ;;
            esac
        done
    done <<< "$listing"
}

context_files_bytes() {
    if [ "$#" -eq 0 ]; then
        echo 0
        return 0
    fi
    LC_ALL=C wc -c "$@" | awk 'END { print $1 + 0 }'
}

report_context_source_sizes() {
    local repo_root="$1"
    local config_file="$2"
    local i
    local -a always_on_rules=() scoped_rules=() agent_files=() skill_files=()

    # What renders anywhere: an artifact a later source overrides is no context.
    source_catalog_winners_var "$repo_root" "$config_file" "rules"
    for ((i = 0; i < ${#IS_SOURCE_FILES[@]}; i++)); do
        if [ "${IS_SOURCE_SCOPED[i]}" = 0 ]; then
            always_on_rules+=("${IS_SOURCE_FILES[i]}")
        else
            scoped_rules+=("${IS_SOURCE_FILES[i]}")
        fi
    done

    source_catalog_winners_var "$repo_root" "$config_file" "agents"
    [ "${#IS_SOURCE_FILES[@]}" -eq 0 ] || agent_files=("${IS_SOURCE_FILES[@]}")

    source_catalog_winners_var "$repo_root" "$config_file" "skills"
    [ "${#IS_SOURCE_FILES[@]}" -eq 0 ] || skill_files=("${IS_SOURCE_FILES[@]}")

    local always_bytes=0 custom_bytes=0 agents_output agents_bytes=0 agents_status="disabled"
    local always_n custom_n listing size rest idx=0
    local -a measured=()
    always_n=${#always_on_rules[@]}
    custom_n=$(( ${#scoped_rules[@]} + ${#agent_files[@]} + ${#skill_files[@]} ))
    measured=(
        "${always_on_rules[@]+"${always_on_rules[@]}"}"
        "${scoped_rules[@]+"${scoped_rules[@]}"}"
        "${agent_files[@]+"${agent_files[@]}"}"
        "${skill_files[@]+"${skill_files[@]}"}")
    target_enabled_var "$config_file" "agents"
    if [ "$IS_TGT_ENABLED" = "1" ]; then
        agents_status="not-generated"
        target_output_var "$config_file" "agents"
        agents_output_path_var "$IS_TGT_OUTPUT"
        agents_output="$IS_AGENTS_OUTPUT_PATH"
        if [ -f "$repo_root/$agents_output" ]; then
            measured+=("$repo_root/$agents_output")
            agents_status="generated"
        fi
    fi
    # One wc for every group: its per-file lines come back in argument order,
    # and each group's sum is what a separate `wc` total would have reported.
    if [ "${#measured[@]}" -gt 0 ]; then
        listing="$(LC_ALL=C wc -c "${measured[@]}")"
        while read -r size rest; do
            [ "$idx" -lt "${#measured[@]}" ] || break
            if [ "$idx" -lt "$always_n" ]; then
                always_bytes=$((always_bytes + size))
            elif [ "$idx" -lt $((always_n + custom_n)) ]; then
                custom_bytes=$((custom_bytes + size))
            else
                agents_bytes=$((agents_bytes + size))
            fi
            idx=$((idx + 1))
        done <<< "$listing"
    fi

    printf 'CONTEXT: always-on=%s bytes (%s rules); custom=%s bytes (%s scoped rules, %s agents, %s skills); agents-md=%s bytes; agents-md-status=%s\n' \
        "$always_bytes" "${#always_on_rules[@]}" "$custom_bytes" \
        "${#scoped_rules[@]}" "${#agent_files[@]}" "${#skill_files[@]}" \
        "$agents_bytes" "$agents_status"
}

# --- Config Parsing ---

# --- Package references in sources -------------------------------------------
# A `sources:` entry names a directory inside an installed package in one of
# three spellings (decision 0019):
#
#   .intelligence/packages/@scope/name/<dir>  the store path: an ordinary
#                                             repository path, as the CLI writes it
#   @scope/name/<dir>                         by full name: a reference only while
#                                             `packages:` declares @scope/name,
#                                             otherwise an ordinary path as before
#   <alias>:<dir>                             by the alias that package's
#                                             `packages:` entry declares
#
# A reference renders exactly as the store path it stands for. The list parser
# below expands it inside the awk pass that already reads the manifest; that
# pass is the one point every reader goes through — adapters, the engine's own
# loops and the CLI — so expansion costs no process, and the CLI sees exactly
# what the engine renders (decision 0009). A reference that resolves to nothing
# is left out of the list, so no reader can render it as a path: `sync` names it
# in a WARNING: line and `status --check` reports it.
#
# An alias is two or more of A-Z a-z 0-9 . _ - and starts with a letter or digit:
# no `/`, `:` or `@`, no whitespace or quotes, and never one letter that reads
# like a drive. It is a lookup key, never part of a path. <dir> is one or more
# `/`-separated segments, none of them empty, `.` or `..`, without a backslash,
# so a reference never leaves its package.
#
# These functions are the only definition. The CLI's editors (lib/manifest.sh),
# `source`, `package alias` and `status --check` load this same string:
#
#   pkr_collect(line)   feed every manifest line; records the names `packages:`
#                       declares and the alias each one states
#   pkr_parse(entry)    classify one entry: path, ok, unknown (an alias no
#                       package declares), ambiguous (an alias several declare)
#                       or invalid (a reference whose <dir> is malformed); sets
#                       PKR_NAME, PKR_DIR, PKR_ALIAS and, when ambiguous,
#                       PKR_HOLDERS
#   pkr_expand(entry)   the directory the entry renders as, "" when it renders
#                       nothing; leaves the state in PKR_STATE
#   pkr_alias_ok(a)     whether <a> is a well-formed alias
IS_PKG_REF_AWK='
    function pkr_seg_ok(s) { return s != "" && s != "." && s != ".." }
    # The CLI refuses any other package name (assert_valid_pkg_name): a name
    # becomes a store path, so one that is not a plain @scope/name is never
    # declared.
    function pkr_name_ok(name,   p) {
        if (name !~ /^@[@A-Za-z0-9._-]*\/[@A-Za-z0-9._-]*$/) return 0
        p = index(name, "/")
        return pkr_seg_ok(substr(name, 2, p - 2)) && pkr_seg_ok(substr(name, p + 1))
    }
    # Enumerated, not a range: a range follows the locale in some awks.
    function pkr_alias_ok(a,   i, c) {
        if (length(a) < 2) return 0
        for (i = 1; i <= length(a); i++) {
            c = substr(a, i, 1)
            if (index("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789", c)) continue
            if (i > 1 && index("._-", c)) continue
            return 0
        }
        return 1
    }
    function pkr_dir_ok(dir,   n, i, seg) {
        if (dir == "" || index(dir, "\\")) return 0
        n = split(dir, seg, "/")
        for (i = 1; i <= n; i++) if (!pkr_seg_ok(seg[i])) return 0
        return 1
    }
    # The quoted keys of the top-level packages: block and their alias fields,
    # read the way lib/qmap.awk reads what the CLI writes: a duplicated key is
    # one package, and the first alias a package states is the one it has.
    function pkr_collect(line,   s, q, v) {
        if (line ~ /^packages:[ \t]*$/) { pkr_in = 1; pkr_cur = ""; return }
        if (!pkr_in || line ~ /^[ \t]*(#.*)?$/) return
        if (line ~ /^[^ \t]/) { pkr_in = 0; pkr_cur = ""; return }
        if (substr(line, 1, 3) == "  \"") {
            pkr_cur = ""
            s = substr(line, 4)
            q = index(s, "\"")
            if (q < 2) return
            v = substr(s, 1, q - 1)
            if (!pkr_name_ok(v)) return
            if (!(v in pkr_seen)) { pkr_seen[v] = 1; PKR_NAMES[++PKR_N] = v }
            pkr_cur = v
            return
        }
        if (substr(line, 1, 4) != "    ") { pkr_cur = ""; return }
        if (pkr_cur == "" || (pkr_cur in PKR_ALIAS_RAW) || substr(line, 5, 6) != "alias:") return
        v = substr(line, 11)
        sub(/^[ \t]+/, "", v)
        if (substr(v, 1, 1) == "\"") {
            v = substr(v, 2)
            q = index(v, "\"")
            if (q == 0) return
            v = substr(v, 1, q - 1)
        } else {
            sub(/[ \t]+#.*$/, "", v)
            sub(/[ \t]+$/, "", v)
        }
        PKR_ALIAS_RAW[pkr_cur] = v
        if (!pkr_alias_ok(v)) return
        # Test membership before the assignment: mawk creates pkr_holders[v] on the
        # left before it evaluates `v in pkr_holders` on the right.
        if (v in pkr_holders) pkr_holders[v] = pkr_holders[v] ", " pkr_cur
        else pkr_holders[v] = pkr_cur
        pkr_count[v]++
        pkr_alias[v] = pkr_cur
    }
    function pkr_parse(entry,   c, p, i, rest, name) {
        PKR_NAME = ""; PKR_DIR = ""; PKR_ALIAS = ""; PKR_HOLDERS = ""
        if (substr(entry, 1, 1) == "@") {
            p = index(entry, "/")
            if (p == 0) return "path"
            rest = substr(entry, p + 1)
            i = index(rest, "/")
            name = i ? substr(entry, 1, p + i - 1) : entry
            if (!(name in pkr_seen)) return "path"
            PKR_NAME = name
            PKR_DIR = i ? substr(rest, i + 1) : ""
            return pkr_dir_ok(PKR_DIR) ? "ok" : "invalid"
        }
        c = index(entry, ":")
        if (c == 0 || !pkr_alias_ok(substr(entry, 1, c - 1))) return "path"
        PKR_ALIAS = substr(entry, 1, c - 1)
        PKR_DIR = substr(entry, c + 1)
        if (!pkr_dir_ok(PKR_DIR)) return "invalid"
        if (!(PKR_ALIAS in pkr_count)) return "unknown"
        if (pkr_count[PKR_ALIAS] > 1) { PKR_HOLDERS = pkr_holders[PKR_ALIAS]; return "ambiguous" }
        PKR_NAME = pkr_alias[PKR_ALIAS]
        return "ok"
    }
    function pkr_expand(entry) {
        PKR_STATE = pkr_parse(entry)
        if (PKR_STATE == "path") return entry
        if (PKR_STATE == "ok") return ".intelligence/packages/" PKR_NAME "/" PKR_DIR
        return ""
    }
'

# The value of one block-sequence item in the manifest — the only reading of a
# list entry. Every list reader below and the CLI's `sources:` editors
# (lib/manifest.sh) load this string, so an entry the engine renders and the
# entry an editor compares are the same text (decision 0009, point 7).
#
#   yaml_item(text)   <text> is what follows the item's `-`. Returns the value:
#                     whitespace around it and a trailing `# comment` dropped,
#                     then every quote removed, as the readers always did. A
#                     comment starts at a `#` that follows whitespace outside
#                     quotes; inside a quoted scalar a `#` is part of the value,
#                     and so is one with no whitespace before it (`a#b`).
IS_YAML_ITEM_AWK='
    function yaml_item(s,   q, e, rest) {
        sub(/^[ \t]+/, "", s)
        q = substr(s, 1, 1)
        rest = s
        s = ""
        if (q == "\"" || q == "\047") {
            e = index(substr(rest, 2), q)
            if (e == 0) { s = rest; rest = "" }
            else { s = substr(rest, 1, e + 1); rest = substr(rest, e + 2) }
        }
        if (s == "" && substr(rest, 1, 1) == "#") rest = ""
        else if (match(rest, /[ \t]#/)) rest = substr(rest, 1, RSTART - 1)
        s = s rest
        sub(/[ \t]+$/, "", s)
        gsub(/["\047]/, "", s)
        return s
    }
'

# The manifest list reader. `mode` selects what it prints for each entry:
#   expand    the entry as the engine renders it: a reference becomes its store
#             path, one that resolves to nothing is left out
#   raw       the entry as written — what an editor compares and rewrites
#   classify  raw, pkr_parse state, expansion, alias and the packages sharing
#             it, separated by \037 — what `status --check` and `source` judge
# Only rules, agents and skills hold sources; every other list reads raw.
# Entries are held until the end of the file because `packages:` may follow
# `sources:`.
IS_YAML_LIST_AWK='
    { sub(/\r$/, ""); pkr_collect($0) }
    /^[a-z]/ { current_section = ""; depth = 0 }
    /^  [a-z]/ { current_section = ""; depth = 0 }
    $0 ~ "^" section ":" { current_section = section; depth = 0; next }
    $0 ~ "^  " section ":" { current_section = section; depth = 2; next }
    current_section == section && depth == 0 && /^  - / {
        vals[++nv] = yaml_item(substr($0, 5))
    }
    current_section == section && depth == 2 && /^    - / {
        vals[++nv] = yaml_item(substr($0, 7))
    }
    END {
        sources = section == "rules" || section == "agents" || section == "skills"
        n = nv + 0
        for (i = 1; i <= n; i++) {
            val = vals[i]
            if (!sources || mode == "raw") { print val; continue }
            dir = pkr_expand(val)
            if (mode == "classify") print val "\037" PKR_STATE "\037" dir "\037" PKR_ALIAS "\037" PKR_HOLDERS
            else if (PKR_STATE == "path" || PKR_STATE == "ok") print dir
        }
    }
'

# Read a simple list from config.yaml
# Format: key:\n  - "value1"\n  - "value2"
# Usage: while IFS= read -r src; do ...; done < <(read_yaml_list "intelligence.yaml" "rules")
#
# A source list arrives with its package references expanded to store paths —
# the spelling every renderer resolves as $REPO_ROOT/<entry> — and without the
# ones that resolve to nothing. Editors that rewrite the manifest read it with
# read_yaml_list_raw instead.
#
# Consults the load_yaml_list cache first: sync reads the same sections from
# the same manifest dozens of times, and each awk spawn costs tens of
# milliseconds on Windows. The cache is only ever populated by
# load_yaml_list and load_yaml_lists. The engine never mutates its manifest;
# CLI writers invalidate it through qmap_memo_reset; load_yaml_lists and the
# project preloader also populate it.
read_yaml_list() {
    local file="$1"
    local section="$2"
    case "$section" in
        rules|agents|skills|ignore|submodules)
            # Indirect expansion, not eval: the section name is allowlisted
            # above, but keeping manifest-derived values out of any evaluated
            # string is the safer shape.
            local file_var="IS_YL_${section}_FILE" val_var="IS_YL_${section}_VAL"
            local cached_file="${!file_var:-}" cached_val
            if [ -n "$cached_file" ] && [ "$cached_file" = "$file" ]; then
                cached_val="${!val_var:-}"
                [ -n "$cached_val" ] && printf '%s\n' "$cached_val"
                return 0
            fi
            ;;
    esac
    awk -v section="$section" -v mode=expand "$IS_PKG_REF_AWK$IS_YAML_ITEM_AWK$IS_YAML_LIST_AWK" "$file"
}

# read_yaml_list_raw <file> <section> — the entries exactly as written,
# references included and never cached. The CLI's sources editors compare and
# rewrite these, so an entry is matched as the user spelled it.
read_yaml_list_raw() {
    awk -v section="$2" -v mode=raw "$IS_PKG_REF_AWK$IS_YAML_ITEM_AWK$IS_YAML_LIST_AWK" "$1"
}

# read_source_entries <file> <section> — one \037-separated line per entry: as
# written, its pkr_parse state (path, ok, unknown, ambiguous or invalid), the
# directory it renders as ("" for none), the alias it names and, when several
# packages declare that alias, their names. One pass of the parser the engine
# renders through, so a verdict can never disagree with the render.
read_source_entries() {
    awk -v section="$2" -v mode=classify "$IS_PKG_REF_AWK$IS_YAML_ITEM_AWK$IS_YAML_LIST_AWK" "$1"
}

# read_package_aliases <file> — one \037-separated line per declared package that
# states an alias: its name, the alias, and ok, ambiguous (another package states
# it too) or invalid (not a well-formed alias, so it resolves nothing). An
# invalid alias is manifest input that may hold anything, so its field is empty.
read_package_aliases() {
    [ -f "$1" ] || return 0
    awk "$IS_PKG_REF_AWK"'
        { sub(/\r$/, ""); pkr_collect($0) }
        END {
            for (i = 1; i <= PKR_N; i++) {
                name = PKR_NAMES[i]
                if (!(name in PKR_ALIAS_RAW)) continue
                a = PKR_ALIAS_RAW[name]
                if (!pkr_alias_ok(a)) { print name "\037\037invalid"; continue }
                print name "\037" a "\037" (pkr_count[a] > 1 ? "ambiguous" : "ok")
            }
        }
    ' "$1"
}

# What pkr_alias_ok accepts, in the words every message that refuses an alias
# uses.
# shellcheck disable=SC2034
IS_PKG_ALIAS_RULE="two or more of A-Z a-z 0-9 . _ -, starting with a letter or digit"

# pkg_alias_valid <alias> — true when <alias> is well formed (pkr_alias_ok). The
# value travels through the environment: `awk -v` would interpret backslashes.
pkg_alias_valid() {
    IS_PKR_CANDIDATE="$1" awk "$IS_PKG_REF_AWK"'BEGIN { exit !pkr_alias_ok(ENVIRON["IS_PKR_CANDIDATE"]) }'
}

# source_reference_problem_var <state> <alias> <holders> — set IS_SOURCE_PROBLEM
# to why a reference in that state renders nothing, "" for path and ok. The one
# wording of `sync`'s WARNING: line and of `status --check`.
# shellcheck disable=SC2034
source_reference_problem_var() {
    case "$1" in
        unknown) IS_SOURCE_PROBLEM="names alias '$2', which no package in packages: declares" ;;
        ambiguous) IS_SOURCE_PROBLEM="names alias '$2', which several packages declare ($3) — an alias names one package" ;;
        invalid) IS_SOURCE_PROBLEM="names no directory inside its package — the part after the package must be one or more '/'-separated segments, none empty, '.' or '..'" ;;
        *) IS_SOURCE_PROBLEM="" ;;
    esac
}

# load_yaml_list <file> <section> — fill the global IS_YAML_LIST with the
# section's entries (newline-separated) and cache the result for
# read_yaml_list and later load_yaml_list calls. Lets in-process loops
# iterate a section without forking; the engine warms the cache once per run.
# Only sections whose names are identifier-safe are cached.
load_yaml_list() {
    local file="$1" section="$2"
    case "$section" in
        rules|agents|skills|ignore|submodules)
            # Indirect reads and printf -v writes, not eval — see the note in
            # read_yaml_list.
            local file_var="IS_YL_${section}_FILE" val_var="IS_YL_${section}_VAL"
            local cached_file="${!file_var:-}"
            if [ -n "$cached_file" ] && [ "$cached_file" = "$file" ]; then
                IS_YAML_LIST="${!val_var:-}"
                return 0
            fi
            IS_YAML_LIST="$(read_yaml_list "$file" "$section")"
            printf -v "$file_var" '%s' "$file"
            printf -v "$val_var" '%s' "$IS_YAML_LIST"
            ;;
        *)
            IS_YAML_LIST="$(read_yaml_list "$file" "$section")"
            ;;
    esac
}

# The manifest readers below share their awk programs, so the combined pass in
# load_manifest_view reads each shape exactly as its single-purpose reader does.
# Rule order matters when they are joined: the targets program ends its rules
# with `next`, so it runs last and never hides a line from the others.
#
# The lists program carries the package-reference parser with it: it sees every
# line, so `packages:` is collected wherever it stands, and each source list is
# expanded exactly as read_yaml_list expands it. A reference that resolves to
# nothing comes out as a `!` row, which _yaml_lists_store keeps in
# IS_YL_UNRESOLVED.
_IS_AWK_LISTS="$IS_PKG_REF_AWK$IS_YAML_ITEM_AWK"'
        BEGIN { n = split(sections, want, " ") }
        { sub(/\r$/, ""); pkr_collect($0) }
        {
            for (k = 1; k <= n; k++) {
                s = want[k]
                if ($0 ~ /^[a-z]/) { cur[k] = ""; dep[k] = 0 }
                if ($0 ~ /^  [a-z]/) { cur[k] = ""; dep[k] = 0 }
                if ($0 ~ "^" s ":") { cur[k] = s; dep[k] = 0; continue }
                if ($0 ~ "^  " s ":") { cur[k] = s; dep[k] = 2; continue }
                if (cur[k] == s && dep[k] == 0 && /^  - /) {
                    got_s[++ng] = s
                    got_v[ng] = yaml_item(substr($0, 5))
                }
                if (cur[k] == s && dep[k] == 2 && /^    - /) {
                    got_s[++ng] = s
                    got_v[ng] = yaml_item(substr($0, 7))
                }
            }
        }
        END {
            m = ng + 0
            for (i = 1; i <= m; i++) {
                s = got_s[i]
                val = got_v[i]
                if (s != "rules" && s != "agents" && s != "skills") { print s "\037" val; continue }
                dir = pkr_expand(val)
                if (PKR_STATE == "path" || PKR_STATE == "ok") print s "\037" dir
                else print "!\037" s "\037" val "\037" PKR_STATE "\037" dir "\037" PKR_ALIAS "\037" PKR_HOLDERS
            }
        }
'

# get_yaml_field: the first `  fkey:` inside the first `fsection:` block. A
# top-level key closes the block; ftag prefixes the printed value.
_IS_AWK_FIELD='
        { sub(/\r$/, "") }
        !fdone {
            if ($0 ~ "^" fsection ":") fin = 1
            else if (fin && /^[a-zA-Z]/) fdone = 1
            else if (fin && $0 ~ "^  " fkey ":") {
                fval = $0
                sub(/.*:[[:space:]]*["\047]?/, "", fval)
                sub(/["\047]?[[:space:]]*$/, "", fval)
                ffound = 1
                fdone = 1
            }
        }
        END { if (ffound) print ftag fval }
'

# load_targets_cache: one `name<TAB>enabled<TAB>output` row per target, each
# prefixed with ttag.
_IS_AWK_TARGETS='
        function flush_target(at_sibling) {
            if (name == "") return
            if (enabled == "" && at_sibling) enabled = 0
            printf "%s%s\t%s\t%s\n", ttag, name, enabled, output
            name = ""
        }
        { sub(/\r$/, "") }
        /^targets:[[:space:]]*$/ { in_targets = 1; next }
        /^[a-zA-Z]/ {
            if (in_targets) flush_target(0)
            in_targets = 0
        }
        in_targets && $0 ~ /^  [a-zA-Z0-9_-]+:/ {
            flush_target(1)
            line = $0
            name = substr(line, 3)
            sub(/:.*$/, "", name)
            enabled = ""; output = ""
            if (line ~ /enabled:[[:space:]]*true/) enabled = 1
            else if (line ~ /enabled:[[:space:]]*false/) enabled = 0
            if (match(line, /output:[[:space:]]*/)) {
                rest = substr(line, RSTART + RLENGTH)
                if (match(rest, /[,}]/)) rest = substr(rest, 1, RSTART - 1)
                gsub(/^["\047]|["\047][[:space:]]*$/, "", rest)
                sub(/[[:space:]]+$/, "", rest)
                output = rest
            }
            next
        }
        name != "" && enabled == "" && /^    enabled:/ {
            enabled = ($0 ~ /true/) ? 1 : 0
        }
        name != "" && output == "" && /^    output:/ {
            val = $0
            sub(/.*output:[[:space:]]*["\047]?/, "", val)
            sub(/["\047]?[[:space:]]*}?$/, "", val)
            output = val
        }
        END { flush_target(0) }
'

# _yaml_lists_store <file> <awk-output> <section>... — fill the load_yaml_list
# cache for each section from `<section><US><value>` rows, and IS_YL_UNRESOLVED
# from the `!` rows: one read_source_entries-shaped line each, the section in
# front.
_yaml_lists_store() {
    local file="$1" out="$2" line v s k saved_ifs="$IFS"
    local -a lines=() names=() vals=()
    shift 2
    names=("$@")
    IFS=$'\n'
    set -f
    # shellcheck disable=SC2206  # rows are `<section><US><value>`, never empty
    lines=($out)
    set +f
    IFS="$saved_ifs"
    IS_YL_UNRESOLVED=""
    # One pass over the rows in this shell: reading a here-string again per
    # section costs a system call per byte on Git Bash.
    for line in "${lines[@]+"${lines[@]}"}"; do
        s="${line%%$'\037'*}"
        v="${line#*$'\037'}"
        if [ "$s" = "!" ]; then
            IS_YL_UNRESOLVED="$IS_YL_UNRESOLVED$v"$'\n'
            continue
        fi
        for ((k = 0; k < ${#names[@]}; k++)); do
            [ "${names[k]}" = "$s" ] || continue
            vals[k]="${vals[k]-}$v"$'\n'
        done
    done
    for ((k = 0; k < ${#names[@]}; k++)); do
        v="${vals[k]-}"
        while [[ "$v" == *$'\n' ]]; do v="${v%$'\n'}"; done
        printf -v "IS_YL_${names[k]}_FILE" '%s' "$file"
        printf -v "IS_YL_${names[k]}_VAL" '%s' "$v"
    done
}

# load_yaml_lists <file> <section>... — warm the load_yaml_list cache for several
# sections in one manifest pass. Each section runs read_yaml_list's own state
# machine and its reference expansion, so every cached value is what
# load_yaml_list would have stored. The same pass leaves the references that
# resolve to nothing in IS_YL_UNRESOLVED, one read_source_entries-shaped line
# each with the section in front, for the WARNING: lines `sync` prints.
load_yaml_lists() {
    local file="$1" out s
    shift
    for s in "$@"; do
        case "$s" in
            rules|agents|skills|ignore|submodules) ;;
            *) return 1 ;;
        esac
    done
    out="$(awk -v sections="$*" "$_IS_AWK_LISTS" "$file")"
    _yaml_lists_store "$file" "$out" "$@"
}

# load_targets_cache <file> — parse the whole targets: section once into the
# global IS_TGT_TSV (one `name<TAB>enabled<TAB>output` row per target),
# matching is_target_enabled and get_target_output semantics: inline and block
# forms, first occurrence wins, `enabled` defaults to 0 when the block ends
# without one and to empty at end of file. The engine warms this once;
# both readers consult it before spawning awk.
load_targets_cache() {
    local file="$1"
    if [ "${IS_TGT_FILE:-}" = "$file" ]; then
        return 0
    fi
    IS_TGT_TSV="$(awk "$_IS_AWK_TARGETS" "$file")"
    IS_TGT_FILE="$file"
}

# load_manifest_view <file> <field-section> <field-key> <section>... — one
# awk pass for what the CLI's preflight reads of a manifest: the
# load_yaml_lists cache for each <section>, the targets cache, and the one
# get_yaml_field answer that get_yaml_field_var then returns without a process.
# Each reader's program is the one it runs alone, so the answers cannot differ.
# A caller that overlaps the pass with other work runs manifest_view_run (it
# prints) and hands the output to manifest_view_store itself.
load_manifest_view() {
    local out
    out="$(manifest_view_run "$@")" || return 1
    manifest_view_store "$out" "$@"
}

manifest_view_run() {
    local file="$1" fsection="$2" fkey="$3" s
    shift 3
    for s in "$@"; do
        case "$s" in
            rules|agents|skills|ignore|submodules) ;;
            *) return 1 ;;
        esac
    done
    awk -v sections="$*" -v fsection="$fsection" -v fkey="$fkey" \
        -v ftag=$'\036F' -v ttag=$'\036T' \
        "$_IS_AWK_LISTS$_IS_AWK_FIELD$_IS_AWK_TARGETS" "$file"
}

# manifest_view_store <output> <file> <field-section> <field-key> <section>...
manifest_view_store() {
    local out="$1" file="$2" fsection="$3" fkey="$4" line lists="" targets="" field="" found=0
    local saved_ifs="$IFS"
    local -a lines=()
    shift 4
    IFS=$'\n'
    set -f
    # shellcheck disable=SC2206  # every row is tagged or `<section><US>`, never empty
    lines=($out)
    set +f
    IFS="$saved_ifs"
    for line in "${lines[@]+"${lines[@]}"}"; do
        case "$line" in
            $'\036T'*) targets="$targets${line#??}"$'\n' ;;
            $'\036F'*) field="${line#??}"; found=1 ;;
            *) lists="$lists$line"$'\n' ;;
        esac
    done
    while [[ "$targets" == *$'\n' ]]; do targets="${targets%$'\n'}"; done
    _yaml_lists_store "$file" "$lists" "$@"
    IS_TGT_TSV="$targets"
    IS_TGT_FILE="$file"
    IS_YF_KEY="$file"$'\037'"$fsection"$'\037'"$fkey"
    IS_YF_VALUE="$field"
    IS_YF_FOUND="$found"
}

# manifest_view_reset — forget every manifest answer cached in this shell. A
# process that has the manifest rewritten (by a child it ran) calls it before
# reading again.
manifest_view_reset() {
    local s
    for s in rules agents skills ignore submodules; do
        unset "IS_YL_${s}_FILE" "IS_YL_${s}_VAL"
    done
    unset IS_TGT_FILE IS_TGT_TSV IS_YF_KEY IS_YF_VALUE IS_YF_FOUND IS_YL_UNRESOLVED
}


# _targets_cache_row <target> — scan the cached TSV; sets IS_TGT_ROW_ENABLED /
# IS_TGT_ROW_OUTPUT. Returns 1 when the target has no row (reader falls back
# to empty, same as the awk scan finding nothing).
_targets_cache_row() {
    local target="$1" n e o
    IS_TGT_ROW_ENABLED=""
    IS_TGT_ROW_OUTPUT=""
    while IFS=$'\t' read -r n e o; do
        if [ "$n" = "$target" ]; then
            IS_TGT_ROW_ENABLED="$e"
            IS_TGT_ROW_OUTPUT="$o"
            return 0
        fi
    done <<< "$IS_TGT_TSV"
    return 1
}

# target_enabled_var <file> <target> — fork-free is_target_enabled: sets
# IS_TGT_ENABLED instead of printing. Falls back to the awk reader when the
# cache does not cover the file.
# shellcheck disable=SC2034  # IS_TGT_ENABLED is the return channel read by sync.sh
target_enabled_var() {
    local file="$1" target="$2"
    if [ "${IS_TGT_FILE:-}" = "$file" ]; then
        _targets_cache_row "$target" || true
        IS_TGT_ENABLED="$IS_TGT_ROW_ENABLED"
    else
        IS_TGT_ENABLED="$(is_target_enabled "$file" "$target")"
    fi
}

# target_default_output_var <target> — IS_TGT_DEFAULT_OUTPUT, the output of a
# target whose manifest entry has no `output:` (decision 0031): `.<target>` for
# every adapter, which for `agents` is .agents/AGENTS.md
# (agents_output_path_var). The engine, the sync cache and every CLI reader of
# the manifest take it from here, so adapter list, the Git policy and status
# --check name the paths a sync writes. `init` and `adapter enable` write an
# explicit output for each target they add (the CLI's init_target_output), so
# only a hand-written entry meets this default.
# shellcheck disable=SC2034  # IS_TGT_DEFAULT_OUTPUT is the return channel
target_default_output_var() {
    IS_TGT_DEFAULT_OUTPUT=".$1"
}

# target_output_var <file> <target> — fork-free get_target_output: sets
# IS_TGT_OUTPUT instead of printing.
# shellcheck disable=SC2034  # IS_TGT_OUTPUT is the return channel read by sync.sh
target_output_var() {
    local file="$1" target="$2"
    if [ "${IS_TGT_FILE:-}" = "$file" ]; then
        _targets_cache_row "$target" || true
        IS_TGT_OUTPUT="$IS_TGT_ROW_OUTPUT"
    else
        IS_TGT_OUTPUT="$(get_target_output "$file" "$target")"
    fi
}

# Check if a target is enabled in config.yaml (scoped to targets: section)
# Usage: is_target_enabled "config.yaml" "claude"
is_target_enabled() {
    local file="$1"
    local target="$2"
    if [ "${IS_TGT_FILE:-}" = "$file" ]; then
        _targets_cache_row "$target" || true
        [ -n "$IS_TGT_ROW_ENABLED" ] && printf '%s\n' "$IS_TGT_ROW_ENABLED"
        return 0
    fi
    awk -v target="$target" '
        { sub(/\r$/, "") }

        # Enter/leave the targets: section
        /^targets:[[:space:]]*$/ { in_targets = 1; next }
        in_target && /^[a-zA-Z]/ { exit }
        /^[a-zA-Z]/ { in_targets = 0 }

        in_targets && $0 ~ "^  " target ":" {
            if ($0 ~ /enabled:[[:space:]]*true/) { print 1; exit }
            if ($0 ~ /enabled:[[:space:]]*false/) { print 0; exit }
            in_target = 1; next
        }
        in_target && /^  [a-zA-Z0-9_-]+:/ { print 0; exit }
        in_target && /^    enabled:/ {
            if ($0 ~ /true/) { print 1 } else { print 0 }
            exit
        }
    ' "$file"
}

# target_bool_var <manifest> <target> <field> — the one reading of a boolean
# target field (targets.copilot.commit_output, targets.claude.plugin). Sets
# IS_TARGET_BOOL to 1 for true and 0 for false, omission or an empty value;
# returns 1 for anything else, so a typo never decides silently. No manifest —
# a caller reading ownership only — is the default.
# shellcheck disable=SC2034  # IS_TARGET_BOOL is the return channel
target_bool_var() {
    local setting
    IS_TARGET_BOOL=0
    [ -n "$1" ] && [ -f "$1" ] || return 0
    setting="$(get_target_field "$1" "$2" "$3")"
    case "$setting" in
        ''|false) ;;
        true) IS_TARGET_BOOL=1 ;;
        *) return 1 ;;
    esac
}

# Get an arbitrary field from a target's config block.
# Handles both inline (`claude: { enabled: true, output: ".claude" }`)
# and block form. Uses POSIX awk only — no gawk-specific 3-arg match().
# Usage: get_target_field "config.yaml" "claude" "output"
get_target_field() {
    local file="$1"
    local target="$2"
    local field="$3"
    awk -v target="$target" -v field="$field" '
        { sub(/\r$/, "") }
        /^targets:[[:space:]]*$/ { in_targets = 1; next }
        in_target && /^[a-zA-Z]/ { exit }
        /^[a-zA-Z]/ { in_targets = 0 }

        in_targets && $0 ~ "^  " target ":" {
            line = $0
            inline_pat = "[ {,]" field ":[[:space:]]*"
            if (match(line, inline_pat)) {
                # Strip everything up to and including the field key.
                rest = substr(line, RSTART + RLENGTH)
                # Cut at the next comma or closing brace.
                if (match(rest, /[,}]/)) {
                    rest = substr(rest, 1, RSTART - 1)
                }
                # Strip surrounding quotes and trailing space.
                gsub(/^["\047]|["\047][[:space:]]*$/, "", rest)
                sub(/[[:space:]]+$/, "", rest)
                if (rest != "") { print rest; exit }
            }
            in_target = 1; next
        }
        in_target && $0 ~ "^    " field ":[[:space:]]*" {
            val = $0
            sub(/.*:[[:space:]]*["\047]?/, "", val)
            sub(/["\047]?[[:space:]]*$/, "", val)
            print val
            exit
        }
        in_target && /^  [a-zA-Z]/ { exit }
    ' "$file"
}

# Get output directory for a target (scoped to targets: section).
# POSIX awk — no 3-arg match().
# Usage: get_target_output "config.yaml" "claude"
get_target_output() {
    local file="$1"
    local target="$2"
    if [ "${IS_TGT_FILE:-}" = "$file" ]; then
        _targets_cache_row "$target" || true
        [ -n "$IS_TGT_ROW_OUTPUT" ] && printf '%s\n' "$IS_TGT_ROW_OUTPUT"
        return 0
    fi
    awk -v target="$target" '
        { sub(/\r$/, "") }

        /^targets:[[:space:]]*$/ { in_targets = 1; next }
        in_target && /^[a-zA-Z]/ { exit }
        /^[a-zA-Z]/ { in_targets = 0 }

        in_targets && $0 ~ "^  " target ":" {
            line = $0
            if (match(line, /output:[[:space:]]*/)) {
                rest = substr(line, RSTART + RLENGTH)
                if (match(rest, /[,}]/)) {
                    rest = substr(rest, 1, RSTART - 1)
                }
                gsub(/^["\047]|["\047][[:space:]]*$/, "", rest)
                sub(/[[:space:]]+$/, "", rest)
                if (rest != "") { print rest; exit }
            }
            in_target = 1; next
        }
        in_target && /^  [a-zA-Z0-9_-]+:/ { exit }
        in_target && /^    output:/ {
            val = $0
            sub(/.*output:[[:space:]]*["\047]?/, "", val)
            sub(/["\047]?[[:space:]]*}?$/, "", val)
            print val
            exit
        }
    ' "$file"
}

# Read a multi-line block scalar (| or > style) from a target's field.
# Usage: get_target_block "config.yaml" "agents" "header"
# Reads YAML of the shape:
#   targets:
#     agents:
#       header: |
#         # Project
#         one-liner
# Strips the common content indent from all lines in the block.
get_target_block() {
    local file="$1"
    local target="$2"
    local field="$3"
    awk -v target="$target" -v field="$field" '
        { sub(/\r$/, "") }

        /^targets:[[:space:]]*$/ { in_targets = 1; next }
        /^[a-zA-Z]/ { in_targets = 0 }

        # State 0: looking for "  <target>:" under targets
        state == 0 && in_targets && $0 ~ "^  " target ":[[:space:]]*$" {
            state = 1
            next
        }

        # State 1: inside target block, looking for "    <field>: |"
        state == 1 {
            if ($0 ~ /^[^ ]/) { exit }             # top-level key — exit
            if ($0 ~ /^  [a-zA-Z]/) { exit }       # another target — exit
            if ($0 ~ "^[[:space:]]+" field ":[[:space:]]*[|>][[:space:]]*$") {
                match($0, /^[[:space:]]+/)
                field_indent = RLENGTH
                state = 2
                block_indent = 0
            }
            next
        }

        # State 2: collecting block contents
        state == 2 {
            if ($0 ~ /^[[:space:]]*$/) {
                print ""
                next
            }
            match($0, /^[[:space:]]*/)
            cur_indent = RLENGTH
            if (cur_indent <= field_indent) { exit }
            if (block_indent == 0) { block_indent = cur_indent }
            if (cur_indent < block_indent) { exit }
            print substr($0, block_indent + 1)
        }
    ' "$file"
}

# Read a scalar field out of a top-level config block: `section:` -> `  key:`.
# The single two-level reader — `get_nested_yaml_value` and `get_target_field`
# cover the three-level shapes (`models.<ide>.<tier>`, `targets.<name>.<field>`).
# Usage: get_yaml_field "config.yaml" "external" "dir"
get_yaml_field() {
    local file="$1"
    local section="$2"
    local key="$3"
    if [ "${IS_YF_KEY:-}" = "$file"$'\037'"$section"$'\037'"$key" ]; then
        [ "$IS_YF_FOUND" != 1 ] || printf '%s\n' "$IS_YF_VALUE"
        return 0
    fi
    awk -v fsection="$section" -v fkey="$key" "$_IS_AWK_FIELD" "$file"
}

# get_yaml_field_var <file> <section> <key> — get_yaml_field into
# IS_YAML_FIELD, without a process when load_manifest_view read it.
# shellcheck disable=SC2034  # IS_YAML_FIELD is the return channel
get_yaml_field_var() {
    if [ "${IS_YF_KEY:-}" = "$1"$'\037'"$2"$'\037'"$3" ]; then
        IS_YAML_FIELD=""
        [ "$IS_YF_FOUND" != 1 ] || IS_YAML_FIELD="$IS_YF_VALUE"
        return 0
    fi
    IS_YAML_FIELD="$(get_yaml_field "$@")"
}

# Get project name from config.yaml (project.name)
get_project_name() {
    get_yaml_field "$1" "project" "name"
}

# Immediate sub-keys of a top-level block, one per line (`packs:` → pack names).
# Block form only: a pack always spans several lines, so the inline `{...}` form
# that `get_target_field` accommodates has no use here.
# Usage: readarray -t names < <(read_yaml_keys "config.yaml" "packs")
read_yaml_keys() {
    local file="$1" section="$2"
    [ -f "$file" ] || return 0
    awk -v section="$section" '
        { sub(/\r$/, "") }
        $0 ~ "^" section ":[[:space:]]*$" { in_sec = 1; next }
        /^[A-Za-z]/ { in_sec = 0 }
        in_sec && /^  [A-Za-z0-9_][A-Za-z0-9._-]*:[[:space:]]*$/ {
            k = $0
            sub(/^[[:space:]]+/, "", k)
            sub(/:[[:space:]]*$/, "", k)
            print k
        }
    ' "$file"
}
