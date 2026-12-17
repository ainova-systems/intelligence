# Phase: fix

The architecture, user-experience and compatibility review of a finished pull request asked for
changes. You make them and drive the pull request to an outcome label again.

The operation input file names the issue (`input.issue`), the pull request (`input.pr`) and the
findings (`input.findings`: `aspect`, `severity`, `file`, `text`), also posted on the pull request.

1. Fetch `origin` and check out `input.pr.branch` at its remote head.
2. Fix every `blocker` and `major` finding, and each `minor` one that is in the spec's scope, through
   `spec-execute` with the finding as the fix in the developer's words. A finding that is wrong is
   declined in one line on the pull request naming the rule or fact that blocks it.
3. A fix that would change the approved spec's scope is not made: record it with `git-complete-pr`
   as `ai:manual`, naming the decision.
4. Otherwise run `git-finalize-pr` until it ends at an outcome label.

## Result

Status `done` with the pull request URL and its outcome label in `evidence`, or `failed` with
`failure.reason` and `failure.retryable`. Never merge, tag or release.
