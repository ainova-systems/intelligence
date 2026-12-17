# Reviewing a finished pull request: architecture, user experience, compatibility

The pull request in the operation input file (`input.pr`: number, branch, head) passed CI, code
review and its verification steps. Judge three further aspects of the change. Read it without
checking it out: `git diff origin/main...origin/<branch>`, `git show origin/<branch>:<path>`, and the
spec it delivers under `docs/specs/`. Run nothing that writes, fetches or installs. Judge only what
this change adds or worsens; a problem that predates it is not a finding.

## architecture

Fits the layout and boundaries in `product.md`, `cli.md`, `engine.md` and the accepted decisions:
the CLI-engine seam (`cli/lib/cli-common.sh`), CLI-owned manifest and lock blocks, engine scripts
apart from `packages/sync` content, no second parser, no revived legacy machinery, no new pattern
without precedent. The change matches the approved spec.

## ux

What a person using the CLI meets: command and flag names consistent with the public command model,
help text, output and `WARNING:` lines in the established form, errors that say what to do, exit
codes documented in `docs/`, README and `docs/` updated for what changed, a one-line changelog
entry that a user understands.

## compatibility

Existing projects keep working: manifests, `intelligence.lock`, generated output and package pins
within the major version; Bash 3.2 and BSD userland on macOS, Git Bash and WSL on Windows, Linux;
every enabled adapter; the npm package contents. A breaking change follows expand-contract and the
version rules in `release.md`.

## Verdict per aspect

`pass` when nothing blocks or should change before merge; `changes` otherwise. Each finding: severity,
the file, and one or two sentences saying what is wrong and what would fix it.
