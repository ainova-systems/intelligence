---
key: 261218-62
title: Batch no-follow sync check comparison processes
tracker_item_id: 62
tracker_item_url: https://github.com/ainova-systems/intelligence/issues/62
source: GitHub issue, captured by the Operator plan run
---

# 261218-62 Batch no-follow sync check comparison processes

## Why

`sync --check` without a valid cache record renders in a private project copy
and then compares every snapshotted path with what the render left. That
comparison starts one or more processes for every generated entry: one `cmp`
for each regular file and two `readlink` for each link. On Git Bash for Windows
one process start costs tens of milliseconds, so the check slows down linearly
with the size of the generated output. That breaks the engine's process budget
(`intelligence/rules/engine.md`, "A per-file loop never spawns a process per
file"). The verdict itself is correct since #61; only its cost is at stake.

Narrows: `docs/cli.md` (the `sync --check` section) and decision 0018 (what a
check compares). Neither changes in behavior.

## Acceptance criteria

1. WHEN `sync --check` compares a snapshotted directory with the rendered one
   THE SYSTEM SHALL start a number of comparison processes that does not grow
   with the number of regular files, links or directories beneath it, apart
   from one further batch of readers for each fixed-size chunk of path names
   the operating system's command-line limit forces; it never starts a
   process per entry.
2. WHEN a snapshotted path and its rendered counterpart differ in the set of
   entry names, in the kind of any entry (regular file, directory, link,
   anything else), in any link's literal target, in any regular file's bytes or
   in any regular file's executable bit THE SYSTEM SHALL report `differs`
   (exit `2`, "rendering would change generated files"), exactly as it does
   today.
3. WHEN they agree on all of those THE SYSTEM SHALL report `same` (exit `0`),
   exactly as it does today, except that an entry that is neither a regular
   file, a directory nor a link (a FIFO, a socket, a device) keeps reporting
   `differs` even when both sides hold one, as it does today.
4. WHEN the comparison meets a link THE SYSTEM SHALL compare the link's own
   target text, never what it points at, and keep translating a target inside
   the private copy into the original project's coordinates as it does today.
   Every byte of the target is significant, a trailing newline included, and
   the private copy keeps every link target exactly as the project holds it, so
   an unchanged target ending in a newline reports `same` and a target that
   differs only by a trailing newline reports `differs`.
5. WHEN an accepted output-root directory link is snapshotted THE SYSTEM SHALL
   keep comparing its physical directory contents as it does today.
6. IF any comparison step cannot answer (a listing, reading a link, reading
   bytes) THEN THE SYSTEM SHALL fail the check with the existing error
   ("could not compare the rendered output with its snapshot", exit `1`) and
   never answer `same`.
7. THE SYSTEM SHALL keep working with Bash 3.2 and with both GNU and BSD
   userland tools, without new dependencies.
8. WHEN the test suite runs THE SYSTEM SHALL prove criterion 1 with a
   regression that counts the comparison processes a check starts for a small
   and a larger generated fixture within one chunk and asserts the count did
   not grow, and for a fixture spanning several chunks asserts the count stays
   within the per-chunk bound and below the number of entries, never with a
   timing measurement.

## Out of scope

- The cache-record path of `sync --check` (no render, no comparison).
- The snapshot and restore of a normal `sync`.
- Any change to the check's verdict, statuses or messages, except criterion 4's
  trailing newline: a link target that differs from the render only by trailing
  newlines reports `same` today and `differs` after this change.

## History

- Re-scoped after plan review: bounded chunks in criteria 1 and 8, the special-entry exception in criterion 3, exact trailing newlines through the private copy in criterion 4.

## Source as captured

> **Batch no-follow sync check comparison processes** (issue #62, opened by the maintainer, no comments)
>
> The entry-aware comparison introduced for #60/#61 preserves symlink spelling and entry kinds, but `engine/sync.sh:compare_sync_snapshot` invokes `compare_sync_entries` once per generated entry. Regular files start `cmp`; links start `readlink` twice. Git Bash process startup cost scales with generated entries, contrary to `intelligence/rules/engine.md`'s process budget.
>
> Batch comparison without following links or changing the correctness contract: names, kinds, literal link targets, bytes, and executable bits remain significant. Preserve failure statuses and GNU/BSD portability with Bash 3.2. Add a regression that counts spawned comparison processes for growing fixtures rather than relying on timing.
>
> This is a performance follow-up to PR #61's independent review; it does not affect the corrected check verdict.
