# Reviewing a spec before implementation

A draft pull request holds a spec for one issue: `docs/specs/<yyyy>/<key>-<slug>/` with
`<key>-requirements.md` and `<key>-plan.md`. The operation input file names the issue
(`input.issue`) and the pull request (`input.pr`: number, branch, head). Read the spec from the
branch without checking it out: `git show origin/<branch>:<path>` and
`git diff origin/main...origin/<branch>`; read the code on `origin/main`. Run nothing that writes,
fetches or installs. The spec pack's own rules (`spec-discipline`, `spec-orchestration`) define a
good spec; `node .intelligence/packages/@ainova-systems/spec/skills/spec-validate/scripts/spec.mjs`
can only run against a checkout, so judge structure by reading.

## What to check

- **Acceptance** - the requirements state what the issue asks (and the maintainers' comments), as
  testable acceptance criteria; nothing the issue needs is missing, nothing it did not ask is added.
- **Consistency** - the approach follows the repository's precedent, rules and accepted decisions
  (`decisions/`), the public command model, the layout in `product.md`, and the release rules.
- **Clean fix** - the smallest change that solves the root cause, not a symptom; no new pattern
  without a cited precedent; no hidden scope.
- **Plan quality** - every requirement maps to steps; each step names an outcome, a place, an
  executor and a check; tests come with the change (a regression test for a bug); documentation,
  changelog and version follow `release.md`.
- **Risk** - security, UX, functionality and compatibility effects are named and handled.
- **Open questions** - a real owner decision is written as an open question, not guessed.

## Verdict

- `approve` - ready to implement as written; minor findings only.
- `revise` - the planner can fix the findings without the owner (wrong fact, missing step, weak
  check, scope drift).
- `owner` - a decision only the owner can make: a trade-off, a breaking change, a conflict with a
  decision, an open question in the plan.

Each finding: severity and one or two sentences naming the file and section. `summary`: two to four
sentences for the owner.
