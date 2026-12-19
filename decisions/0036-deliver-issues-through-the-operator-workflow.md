# 0036 — Deliver issues through the Operator workflow

Date: 2026-12-17
Status: accepted

Superseded by 0038 in part: point 4, and the `owner:accepted` of points 2 and 3 on issues. Specs, reviews and labels follow the operator packs: an issue is admitted with `owner:admitted`, and `owner:accepted` on a pull request has the pipeline merge it.

## Context

The repository is public: anyone can open an issue, and an agent that implements an issue pushes
to this repository. Work was started by hand, one session per task. The owner wants issues to reach
merge-ready pull requests unattended, with the owner deciding only acceptance of risky or outside
work and the merge, and with every change planned and reviewed before and after implementation.

## Decision

1. GitHub issues are the work queue, run by the Operator runtime from `operator.yaml`;
   `operator/root.md` is the operating description and the record of the owner's choices.
2. Trust comes from the repository role read from GitHub: an admin's or maintainer's issue is a
   task as written once the security screen passes; anyone else's is screened, assessed and needs
   an admin's or maintainer's `owner:accepted`, bound to the text that was judged. Only admins' and maintainers' comments
   reach an agent.
3. The security screen of every issue, maintainers' included, uses decision models through
   OpenRouter's Decisions API (`operator/screen-checks.json`): no tools and no machine access, so the text can steer nothing,
   with a daily limit beyond which issues are rejected unjudged. A rejected text never reaches an
   agent; a flagged one is a warning the owner may overrule with `owner:accepted`, so one
   model's false alarm costs a look rather than the issue. On a maintainer's issue a rejection is
   a warning too, and the daily limit does not count it: maintainers paste text from elsewhere.
4. Every issue gets an architecture assessment, a spec (`docs/specs/<yyyy>/<yyMMdd>-<issue>-<slug>/`,
   spec pack) reviewed before implementation, and after `git-finalize-pr` an architecture, user
   experience and compatibility review with one label each; `ai:completed` with every factor fresh at head marks the pull
   request the owner merges. Labels keep the `operator-packs` families: `operator:*` for where an
   issue stands, `owner:*` for the person (`owner:accepted`, and `owner:question` on what waits for
   them), `ai:*` for an agent's run and its judgement of one head. Runs never merge or release.
5. Agent slots are runtime-managed worktrees `../intelligence-w<n>`, the one exception to the
   no-worktree rule in `product.md` (0038 names the second: changing the workflow itself).

Label names were realigned with the `operator-packs` and `git-workflow` families on 2026-12-18;
the owner's approval, first named `operator:accepted`, is `owner:accepted`.

## Consequences

- Workflow changes land through pull requests like product changes and are tested by
  `node --test operator/test/*.test.mjs`, which `verify.sh tests` runs.
- The review factors `ai:arch-approved`, `ai:ux-approved` and `ai:compat-approved` are not in
  profile `pr_success_factors`: `git-finalize-pr` would end a run at `ai:manual` waiting for factors
  it cannot earn. They are written after it.
- The OpenRouter key sits in `~/.config/operator/intelligence.credentials`, which every job's
  environment receives; isolating agent runs in containers is the planned next step.

## Rejected

- A label as the only trust signal: anyone with triage rights, or an issue template, can apply one.
- A Codex agent for the security screen: it reads the hostile text with shell access to the machine.
- A plan in the pull request body instead of a spec: it does not stay with the repository after merge.
