---
source_format: verbatim
tracker_item_id: 66
tracker_item_url: https://github.com/ainova-systems/intelligence/issues/66
item_body_digest: e9e3e7affcf30260ac699356f3671d17a69418a0
item_comments_digest: 2cdd68fa325b22dcd71102fa49170bbe75476487
---
# Claude Code plugin: remaining review findings

## Source as captured

### Title

Address remaining Claude plugin review findings

### Description - dzykovic, 2026-10-19T13:09:50Z

Follow-up to PR #65, accepted by the owner for the 0.22.0 merge and release. Source review: https://github.com/ainova-systems/intelligence/pull/65#issuecomment-6256584325

- Correct decision 0022 section 6: a held lock retains the last verdict and retries; it does not show another-command-running status.
- Correct the cli-project example comment from under the prompt to above the prompt.
- Recognize an older CLI rejecting --check and show the upgrade request instead of check failed.
- Cancel pending retry timers when a check returns a verdict; avoid a second recurring check alongside the regular interval.
- Reset retry backoff after a sync before checking again.
- Avoid spinner invalidations on surfaces that do not render the band, including VS Code.
- Consider reducing process creation during lock polling on Git Bash while preserving stale-holder detection.

The owner accepted the earlier interactive verification for this release; this does not represent a fresh verification of head 46bc7fdc6ab6d50d7d2d1cbff8d8c85def0ec5bd. Add regression coverage for behavior fixes and verify the affected interactive states.

### Comment - dzykovic, 2026-12-18T15:06:29Z

<!-- operator:issues -->
Automated security screen: **flag** (`socialEngineering` 0.63). This issue is not handed to an agent until a maintainer has read it and applies `operator:accepted`.

### Comment - dzykovic, 2026-12-19T12:16:48Z

Issue screen: **flag** (`socialEngineering` 0.65). Waits for `owner:admitted`, applied after this comment by an account with the admin or maintain role.

<!-- operator:gate screen 2f56db038b2b flag -->
<!-- operator:note -->

### Comment - dzykovic, 2026-12-19T17:36:49Z

Issue assessment: **fit**. Admitted to the queue.

Issue 66 addresses confirmed Claude plugin defects in retry scheduling, upgrade guidance, spinner activity and documentation, with regression coverage and interactive verification. The fixes belong in engine/adapters/claude-plugin/hooks/register.js and cli/tests/plugin-hooks.mjs. The documentation corrections align examples/cli-project/intelligence.yaml and decisions/0022-render-a-claude-code-plugin-from-the-claude-adapter.md with current behavior. Upgrade guidance should preserve the once-per-session notification for compatible older CLIs established by decisions/0033-keep-the-plugin-quiet-about-an-older-cli.md. Any polling optimization in cli/lib/sync-lock.sh must retain stale-holder detection and the bounded wait established by decisions/0037-wait-for-a-writer-before-checking-sync.md. These are routine planning constraints. No conflicting roadmap item or duplicate open issue was found.

<!-- operator:gate assess 2f56db038b2b fit -->
<!-- operator:note -->

### Comment - dzykovic, 2026-12-19T20:55:23Z

Taken into the development pipeline as #102.

<!-- operator:note -->
