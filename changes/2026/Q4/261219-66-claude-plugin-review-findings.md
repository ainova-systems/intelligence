---
source_format: verbatim
tracker_item_id: 66
tracker_item_url: https://github.com/ainova-systems/intelligence/issues/66
item_body_digest: e9e3e7affcf30260ac699356f3671d17a69418a0
item_comments_digest: 2cdd68fa325b22dcd71102fa49170bbe75476487
---

# Claude Code plugin: remaining review findings

## Requirements

1. THE record `decisions/0022-render-a-claude-code-plugin-from-the-claude-adapter.md` SHALL say in point 6 that, while another command holds the project lock, the plugin keeps the last verdict and asks again, not that it shows another command running.
   - Source: issue #66 description, "Correct decision 0022 section 6".
2. THE comment above the Claude target in `examples/cli-project/intelligence.yaml` SHALL say that the plugin shows its status above the prompt.
   - Source: issue #66 description, "Correct the cli-project example comment from under the prompt to above the prompt".
3. WHEN the CLI on `PATH` rejects `--check` as an unknown option THE SYSTEM SHALL show the upgrade request and never "check failed".
   - Source: issue #66 description, "Recognize an older CLI rejecting --check"; comment by dzykovic, 2026-12-19T17:36:49Z, on keeping the once-per-session notification of decision 0033.
4. WHEN a check returns a verdict THE SYSTEM SHALL cancel the retry that still waits.
   - Source: issue #66 description, "Cancel pending retry timers when a check returns a verdict".
5. WHILE the project lock stays held THE SYSTEM SHALL NOT keep a second recurring check beside the regular five-minute one.
   - Source: issue #66 description, "avoid a second recurring check alongside the regular interval".
6. WHEN a sync started from the plugin ends THE SYSTEM SHALL start the retry pauses from the shortest one again before it checks.
   - Source: issue #66 description, "Reset retry backoff after a sync before checking again".
7. WHERE the session draws on no surface that the plugin treats as showing its line above the prompt, VS Code included, THE SYSTEM SHALL NOT redraw for the spinner.
   - Source: issue #66 description, "Avoid spinner invalidations on surfaces that do not render the band, including VS Code".
8. WHILE a command waits for the project lock THE SYSTEM SHALL start fewer processes for each look at it, and SHALL still take over a lock whose holder is gone and keep every wait bound.
   - Source: issue #66 description, "Consider reducing process creation during lock polling on Git Bash while preserving stale-holder detection"; comment by dzykovic, 2026-12-19T17:36:49Z, on the bounded wait of decision 0037.
9. WHEN the repository's gates run THE SYSTEM SHALL prove requirements 3 to 8 with tests that fail without the fixes.
   - Source: issue #66 description, "Add regression coverage for behavior fixes".
10. THE changed states SHALL be observed in a running Claude Code session, because the verification accepted earlier does not cover this change.
   - Source: issue #66 description, "verify the affected interactive states" and "this does not represent a fresh verification".

## Requirements coverage

| Requirement | Delivered by |
|---|---|
| 1 | step 5 |
| 2 | step 5 |
| 3 | step 2, step 5 |
| 4 | step 1 |
| 5 | step 1, step 5 |
| 6 | step 1 |
| 7 | step 3 |
| 8 | step 4 |
| 9 | step 1, step 2, step 3, step 4 |
| 10 | step 6 |

## Approach

Two places change behavior, each with its own test file; the rest is wording.

- **The plugin's hooks module**, `engine/adapters/claude-plugin/hooks/register.js`. One small helper cancels a waiting retry and sets the pause back to the shortest. `setState`, which every verdict passes through, calls it, and `runSync` calls it right before its own check. `retrySoon` schedules nothing once the next pause would reach the regular interval: the regular check, which never stops, takes over. An answer whose stderr holds `unknown option '--check'` takes the path a refused newer major takes today (status `old-cli`). The spinner's timer starts only where `band` is true.
- **The lock loop**, `sync_lock_acquire` and `sync_lock_holder_gone` in `cli/lib/sync-lock.sh`. While the lock directory stands, the loop does not start `mkdir`, which could only fail. A holder is first asked with the shell's own `kill -0`, with no command substitution; only when that fails is the message read as today, so "No such process" stays the one proof that a holder is gone. Each look then starts one process, the `sleep`, instead of three. `mkdir` still decides who gets the lock.

