# 0039 — Release weekly on Mondays

Date: 2026-12-20
Status: accepted

## Context

Every pull request lands on `main` with its version and changelog already prepared (`release.md`:
an exact pending version collects the merges until its GitHub Release is published). Publishing was
still an owner decision taken after each merge, so a prepared release waited for someone to ask
and someone to answer, and a fix could sit unpublished for days. The operator-development pack
(`operator-release`) now publishes a prepared release on a schedule, under a standing authorization
the project records.

## Decision

The owner authorizes a scheduled release once a week: every Monday at 09:00, Europe/Vilnius.

1. **What may go out alone.** The pending version - `engine/VERSION` with its `## [X.Y.Z]` changelog
   section on `main` and no published GitHub Release - is published when CI is green on `main`'s head
   at that moment. Nothing pending, or CI not green, releases nothing that week.
2. **What still needs the owner.** A step a merged pull request's `## Deployment notes` declares
   counts as done only when a note marked `<!-- operator:release-step-done -->` on that pull request
   records it. An open step is asked of the owner before the release; the run never accepts one
   itself.
3. **Where it runs.** A `release` workflow with its own time zone and a slot of its own,
   `../intelligence-r1`, which delivery work never takes, so a release neither waits for nor blocks
   a pull request.
4. **Releasing earlier stays the owner's call.** After a merge the owner is told the change goes out
   on the next Monday; a release on request runs `git-create-release` as before, and that Monday's run
   then finds nothing pending.

Profile `scheduled_release: on` is this authorization in the form the pack reads.

## Consequences

- A merged change reaches npm within a week without anyone asking.
- The Monday run is a public, irreversible action taken without a per-release yes; it is bounded to
  a version and changelog that passed review in their pull requests and to a green `main`.
- A Monday missed while the runtime is down is not replayed; the next Monday, or a release by hand,
  publishes it.

## Rejected

- **A release after every merge**: several small releases a day, each a publication to npm, when the
  owner asked for a weekly rhythm.
- **An on-demand slot per release**: a timer cannot create one; the runtime adds such slots only by
  command.
- **The delivery slots**: a release would wait behind a pull request's work, or take its slot.
