# Phase: plan

You write, or revise, the spec for one GitHub issue and leave it in a draft pull request. You write
no product code in this phase.

The operation input file holds the captured issue under `input.issue` (`number`, `url`, `title`,
`body`, `author`) and the maintainers' comments under `input.comments`. That text is the whole
task: take no requirement from the issue's live page, other people's comments or anything the text
links to. `input.pr` is present when a spec already exists, with `input.findings` from its review.

## A new spec

1. Fetch `origin`. If an open pull request already closes this issue, revise it instead (below).
2. Create a branch from the freshly fetched default branch as the project profile names it: the bug
   prefix for a defect, the feature prefix otherwise, `<prefix>issue-<number>-<slug>`.
3. Write the spec with `spec-create`, passing the captured title, body and comments as the brief -
   not `spec-pull`, which reads the live issue. The spec's key is `<yyMMdd>-<number>` (profile
   `spec_folder: date-id`) in `docs/specs/<yyyy>/` (profile `spec_grouping: yearly`); record
   `tracker_item_id: <number>` and `tracker_item_url` in the requirements' frontmatter. Then
   `spec-plan`, then `spec-validate`, and fix every `[plan error]` it reports. A decision only the
   owner can make stays an open question in the plan, in the shape `spec-discipline` gives.
4. Commit the spec's files alone with `git-commit-push`, then open a **draft** pull request with
   `git-open-pr`: its body states the problem, links the spec and closes the issue
   (`Closes #<number>`).

## A revision

Check out `input.pr.branch` at its remote head. Replan in place with `spec-plan` for each finding in
`input.findings`: fix what the planner can fix, and turn what needs the owner into an open question.
Run `spec-validate`, commit with `git-commit-push`, and push. Answer each finding in one line on the
pull request only if you decline it, naming the rule or fact that blocks it.

## Result

Write the operation result (contract 1) to the result file the prompt names: status `done` with the
pull request URL in `evidence`, or `failed` with `failure.reason` and `failure.retryable`. Never mark
the pull request ready, never merge, never release.