Impact: every project that renders the plugin gets the new module with its next sync. No command, option, exit code, manifest field or lock file format changes, and the change reverts in one commit. `project_lock_hold` is the only caller of the lock loop, and every writing command and `sync --check` go through it, so `cli/tests/e2e-sync-lock.sh` has to pass with its existing cases unedited. The open pull request for issue #62 plans changes in `engine/sync.sh` and `cli/tests/e2e-sync-check.sh`; the two changes meet only in the files that carry the version: `CHANGELOG.md`, `engine/VERSION` and the manifests and locks under `examples/`. Whichever merges second keeps the version the first one opened and adds its lines to that section.

Out of scope: drawing the line above the prompt as a supported surface in VS Code. Claude Code's [mods reference](https://code.claude.com/docs/en/plugins/mods/reference) now lists VS Code among the apps that draw `AbovePrompt`, while decision 0022 and `docs/cli.md` say it draws none, so a current extension can show both the line and the status line. Issue #66 treats VS Code as a surface without the line, and this plan follows it; the defect stands under `Review findings`, and step 5 records it in `ROADMAP.md` for its own change.

Constraints:

- The review comment the issue links no longer exists on pull request #65; the issue's text is the whole source.
- Released CLIs without `sync --check` end with exit 1 and `ERROR: unknown option '--check'` on stderr, some after a `Checking project...` line on stdout. Match stderr, and the option by name.
- The same CLIs know no `targets.claude.plugin`, so a sync by one would remove the plugin. That is why no sync is offered, as for a newer major.
- The first check runs before the regular timer is registered in `session.start`; keep that timer unconditional, since the retries now end by relying on it.
- `show` keeps its redraw on a state change on every surface; only the spinner's repeated redraws go.
- Claude Code analyses a hooks module statically: pass `$` only to functions declared at the top level of the file, and write each call in full. `claude plugin validate` in the plugin gate catches a violation.
- The shell floor is Bash 3.2, without `BASHPID`; `BASH_SUBSHELL` exists there.
- Steps 1, 2 and 3 edit the same two files and run one after another; step 4 can run beside them.
- `v0.30.5` is a published release, so this change does not add its lines to that section. The `repo-purity` job compares only the example manifests with `engine/VERSION`, not the example locks, so step 5 checks the locks itself.
- From the shipped record for issue #92: a command substitution starts a process even around a shell builtin, so step 4 adds none; and a local Linux run does not prove Bash 3.2, which the macOS jobs of CI do.

Defaults:

- The upgrade request reuses the existing toast and `/intelligence` sentence of a newer major, once a session and never as a line, because decision 0033 settles how an older CLI is told and its version plays no part in what the person does next.
- The retry pauses stay 15, 30, 60, 120 and 240 seconds; only the pause equal to the regular interval goes, because it is the second recurring check.
- Where the spinner does not turn, the line's text carries no spinner sign, because an app that draws the line anyway would show a frozen one.
- The lock polling reduction, which the issue asks only to consider, is made: it is two conditions and removes two of three processes per second of waiting. The one-second `sleep` stays, because Bash 3.2 has no builtin that waits without a descriptor to read.
- The version this change opens is the next patch, because it only fixes behavior and wording; when `main` already carries an unpublished version, the change joins that one, as `intelligence/rules/release.md` says.
- The VS Code defect is recorded as an open entry in `ROADMAP.md`, because the profile names no `defect_log` and that file's `Known defects` is where this repository keeps open ones.
- Decision 0022 is corrected in place, because the sentence misreports what the plugin did from the start; no decision changes, so no new record is written.

Precedents:

