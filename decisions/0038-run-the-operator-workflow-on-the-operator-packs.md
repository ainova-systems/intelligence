# 0038 — Run the Operator workflow on the operator packs

Date: 2026-12-19
Status: accepted

## Context

Decision 0036 built this repository's Operator workflow by hand: its own discovery, screen,
verdict scripts and phase prompts, issue-shaped subjects and records in the runtime's state. The
operator-development pack (`@ainova-systems/operator-development`, operator-packs 0.27.0) now ships
the same flow as phase skills - an issue gate, intake, plan with a plan review, implement, code and
product review, verify and merge - routed by pull request milestones, with its state on the pull
request itself, and the spec pack (0.23.0) records changes in the shapes this repository wants.
Keeping the hand-built copy would mean maintaining a second implementation of a contract the packs
already test.

## Decision

The workflow runs the packs' phase skills; the repository keeps only what the packs leave to a
project: `operator/config.json`, its discovery command, the screen command, two answer schemas, the
product review skill and `operator/root.md`. The owner's choices:

1. **Trust stays as decided in 0036**, through the pack's issue gate: an issue whose author holds the
   repository role admin or maintain goes straight in on a clean screen and a `fit` assessment;
   anyone else's issue, and any flagged or `concerns` issue, needs the owner's `owner:admitted`,
   bound to the text that was judged.
2. **A plan lives where the change needs it.** The spec pack decides through profile `flow_plan`
   (`spec-plan`), with `spec_min_level: file`: a small issue, below the spec pack's threshold, gets
   a single-file record, `<key>-<slug>.md`, and a complex one a spec folder. A plan is never kept in
   the pull request body, which nobody reads again after the merge; the body links the record.
   (Amended: the first cut used `spec_min_level: none` and the body's `## Plan`.)
3. **The queue stays GitHub issues; records go to `changes/`.** There is no `todo/` folder. A new
   record is written on the pull request's branch straight to `changes/<yyyy>/Q<n>/`
   (`spec_grouping: year-quarter`, `spec_folder: date-id`, named `<yyMMdd>-<issue>-<slug>`), and is
   never moved after merge (`spec_archive: none`). Skill names keep `spec-`.
4. **Plans are reviewed before implementation** by the pack's plan review: Codex runs the pack's
   `operator-judge-plan`, with a budget of two revisions. The criteria of the former
   `operator/checks/plan-review.md` are the pack skill's own, so no project skill replaces it.
5. **`owner:accepted` on a pull request means "merge this head"**: `operator-merge` merges it behind
   its guards. The issue's admission label is `owner:admitted`; plan approval by label is dropped.
   After a merge to `main` the owner is still asked about a release (`git-workflow`).
6. **Product review is a project skill.** `dev-review-product` judges architecture, CLI user
   experience and compatibility, the aspects of the former `operator/checks/review.md`, and earns
   `ai:approved`, one factor where there were three. `pr_success_factors` is
   `ai:verified, ai:reviewed, ai:approved`; no UX review of rendered screens exists for a CLI.

Claude phases stay live sessions in the slots' Herdr tabs (`kind: interactive`, one tab per pull
request and phase); Codex runs the read-only judges. Round budgets are two. The decision models of
the screen are called by `operator/screen-model.mjs`, the gate's `screen.command`; their key stays in
the runtime's credentials file.

## Consequences

- Supersedes 0036 in part: point 4 - specs, the reviews after delivery and their labels, and runs
  that never merge - and the `owner:accepted` of points 2 and 3 on issues, which is now
  `owner:admitted`. Its
  points 1, 3 and 5 stand: issues as the queue, the decision-model screen, runtime-managed slots.
- A pull request moves through the pack's milestones (In Queue, Plan Review, Development, Code
  Review, Verification, Human Review, Merge Queue); the subject of a run is `pr-<n>`, or `issue-<n>`
  for the gate.
- Every pull request, a human-driven one included, needs `ai:approved` fresh at its head before
  `git-merge-pr` merges it, so a change made by hand gets a product review by hand
  (`dev-review-product`) before the owner accepts it.
- The workflow's own code is `operator/discover.mjs`, `operator/lib/discovery.mjs` and
  `operator/screen-model.mjs`, tested against the pack's contract cases by `verify.sh tests`, which
  reads the pack scripts at the commits `intelligence.lock` pins.
- The workflow itself is changed in a detached worktree of the checkout the service runs from, as
  `operator/root.md` has said since 0036: a second exception to the no-worktree rule in
  `product.md`, beside 0036's slots, which `product.md` now names.

## Rejected

- Keeping the hand-built discovery, verdicts and phase prompts: a second implementation of the pack
  contract, with three review labels no core gate knows.
- A `todo/` folder queue: the queue stays where issues are opened and admitted.
- Moving finished records to an archive: a record stays where its pull request wrote it.
