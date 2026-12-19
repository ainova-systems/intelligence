---
description: Repository configuration the dev- and git- pack rules and skills resolve before auto-detecting
---

# Project Profile

Values verified against `.github/workflows/`, `CONTRIBUTING.md`, `npm/package.json`,
`engine/VERSION` and the commit history. Skills read this first and only
auto-detect what is absent. The Operator keys are the operator-development pack's
(`templates/operator-project-profile.md`); `operator/root.md` says what they run.

## Branching

- default_branch: main
- integration_branch: none
- branch_prefixes: feature/, fix/, ci/
- update_strategy: merge
- protected_branches: main

## Commits

- commit_style: pack-default
- reference_ids: none
- artifact_language: english

## Verification

- typecheck: none
- lint: bash cli/tests/verify.sh lint
- test: bash cli/tests/verify.sh tests
- verify: bash cli/tests/verify.sh
- coverage_gate: none

## Workspace

- handoff_dir: auto

## Delivery flow

- worktree_policy: never

## Pull requests

- platform: github
- cli: gh
- pr_target: auto
- merge_method: squash
- auto_open_pr: true
- pr_template: auto
- pr_risk_size: off
- pr_risk_globs: none
- delete_local_branch: true
- delete_remote_branch: false
- post_merge: none

## Releases

- release_flow: tag-on-default
- changelog: assembled
- changelog_pending: exact-version
- release_detection: published-github-release
- release_cut: release-pr
- release_artifact: github-release
- release_notes: changelog-section
- tagger: maintainer
- version_source: engine/VERSION
- tag_format: vX.Y.Z

## Documentation

- specs_dir: changes
- spec_archive_dirs: docs/specs
- spec_archive: none
- spec_grouping: year-quarter
- spec_folder: date-id
- spec_min_level: none
- features_dir: none
- rules_dir: none
- decisions_dir: decisions
- adr_naming: numbered
- execution_mode: supervised
- approval: implicit
- execute_through: pr

## Tracker

- tracker: github
- tracker_cli: gh
- tracker_item_ref: #123

## Operator

- operator_config: operator/config.json
- operator_discover: node operator/discover.mjs
- forge_cli: OPERATOR_CONFIG=operator/config.json node .intelligence/packages/@ainova-systems/operator-development/skills/operator-contract/scripts/forge-github.mjs
- qa_status: none
- flow_plan: spec-plan
- plan_review_skill: operator-judge-plan
- plan_review_rounds: 2
- product_review_skill: dev-review-product
- ux_review_skill: none
- judge_runner: none
- pr_success_factors: ai:verified, ai:reviewed, ai:approved
- max_pr_rounds: 2
- verify_section: Manual Verification
- qa_checks: none
- digest_exclude: none