- Upgrade request: `tellBehind`, `UPGRADE_HINT` and status `old-cli` in `engine/adapters/claude-plugin/hooks/register.js`, under `decisions/0033-keep-the-plugin-quiet-about-an-older-cli.md`; step 2 follows it.
- Recognizing a CLI answer by its text: `LOCK_REFUSAL` and `CLI_BEHIND_REFUSAL` in the same module, each a named constant with a comment; step 2 follows it.
- Stopping a timer: `show` cancels the spinner's timer through its handle and clears the variable; step 1 follows it.
- Plugin tests: the named cases and fake host of `cli/tests/plugin-hooks.mjs`; steps 1, 2 and 3 follow them.
- Avoiding process starts on a hot path: the `.intelligence` directory test before `mkdir -p` in `sync_lock_acquire`; step 4 follows it.
- Lock tests: `hold_lock` and `release_lock` in `cli/tests/e2e-sync-lock.sh`; step 4 follows them.
- Counting process starts in a test instead of timing them: wrappers first on `PATH` that log a call and then run the real command, in the `instrumentation` directory of `cli/tests/e2e-sync-cache.sh` and of `cli/tests/e2e-sync-check.sh`, where `log_copies` and `unlog_copies` put the `cp` wrapper in place for single cases only; step 4 follows them for `mkdir`.
- Changelog: one line per change under the pending version's `### Fixed` in `CHANGELOG.md`; step 5 follows it.
- Opening a patch version together with the fix that needs it: `4b004d3`, which moved `engine/VERSION`, the example manifests and locks and the changelog in one commit; step 5 follows it.
- Recording an open defect: the numbered entries with **Problem**, **Deliver** and **Acceptance** under `## Known defects` in `ROADMAP.md`; step 5 follows them.
- Shipped sibling record: `docs/specs/2026/261218-92-sync-check-link-trailing-newlines/261218-92-plan.md`, under the earlier specs directory. It covers another part of the product, how `sync --check` compares links; this plan takes from it the two lessons under `Constraints` and the form of its version step, which step 5 follows.

## Work steps

- [ ] 1. A verdict cancels the waiting retry, the retries end where the regular check takes over, and a sync starts the pauses again before its check, with the fake host recording its timers so that a case can fire and count them, in `engine/adapters/claude-plugin/hooks/register.js` and `cli/tests/plugin-hooks.mjs`, by `subagent` - check: `node cli/tests/plugin-hooks.mjs` passes with new cases, the first three of which fail on the unchanged module: a lock that stays held gives pauses of 15, 30, 60, 120 and 240 seconds and then no retry; a verdict from `/intelligence check` leaves no live retry; after growing pauses and a sync whose own check meets a held lock, the one live retry waits 15 seconds; and a held lock keeps the last verdict on the line.
- [ ] 2. A CLI that rejects `--check` is told as one that needs an upgrade, in `engine/adapters/claude-plugin/hooks/register.js` and `cli/tests/plugin-hooks.mjs`, by `subagent` - check: `node cli/tests/plugin-hooks.mjs` passes with a new case that fails on the unchanged module: with exit 1 and `ERROR: unknown option '--check'` no line is drawn, two checks give one toast naming `intelligence upgrade`, `/intelligence` names it too, and `/intelligence sync` starts no process; an unknown option of another name still reads as a failed check.
- [ ] 3. The spinner turns only where the plugin's line is drawn, and the text carries no spinner sign elsewhere, in `engine/adapters/claude-plugin/hooks/register.js` and `cli/tests/plugin-hooks.mjs`, by `subagent` - check: `node cli/tests/plugin-hooks.mjs` passes with new cases: on `vscode`, each failing on the unchanged module, a pending check and a running sync start no spinner timer while the status line still reads `checking…` and `syncing…`, and the text drawn for them is exactly `Checking Intelligence…` and `Syncing Intelligence…`, with no sign before it; on `terminal` and `desktop` the spinner timer runs and is cancelled by the verdict, and on `terminal` both texts still start with a spinner sign.
- [ ] 4. A command that waits for the lock starts no `mkdir` while the lock stands and asks a live holder without a subshell, in `cli/lib/sync-lock.sh` and `cli/tests/e2e-sync-lock.sh`, by `subagent` - check: `bash cli/tests/e2e-sync-lock.sh` passes with its existing cases unedited and with new cases that fail on the unchanged library: a wrapper on `PATH` logs no `mkdir` of the held lock during a wait of several seconds, and `sync_lock_holder_gone` asks about a live holder at `BASH_SUBSHELL` 0. One more new case passes before and after: a lock whose holder dies during the wait is still taken over.
- [ ] 5. The documents say what the plugin does: point 6 of the decision (requirement 1), the example's comment (requirement 2), the CLI reference's paragraph on an older CLI and on retries (a CLI without `sync --check` is told like a newer major, and the pauses grow until the regular check takes over), and one line each under `### Fixed` of the version in `engine/VERSION` for the upgrade request, the retries, the spinner and the lock wait, after the next patch version is opened, unless `main` already carries an unpublished one: its section in the changelog, `engine/VERSION`, and in the examples every `schema_version` and `@ainova-systems/sync` pin of the manifests and every `engine_version`, `requested` and `resolved` of the locks; and one new entry, under the next free number, at the end of `## Known defects` in the roadmap for the VS Code defect of `Review findings`, in the shape of the entries there, in `decisions/0022-render-a-claude-code-plugin-from-the-claude-adapter.md`, `examples/cli-project/intelligence.yaml`, `docs/cli.md`, `CHANGELOG.md`, `ROADMAP.md`, `engine/VERSION`, `examples/*/intelligence.yaml` and `examples/*/intelligence.lock`, by `subagent` - check: the version in `engine/VERSION` has no published GitHub Release and is the first section of `CHANGELOG.md`, which holds the new lines; a search of `engine/` and `examples/` finds `0.30.5` nowhere, and every stamp and pin named above, the locks included, gives the version in `engine/VERSION`; a search of the tree outside `changes/` finds neither "as another command running" nor "sync is needed under the prompt", `## Known defects` in `ROADMAP.md` holds the VS Code entry with its **Problem**, **Deliver** and **Acceptance**, and `bash cli/tests/verify.sh` passes.
- [ ] 6. The changed states are seen in an interactive Claude Code session, in a throwaway project outside the checkout that this branch's CLI rendered with `plugin: true`, with a stand-in `intelligence` first on `PATH` that logs the time of each call and answers as told, by `subagent` - check: the answer `unknown option '--check'` shows one toast naming `intelligence upgrade` and no line above the prompt; a held lock after a needed sync keeps `Intelligence needs a sync`, and the log shows the next checks about 15 and then 30 seconds later; after an up-to-date answer to `/intelligence check` the line is gone and the log shows no further check before the regular one; a sync followed by a held lock is asked again about 15 seconds later. The report says that VS Code is covered by step 3's cases alone when no VS Code is at hand.

