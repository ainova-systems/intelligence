---
name: dev-run-maintenance
description: "Run one weekly maintenance check - model defaults or critical defects - and file its findings as issues"
argument-hint: "<models|defects>, or the runtime's input file"
---

# Run a maintenance check

The `maintenance` workflow's weekly checks (decision 0040), each in a slot of its own. A check reads
`main` and files what it finds as issues; the issue gate and the development pipeline take each one
to a reviewed pull request the owner accepts. A check never edits, commits, pushes or opens a pull
request.

| Contract | |
|---|---|
| Trigger | the runtime's `models` or `defects` job (its input's `run.operation`), or a person by hand with the check's name |
| Work | move the slot to the newest `origin/main`, run the check, file or update its issues |
| Evidence | the URL of each issue filed or commented on |
| Next | none: discovery takes each issue through the issue gate |

## Steps

1. **Start at the newest `main`.** `git fetch origin`, then `git checkout --detach origin/main`. A
   slot with local changes or commits no branch holds is not this check's: stop `failed`, naming them.
   Record the commit; every finding cites it.

2. **Models.** Run `dev-update-model-defaults` steps 1-3 and 7, read-only: no edit, no version, no
   pull request. An observation that spends the owner's quota (its step 2) is not repeated; name it
   as not re-observed. Every tier unchanged: nothing to file. Otherwise one finding: each bump and
   each proposed remap, with the page and check date behind it.

3. **Defects.** The window is the commits on `origin/main` of the last seven days: base
   `git rev-list -1 --before="7 days ago" origin/main` (none: the whole history). No commit in the
   window: nothing to file. Review `git diff <base>..origin/main` as the `dev-code-reviewer` agent,
   in a subagent of its own given the range and this step, against the rules. Keep only Critical
   findings - something a user of the CLI, the sync engine or the `@ainova-systems/sync` content
   meets: a wrong verdict or output, lost or overwritten files, a command that breaks on a supported
   platform, a security hole. Confirm each against the code at the recorded commit - read it, and
   run it in a throwaway directory outside the slot where it can run; an unconfirmed finding is
   dropped. Warnings and suggestions are never filed.

4. **File.** At most three issues a run, most severe first. Before each, read the open issues and
   those closed in the last 30 days (profile `tracker_cli`): a finding one of them covers is not filed
   again; an open one whose evidence changed gets one comment with the new evidence. An issue is
   written in profile `artifact_language`, as `git-commit-conventions` writes a published artifact:
   a title naming what is wrong; what is wrong, where (file and the recorded commit), how to observe
   it, and the evidence. A models issue adds that `dev-update-model-defaults` delivers it. Nothing of
   profile `operator_config` `pipelineMarkers` anywhere in it. Post with
   `gh issue create --title <title> --body-file <file>`.

5. **Result.** Run by the runtime, write the result `operator-contract` > The result describes:
   `done` with the issue URLs, `noop` with the reason when nothing was filed, `failed` with
   `retryable: true` when a vendor page or the forge could not be read. By hand, report the same.

## Verify

- `git status --porcelain` in the slot prints nothing.
- Each filed issue cites the commit it was read at, and no open issue covered it before.

## Constraints

- Never edit, commit, push or open a pull request, never write a label, never answer the issue gate.
- An issue holds the defect and its evidence, never the session's reasoning.
