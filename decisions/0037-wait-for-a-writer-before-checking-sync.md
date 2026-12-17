# 0037 - Wait briefly for a writer before checking generated output

Date: 2026-12-17
Status: accepted

## Context

A check that started during a sync returned a lock error even when the writer
finished a moment later. Callers had to retry before they could tell whether
the generated files were current.

## Decision

Amend point 6 of [decision 0022](0022-render-a-claude-code-plugin-from-the-claude-adapter.md).
A check retries the existing project lock for up to ten seconds across all
writers. This covers short overlaps and ends before the plugin's first
15-second retry interval. A check still yields immediately to another check.
Writers keep their existing wait and exclusion rules.

## Consequences

The check reads project state under the lock after the writer finishes.
Contention past the deadline still produces a lock error, so callers can
distinguish it from a verdict that sync would change the output.

## Rejected

Restarting the deadline with each writer would let successive writes keep a
check waiting indefinitely. Reading the output during a write could report a
partially rendered tree.