## Open questions

## Answered questions

1. [plan error] The defect the plan found itself, the Claude Code plugin in VS Code, is named only under `Out of scope` and recorded nowhere that is read after the merge.
   - Answer: fixed by the planner - the defect stays out of scope and is recorded where the repository keeps open defects.
   - Changed: `Approach` (out of scope, one default, one precedent), step 5 with `ROADMAP.md` in its files and its check, and an entry under `Review findings`.
2. [plan error] Step 3 delivers that the text carries no spinner sign where the spinner does not turn, but its check never looks at that text.
   - Answer: fixed by the planner - the check of step 3 now reads the drawn text.
   - Changed: step 3's check compares the drawn text of a pending check and of a running sync on `vscode` and on `terminal`.
3. [plan error] Step 5 treated the next version as a case that may come, while the version in `engine/VERSION`, `0.30.5`, is already published.
   - Answer: fixed by the planner - step 5 opens the next patch version unless `main` already carries an unpublished one.
   - Changed: `Approach` (where this change and the one for issue #62 meet, one constraint, one default, one precedent), and step 5 with `engine/VERSION` and the example manifests and locks in its files, a check that they name one version, and a general subagent as its executor, because version stamps are not documentation.
4. [plan error] The precedent for step 4's test was described as planned and not shipped, while two suites already log process starts through wrappers on `PATH`.
   - Answer: fixed by the planner - both suites are cited.
   - Changed: the precedent names `cli/tests/e2e-sync-cache.sh` and `cli/tests/e2e-sync-check.sh`, and step 4 follows them.
5. [plan error] The precedents said that no shipped sibling record exists, while the one for issue #92 stands under the earlier specs directory.
   - Answer: fixed by the planner - the record is cited, with what this plan takes from it.
   - Changed: the sibling precedent and one constraint with its two lessons.

## Corrections

## Review findings

- Outside this spec's scope: in VS Code the plugin can show its state twice. Claude Code's [mods interface page](https://code.claude.com/docs/en/plugins/mods/interface) says that a current VS Code extension draws `AbovePrompt` in the chat panel and shows each mod's status line in a stack above the prompt box. The module sets the status line there because it takes VS Code for a surface without the line, as `docs/cli.md` and point 4 of `decisions/0022-render-a-claude-code-plugin-from-the-claude-adapter.md` also say. Step 5 records it in `ROADMAP.md`.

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
