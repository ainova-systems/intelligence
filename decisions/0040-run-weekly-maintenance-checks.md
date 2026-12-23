# 0040 — Run weekly maintenance checks

Date: 2026-12-21
Status: accepted

## Context

Two kinds of work had no trigger. The engine's tier model defaults follow vendor catalogs that move
every few weeks, and `dev-update-model-defaults` ran only when someone remembered it. A critical
defect that passed review reached `main` and stayed there until a user met it. The development
pipeline starts only from an issue, so neither reached it on its own.

## Decision

The owner wants both checked every week by the Operator runtime, in a slot of their own.

1. **A `maintenance` workflow** in `operator.yaml`, on Mondays in Europe/Vilnius: the model defaults
   check at 07:00, the critical defect check at 07:30, both in slot `m1`. A check holds nothing
   between runs, so one slot serves both: the second waits while the first still runs. Delivery work
   never takes it, so a check neither waits for nor blocks a pull request.
2. **A check reports; the pipeline fixes.** `dev-run-maintenance` reads `main` and files what it
   finds as issues, at most three a week per check and none a still-open or recently closed issue
   already covers. Each issue then passes the issue gate and becomes a pull request the development
   pipeline plans, reviews, verifies and merges on the owner's accept, like any other. A check never
   edits, commits or opens a pull request.
3. **What a check files.** Models: a tier whose vendor page names a newer model, with the page and
   its check date; a remap is proposed, never decided (the skill's classification). Defects: only a
   Critical finding on the last week's commits, confirmed against the code, never a warning or a
   suggestion.
4. **Standing authorization.** Filing these issues is the one tracker write the owner authorizes for
   an unattended run. A check never spends the owner's model quota to observe behaviour no page
   documents; it names that observation as not repeated.

## Consequences

- Model defaults and critical defects reach the issue gate within a week, without anyone asking.
- Every fix still passes the same gates as hand-filed work; the owner's accept stays the merge gate.
- `../intelligence-m1` joins the runtime's slots as an allowed worktree of this repository, beside
  the delivery slots of decisions 0036 and 0038 (`product.md` > Working copy).
- A Monday missed while the runtime is down is not replayed; `operator trigger maintenance models`
  or `defects` runs one now.

## Rejected

- **Fixing in the maintenance slot.** A pull request opened there would bypass the plan review and
  hold a slot the pipeline does not manage; the issue path reuses every gate.
- **A slot per check.** A check holds nothing between runs, so a second slot would only sit idle.
- **Running the checks in the delivery slots.** A weekly check would then wait behind, or block, a
  pull request.
