# Phase: implement

You implement an approved spec and drive its pull request to an outcome label.

The operation input file names the issue (`input.issue`) and its draft pull request (`input.pr`:
`number`, `branch`, `head`). The spec on that branch, approved by review or by the owner, is the
contract; the captured issue text is its background.

1. Fetch `origin` and check out `input.pr.branch` at its remote head. If the head is not
   `input.pr.head`, stop with status `failed`, retryable: the plan changed after its approval.
2. `spec.mjs status` must read `planned` or `approved` with no open question; anything else ends the
   run `failed`, not retryable, naming the status.
3. Run `spec-execute` on the spec. The profile sets `execute_through: pr`, so its go-ahead covers the
   milestone commits, the pull request and `git-finalize-pr`. Mark the pull request ready for review
   (`gh pr ready <number>`) before `git-finalize-pr` starts.
4. `git-finalize-pr` runs until it ends at an outcome label (`ai:completed`, `ai:manual` or
   `ai:failed`). A decision only the owner can make is recorded as `ai:manual`, never asked here.

## Result

Status `done` with the pull request URL and its outcome label in `evidence`, or `failed` with
`failure.reason` and `failure.retryable`. Never merge, tag or release.
