# Changelog

All notable changes to Intelligence are recorded here.

Legacy Intelligence Sync history remains in its [archive](https://github.com/ainova-systems/intelligence-sync/blob/main/CHANGELOG.md).

## [0.30.8]

### Fixed

- On systems whose `awk` is mawk, the default on Ubuntu and Debian, a package alias declared by several packages is reported with exactly those package names, without a leading comma.

## [0.30.7]

### Changed

- A `sync --check` that renders compares the result without starting a process per generated file or link.

## [0.30.6]

### Fixed

- The Claude Code plugin asks for `intelligence upgrade` once a session when the CLI on `PATH` has no `sync --check`, instead of showing `Intelligence check failed`, and starts no sync with that CLI.
- The Claude Code plugin cancels a waiting retry once a check has a verdict, leaves a project lock that stays held to the regular five-minute check, and starts the retry pauses again after a sync.
- The Claude Code plugin no longer redraws for its spinner where it draws no line above the prompt, such as the VS Code extension.
- A command that waits for the project lock starts fewer processes for each look at it: usually one instead of three.

## [0.30.5]

### Fixed

- `sync --check` reports a generated link whose target differs only by trailing newlines, and keeps such link targets exact while it renders.
- `registry add` writes the new registry directly under the last one in `registries:`, above the blank lines and comments that follow the list.

## [0.30.4]

### Fixed

- `sync --check` waits up to ten seconds for a writer and checks the project after it acquires the lock.
- `init` uses plain hyphens in new manifest comments and preserves existing manifests.

### Documentation

- The skill conventions explain how to write required arguments, optional arguments and alternatives in `argument-hint`.

## [0.30.3]

### Changed

- Antigravity renders `tier: frontier` and `heavy` as `model: inherit`, so those agents run the model the session runs, such as Gemini 4 Neon or Carbon, where `pro` ran Gemini 4 Hydrogen in every session. To keep the earlier mapping, set `models.antigravity.frontier: pro` and `models.antigravity.heavy: pro` (decision 0035).

### Fixed

- A `models.antigravity` value other than `inherit`, `flash` or `pro` renders `inherit` and sync prints one `WARNING:` line per tier, instead of an agent Antigravity skips without a word.

## [0.30.2]

### Changed

- Codex renders `tier: frontier` and `heavy` as `gpt-6.3-astra`, the Astra model Codex now recommends. To keep the earlier one, set `models.codex.frontier: gpt-6.2-astra` and `models.codex.heavy: gpt-6.2-astra`.
- Copilot renders `tier: frontier` and `heavy` as `gpt-6.3-astra`, now generally available in Copilot. To keep the earlier one, set `models.copilot.frontier: gpt-6.2-astra` and `models.copilot.heavy: gpt-6.2-astra`.

## [0.30.1]

### Changed

- Codex and Copilot render `tier: frontier` and `heavy` as `gpt-6.2-astra` and `standard` as `gpt-6.2-sol`, the current GPT-6.2 models. To keep the earlier ones, set `models.codex.heavy: gpt-6-astra` and `models.codex.standard: gpt-6.1-sol`, the same for `frontier`, and likewise under `models.copilot`.

### Fixed

- Sync's report of `models:` overrides that differ from the defaults names the project's manifest, such as `intelligence.yaml`, instead of `config.yaml`.

## [0.30.0]

### Added

- `/intelligence-monitor-session` watches another Claude Code or Codex session working in the project, or analyses ended ones with `--closed`, records each problem it hits as a lesson record, and when it ends turns them into intelligence-layer proposals; accepted ones, or all of them with `--autofix`, go to `dev-deliver` (decision 0034).

## [0.29.0]

### Added

- `intelligence sync` ends with how long it took: `=== Sync complete in 12.4 sec ===`, or `=== Unchanged: no files needed updating, checked in 180 ms ===` when nothing needed rendering. `--compact` and `--check` print what they did before.

### Fixed

- A full sync no longer slows down with the square of the project's skill count while it names each skill in every skill tree; in a project with a hundred-odd skills that lookup took most of the sync's time.

## [0.28.0]

### Added

- `intelligence update --latest` without a package name moves every package past its range to the newest stable version in one plan and one confirmation, rewriting each requested range to `^<that version>`; a `ref:` pin follows its ref as in a plain update, the engine-content package is skipped, and the plan's outside-range summary names the command (decision 0032).

### Changed

- The Claude Code plugin's line above the prompt is one sentence naming Intelligence, such as `Intelligence needs a sync  1: Sync now` or `Checking Intelligence…`, in the default colors, instead of `intelligence: sync needed` in yellow or red; a failed check points to `/intelligence` for the reason (decision 0033).
- When the CLI on `PATH` is older than the project, the Claude Code plugin says so once a session in a toast instead of a red line above the prompt. Behind by a minor or patch it shows the sync verdict and offers `Sync now` as usual; only a newer major, which the CLI refuses, withholds the sync (decision 0033).
- Sync's search for unwired `rules/`, `agents/` and `skills/` directories no longer enters a directory the manifest's `ignore:` or `submodules:` lists, instead of walking it and dropping what it found, so a working temp folder or a scratch checkout listed there (`Temp`, `tmp/**`) no longer slows every full sync. An entry may end in `/**` or `/` and start with `./`, and matches as a `find` pattern.

## [0.27.0]

### Added

- Package rules, agents and skills can write `<package-dir>` for the root of the installed package they came from, such as `.intelligence/packages/@ainova-systems/core`, to point every tool at a file the package ships beside them, such as its `references/` folder; in a project's own artifact it renders as the content directory (decision 0030).
- Sync prints a `WARNING:` line for a project rule, agent or `SKILL.md` over its word budget in the authoring rule, and for its longest paragraph, list item or table row over 150 words; package sources are not measured.
- `intelligence status --check` names each package rule, agent or skill that a later source, the project's or another package's, overrides by name, with the package and its locked version, and every sync counts these hidden package copies in one `WARNING:` line; one project directory overriding another is not reported.
- `intelligence-review-context` check R9 flags a forked skill without `background: false` whose agent can edit.

### Changed

- The manifest comment `init` writes says that `package add` writes the `packages:` entry, instead of showing an example pinned to a release number that goes stale.
- `tier: frontier` renders `anthropic/claude-fable-5-2`, the current Fable, in OpenCode. To keep the earlier model, set `models.opencode.frontier: "anthropic/claude-fable-5-1"`.
- The `AGENTS.md` and `AGENTS.override.md` header adds `Install: npm install -g @ainova-systems/intelligence` after the sync command.
- `<package-dir>` is a reserved layout token: a source that used it as a placeholder writes `\<package-dir>` to keep it, and sync warns when a project source joins it to the text around it.

### Fixed

- For a target written without `output:`, `adapter list`, `adapter enable` and `status --check` name the paths sync writes, `.<adapter>` (`.agents/AGENTS.md` for `agents`), and the `.gitignore` lines follow them, instead of `AGENTS.md` or `.github` (decision 0031).
- A YAML comment after a `tier`, `access`, `effort` or `disable-model-invocation` value (`access: runner # note`) is no longer part of the value: the agent renders with `runner` access in every tool instead of full access, a skill's `context: fork # note` counts as forked in sync's warnings, and `disable-model-invocation: true # note` still gives Codex the policy that keeps the model from selecting the skill.
- A block list written at its key's own indent (`tools:` then `- Read`) is dropped with a key the Claude Code and Cursor agent transforms remove, and `targets:` / `exclude_targets:` written that way select adapters instead of being ignored.
- An agent without frontmatter renders its text unchanged in Claude Code and Cursor with no `model:` written into it, and Copilot and Codex no longer render the text after a later `---` pair as its body.
- Copilot's `applyTo:` and Pi's rules extension carry a scoped rule's patterns as every other tool reads them when `paths:` is a flow list (`["src/**", "lib/**"]`), a block list at the key's own indent, or a list holding a comment, where Copilot wrote `applyTo: ""`, Pi no patterns, and both stopped at a comment line or kept a trailing comment in the pattern; Codex's scoped-rule routing in `AGENTS.override.md` no longer shows a comment after a pattern.

## [0.26.0]

### Added

- `access: runner` for an agent that reads, searches and runs commands without edit tools, rendered in every adapter as the authoring conventions' access mappings list; `readonly` and `full` render as before (decision 0026).
- Sync prints a `WARNING:` line, with file and line, for an agent's `access:` value outside `full`, `readonly` and `runner`, which still renders as `full` in every tool.
- Sync prints a `WARNING:` line, with file and line, for a skill's `agent:` or `model:` without `context: fork` and for `tier:` on a skill; `intelligence-review-context` check R8 reads those warnings instead of running a command of its own.
- `-h` and `--help` print the usage of every command and subcommand and exit 0, and `intelligence help <command> [<subcommand>]` prints the same text; asking for help reads no project and writes nothing.

### Changed

- The `light` tier maps to Haiku by default: `haiku` in Claude Code and `anthropic/claude-haiku-5-5` in OpenCode. To keep the earlier model, set `models.claude.light: sonnet` and `models.opencode.light: "anthropic/claude-sonnet-5-5"` (decision 0029).
- Every `sync`, including `--compact`, `--check` and an unchanged run, prints a `WARNING:` line with the `claudeMdExcludes` entry for `.claude/settings.json` while Claude Code would load the always-on rules twice through `AGENTS.md`; the warning clears once the entry is added, and sync still never writes settings (decision 0025).
- A usage error prints the opening lines of the command's own usage text and points to `--help`, and `intelligence help <word>` exits 1 for a word that names no command, where it printed the top-level help.
- The manifest comment `init` writes lists `runner` among the agent `access:` values.

### Fixed

- Claude Code and Cursor agent files no longer carry a key twice when the source sets one the adapter writes: `model:` in both, `tools:` and `disallowedTools:` in Claude Code and `readonly:` in Cursor under an `access:` that writes them. The value derived from `tier:` and `access:` wins, and sync prints one `WARNING:` line per source file and key while that tool renders the agent.
- Claude Code and Cursor agent bodies keep lines that start with `tier:`, `access:`, `tools:` or `disallowedTools:`, such as a frontmatter example in a code block; only the frontmatter drops those keys.
- A rule without frontmatter keeps every `---` line in `AGENTS.md`, `AGENTS.override.md` and Copilot's always-on instructions; the text between its first two `---` lines, such as a YAML example, used to disappear.
- `status --check` no longer prints the `claudeMdExcludes` note for an `agents` target without an `output:`, which renders to `.agents/AGENTS.md`, a file Claude Code does not read.

## [0.25.3]

### Fixed

- The Claude Code plugin's `plugin.json` carries the project's `schema_version` instead of the CLI's version, so upgrading the CLI no longer makes `sync --check` report "sync needed" in an unchanged project (decision 0028).

## [0.25.2]

### Changed

- npm releases are published through npm trusted publishing from this repository's release workflow, with provenance and no long-lived npm token (decision 0027).

## [0.25.1]

### Changed

- The engine declares the layout tokens once, in `IS_LAYOUT_TOKENS`, and their expansion, backslash escape, quoted-value escapers and source warning all read that list.

### Fixed

- A layout token value holding a backslash, such as a content directory, renders as written; the backslash was read as an escape sequence and lost.
- Every sync warning about a source's frontmatter names the file by its repository-relative path, as the layout-token warning does, instead of its absolute path.

## [0.25.0]

### Added

- `status --check` notes a disabled adapter whose owned output is still on disk and names the `intelligence-manage-adapters` skill that reviews and removes it.
- `status --check` prints the `claudeMdExcludes` entry for `.claude/settings.json` that keeps Claude Code from loading the always-on rules a second time through `AGENTS.md` (decision 0025).
- A backslash keeps a layout token as written (`\<module>` renders as `<module>`), and sync prints a `WARNING:` line with file and line when a project source holds a token joined to the text around it or used as an XML element.
- `intelligence-learn-from-session` reconciles a folder of lesson records against the current sources, drops the records already applied, and drafts a sanitized upstream issue for a lesson about installed package content or the CLI.

### Changed

- `AGENTS.md` lists package artifacts by name instead of linking into the ignored `.intelligence/` store, where a link is dead in a fresh clone.
- `intelligence-sync` waits for its forked result (`background: false`), so its caller reads `IS_STATUS` in the same turn, and asks nothing: on a probable Intelligence defect it ends its result with the versions, the command, the expected and actual behavior and safe error text, plus an issue draft built from them, and files nothing. The opt-out questions are gone.
- `intelligence-review-context` runs as a forked `intelligence-architect` subagent and waits for it. It returns the punch-list with the items to decide and its recommendation; the caller passes the accepted items to `intelligence-update-context`, which runs the compaction checks they carry.
- `intelligence-learn-from-session`, `intelligence-update-context`, `intelligence-manage-adapters` and `intelligence-upgrade` no longer set `agent:`, which selects nothing without `context: fork`; they run in the conversation as before.
- Authoring size limits count words: `SKILL.md` 1,500, rule 2,000, agent 500, skill reference 3,000, and 150 for any paragraph, list item or table row. `intelligence-review-context` measures them and also flags a rule that repeats a gate, a name that collides with a package artifact or a tool's built-in command, and a skill's `agent:` without `context: fork`.
- The authoring conventions document `context: fork`, `background`, `agent` and `model` for skills and when to fork: a skill that works from files and arguments, asks nothing on the way and does heavy reading or judging forks and returns the person's decision with a recommendation, and a skill that works from the conversation or with the person stays inline. They keep `disable-model-invocation` for a skill that starts a named person's decision and say a Git worktree needs its own sync.

### Fixed

- The references no longer say Claude Code ignores `AGENTS.md`, or that Codex gives an `access: readonly` agent a read-only sandbox: Codex ignores `sandbox_mode` in a custom agent file, so the agent runs in the parent session's sandbox. The adapter change is decision 0026, accepted with the lowest priority and left for a later release.

## [0.24.0]

### Added

- Codex receives compact scoped-rule routing in `AGENTS.override.md`, including local rules, without generating instruction files inside application directories.

## [0.23.0]

### Changed

- Only `intelligence update` moves a project's `schema_version` and `@ainova-systems/sync` pin. `sync`, `sync --check`, `init` on an existing project, `package`, `source`, `adapter` and `registry` render or edit a project as committed: an older stamp within the same major prints one `WARNING:` line naming `intelligence update`, and a project that needs a migration first is refused with `needs-update`, exit 6. `update --apply` aligns in CI too (decision 0023).
- `status --check` reports an older same-major stamp as a note, and the Claude Code plugin shows `intelligence update` for a project that needs it.

### Fixed

- `intelligence.lock` keeps an updated package's entry where it stands instead of moving it to the end.
- A fresh clone whose lock pins an older `@ainova-systems/sync` without a commit names `intelligence update` instead of only asking for a valid lock.

### Breaking

- In a project stamped older than the installed CLI, `intelligence sync` leaves `git diff -- intelligence.yaml intelligence.lock` empty and prints `WARNING: project versions`; `intelligence update --apply` moves both files.
- `intelligence init --apply` in an existing Intelligence project leaves `schema_version` unchanged.
- CI no longer refuses `intelligence sync` of a project stamped an older minor or patch: it exits 0 with the warning.

## [0.22.1]

### Fixed

- `intelligence sync --check` without a record copies into its private project only the manifest, lock, package store, sources, project adapter folder and generated paths, instead of every top-level entry: a project with dependency and build trees beside its sources no longer copies gigabytes, outlives the Claude Code plugin's check timeout and starts the copy again every five minutes. An enabled project adapter, or a link on the way to a needed path, keeps the whole-project copy (decision 0018).
- A copy left by a check killed outright is removed when the project lock is next released or taken over.
- The sync cache record names files relative to the project and the CLI, and no longer includes the project's path, `PATH`, locale, bash version or umask: a sync or check started from another terminal, an editor plugin, a linked path or a `D:/` spelling of the same project now reuses the record instead of rendering again. Records written by an earlier CLI are ignored once (decision 0018).

## [0.22.0]

### Added

- `targets.claude.plugin: true` renders a Claude Code plugin into `.claude/skills/intelligence/`: a mod that runs `intelligence sync --check` when a session starts and every five minutes, shows the verdict in one line above the prompt while a check runs or something needs attention, with Claude Code's spinner and a `Sync now` button when a sync is needed, and nothing while the project is up to date, asks for a CLI upgrade instead when the CLI on `PATH` is older than the project, and adds `/intelligence [sync|check]`. The field takes `true` or `false`; omission or an empty value is `false`, and any other value refuses the sync and leaves every output as it was. The plugin's `version` is the engine version; the directory is ignored, snapshotted and checked like every other Claude output, and goes with the next sync after the flag does. A source skill that would render as `.claude/skills/intelligence`, in any letter case, refuses the sync while the flag is on. Needs the `intelligence` CLI on `PATH` and Claude Code 2.1.287 or later (decision 0022).
- `cli/tests/verify.sh` checks the plugin template with `node --check` and `claude plugin validate` in its `lint-engine` scope; a check whose tool is absent is printed as skipped, never as passed.

### Changed

- A command that finds the project lock held by `intelligence sync --check` waits for the check to finish, up to five minutes for each check, printing that it waits, instead of refusing at once. A check never waits in line: it refuses any holder at once, and a writer waits for each check it meets; a writing holder is still refused at once. Without this, the plugin's five-minute check would make a person's own `intelligence sync` fail whenever the two met (decision 0022).

## [0.21.0]

### Added

- Local rules, agents and skills: a `*.local.md` rule or agent and a `*.local/` skill directory in the content directory render only into outputs Git ignores, never into `AGENTS.md` or another tracked output, so every clone and CI render the same committed files; `.environment.local.md` renders as `environment` (decision 0021).
- `intelligence init` writes `<content-dir>/rules/*.local.md`, `<content-dir>/agents/*.local.md` and `<content-dir>/skills/*.local/` into the managed `.gitignore` block, and `status --check` reports one missing.
- `status --check` names a rule, agent or skill with a local name that Git tracks in any project-owned source: `.gitignore` never applies to a tracked file, so Git would share what sync renders only into ignored output.
- `targets:` and `exclude_targets:` in a rule's, agent's or `SKILL.md`'s frontmatter select the adapters it renders for: adapter ids and the group `committed` (every output Git tracks), in the list syntax `paths:` takes. `targets: []` renders nowhere, an unknown id or a local artifact naming a committed output refuses the sync, and both fields are removed from every generated copy (decision 0021).
- An always-on rule `AGENTS.md` does not carry — a local one, or one whose targets leave `agents` out — reaches each tool through its own channel: Cursor `.mdc` with `alwaysApply: true`, Copilot `.instructions.md` with `applyTo: "**"`, Antigravity `trigger: always_on`, Pi's rules extension, and Codex `AGENTS.override.md`, which holds all of `AGENTS.md` plus those rules, is ignored, and exists only while such a rule does (decision 0021).
- Sync prints a `WARNING:` line when `AGENTS.md` or `.agents/skills/` delivers a local or targeted artifact to an enabled tool outside its targets, and when a tool in its targets has no channel for it — OpenCode for an always-on rule outside `AGENTS.md`.

### Changed

- `AGENTS.md`, every built-in adapter and the adapter template read sources through one catalog (`source_artifacts_var`): an artifact is named without a leading `.`, `.md` and a trailing `.local`, so a dotfile source renders in every adapter under that name, not only in `AGENTS.md` (decision 0021).
- A skill a later source overrides is replaced whole in every skill tree; its earlier version's resources no longer merge into the copy.
- Two artifacts with one name in one source directory (`x.md` beside `.x.md`), and a local and a non-local artifact with one name in any sources, refuse the sync before any output is touched, naming both files.
- Pi's scoped-rule extension lists rules in byte order, as `AGENTS.md` does, instead of the locale's glob order.
- The Codex contract manages and ignores `AGENTS.override.md`; with Codex enabled, run `intelligence init` once to add the pattern.

### Fixed

- `AGENTS.md` listed and inlined a same-named rule, agent or skill once per source while every other adapter rendered only the later one; it now applies the same override (decision 0021).
- A rule or agent that is a symlink to a file is listed in `AGENTS.md`, as every other adapter already rendered it.

### Breaking

- [ ] No source directory holds two artifacts whose names differ only by a leading `.` or a trailing `.local`, and no artifact name is both local and committed across the sources: `intelligence sync` succeeds.
- [ ] No file Git tracks in a project source is a rule or agent named `*.local.md` or a skill directory named `*.local/`: such a file now renders only into ignored output and leaves `AGENTS.md`. Rename it to keep it shared, or `git rm --cached` it to keep it on one machine.
- [ ] The CLI-managed block of `.gitignore` lists `<content-dir>/rules/*.local.md`, `<content-dir>/agents/*.local.md` and `<content-dir>/skills/*.local/`, and `AGENTS.override.md` when Codex is enabled — run `intelligence init` to apply it.
- [ ] `intelligence status --check` exits 0.

## [0.20.0]

### Added

- `intelligence sync --check` reports whether sync would change any generated file and changes none: one `IS_STATUS` line, exit 0 when generated files are up to date and 2 (`out-of-date`) when sync would change them or the project needs alignment, which it never applies. A record from an earlier sync or check by the same CLI answers without rendering and names what changed; otherwise the check renders in a private project copy and compares every generated path without touching the live output. `--check --force` always renders (decision 0018).

### Changed

- An unchanged `sync` starts far fewer processes: one walk and one hash batch fingerprint the CLI, sources and generated files; the package descriptor, manifest and lock are read once; and `sync` runs in the dispatcher's own bash. On Windows/Git Bash a cache hit on this repository's project dropped from a median 3.9 to 0.74 seconds with the same output. Cache records from earlier versions are ignored, so the first sync after upgrading renders once.

- Every warning sync and the CLI print is a `WARNING:` line, so `sync --compact`, its unchanged-run replay and `init` keep it — the frontmatter lint's "will be REJECTED at load time" included (#51).
- A symlink in a skills source whose target stays inside that source is rendered as regular files in every skill tree, with quoting, effort and the Codex invocation policy applied; a link that escapes its source, dangles or loops is left out of every output with one `WARNING:` naming the skill and the link. Claude Code, Cursor and Copilot no longer receive raw links, and a skills source directory that is itself a symlink is read everywhere (decision 0017, #44, #47).

### Fixed

- `sync --check` preserves hand-edited source lists while restoring the package store and forwards complete renderer warnings to stderr.
- Private check copies preserve relative external adapter inputs and exact-root links while keeping generated link spelling significant.
- Checks detect generated-byte changes behind accepted directory-link output roots without changing the live target.
- A configured source with a trailing slash no longer emits a false not-synced warning.
- Source paths ending in a slash no longer prevent sync cache hits.
- The sync-cache failure-injection fixture supplies a valid partial file list under mawk.
- `sync --check` compares generated asset links without dereferencing them and detects link-to-file changes even when the bytes match.
- `sync --check` renders in a private project copy so concurrent edits to the live outputs are preserved.
- Preserved hand-written files inside managed directories no longer make `sync --check` report generated changes.
- An inherited `IS_SYNC_CHECK` no longer turns a plain `sync` into a check.
- The CLI finds its engine when invoked through an absolute path with doubled slashes.
- In-process manifest writes invalidate the engine's cached manifest view, and CLI list reads share the engine cache helper.

## [0.19.0]

### Added

- Agents and skills accept a tool-neutral `effort:` — `low`, `medium`, `high`, `xhigh`, `max` or `ultra`. Claude Code agents and skills receive it as `effort:` (`ultra` becomes `max`), Codex agents as `model_reasoning_effort`, and the shared `.agents/skills/` tree keeps it as written; Copilot, Cursor, OpenCode, Antigravity and Pi receive no effort key (decision 0015).
- An `effort:` off that scale prints a `WARNING:` line naming the source file and the value, also under `sync --compact` and `init`, renders as absent and leaves sync successful; an empty `effort:` is absent without a warning.
- `targets.copilot.commit_output: true` keeps generated Copilot output tracked for Copilot on github.com (decision 0020).
- `sources:` names a package's directory by the package as well as by its store path: `@scope/name/<dir>` for a package `packages:` declares, and `<alias>:<dir>` through the alias that package declares. Both render exactly as the store path. The CLI still writes store paths and rewrites no entry: wiring leaves a directory a section already names in any spelling where it stands, and `package remove` removes the package's entries in every spelling. An `@scope/name/…` entry for an undeclared package stays an ordinary path, which `status --check` now judges like any project directory. A CLI `0.18` or earlier reads a reference as a path that does not exist and skips it (decision 0019).
- `intelligence package alias <@scope/name> <alias>` and `package add --alias <alias>` set the alias a package declares, `package alias <@scope/name> --remove` drops it, and `package list` shows it. Both refuse a malformed alias or one another package declares, and refuse to remove or replace an alias `sources:` still uses, naming the entries.
- `sync` skips a reference that names nothing — an alias no package declares or two packages declare, or a `<dir>` that is empty or leaves its package — with a `WARNING:` line naming it, and `status --check` reports it, a malformed or shared alias, and a section that lists one package directory under two spellings. `source add` and `source remove` refuse a reference, naming `intelligence package`, and take any spelling of a package's directory as a `--before` / `--after` anchor.

### Changed

- A tier no longer sets a reasoning effort in any tool. Codex agents without `effort:` no longer get a tier-derived `model_reasoning_effort` (`xhigh` for `frontier`, `high` for `heavy` or no tier, `medium` for `standard`, `low` for `light`), so Codex's own setting applies and `frontier` and `heavy` render identical Codex agents.
- Generated Copilot output is gitignored by default, as Cursor's and Claude Code's is: `.github/instructions/`, `.github/prompts/`, `.github/agents/`, `.github/skills/` and the legacy `.github/copilot-instructions.md`. `.github/` itself, workflows and templates stay tracked.
- `status --check` also reports a Copilot line that `commit_output: true` withdraws but `.gitignore` still holds, and every Git-policy finding that `intelligence init` repairs names it as the fix.

### Fixed

- `status --check` no longer reports `.gitignore` patterns as missing when the file has CRLF line endings on Linux and macOS; it decides presence the way the `.gitignore` writer does, so `intelligence init` clears the finding (#45).
- `update` keeps a package's `sources:` entries where they stand. It removed them and wired them first again, so updating one of two packages moved it ahead of the other and reversed which package's same-named files won.
- An entry in `sources:`, `ignore:` or `submodules:` followed by a `# comment` reads without the comment, and without whitespace outside its quotes. The comment was read as part of the path, so sync skipped that source without a word and `status --check` refused the `#`; a `#` inside quotes is still part of the value, and the `source` and `package` commands read entries the same way.

### Breaking

- [ ] Every Codex agent that should keep a reasoning effort states it as `effort:` in its source; after sync, `.codex/agents/*.toml` carries `model_reasoning_effort` only for agents whose source sets a valid `effort:`.
- [ ] Unless `targets.copilot.commit_output: true`, the CLI-managed block of `.gitignore` lists `.github/instructions/`, `.github/prompts/`, `.github/agents/`, `.github/skills/` and `.github/copilot-instructions.md` — run `intelligence init` to apply it.
- [ ] Unless `targets.copilot.commit_output: true`, `git ls-files .github/instructions .github/prompts .github/agents .github/skills .github/copilot-instructions.md` prints nothing — run the `git rm --cached` commands `intelligence init` prints, and commit.
- [ ] `intelligence status --check` exits 0.

## [0.18.1]

### Changed

- On Windows, `bash cli/tests/verify.sh` runs its scope in WSL when a distribution can, so the suites finish in minutes instead of close to an hour under Git Bash; `INTELLIGENCE_VERIFY_NATIVE=1` keeps Git Bash (decision 0014).

### Fixed

- A skill with `disable-model-invocation: true` whose own `agents/openai.yaml` sets no invocation policy gains `policy.allow_implicit_invocation: false` in `.agents/skills/`, with every other line kept; sync refuses a file that sets it otherwise, or not as a plain boolean directly under `policy:`, naming the skill. Codex could still select such a skill on its own.
- Sync warns when a `SKILL.md` or an owner-only skill's `agents/openai.yaml` is a symlink, since no Codex invocation policy is derived or enforced through it.
- Sync warns once per tool and tier when an agent's `tier` resolves to no model — no built-in default and no `models.<tool>.<tier>` override, a typo as a rule — instead of rendering an empty `model` in silence (#39).

## [0.18.0]

### Added

- Agents accept `tier: frontier` above `heavy`: `fable` for Claude Code, `gpt-6-astra` with `model_reasoning_effort = "xhigh"` for Codex, `gpt-6-astra` for Copilot, `anthropic/claude-fable-5-1` for OpenCode, `pro` for Antigravity and `inherit` for Cursor (decision 0013).
- Sync writes Codex's `agents/openai.yaml` with `allow_implicit_invocation: false` beside every skill in `.agents/skills/` whose frontmatter sets `disable-model-invocation: true`; a skill's own `agents/openai.yaml` is kept.

### Changed

- Codex and Copilot default to GPT-6: `heavy` is `gpt-6-astra`, `standard` is `gpt-6.1-sol` and `light` is `gpt-6-luna`.
- OpenCode defaults to `anthropic/claude-opus-5-5` for `heavy` and `anthropic/claude-sonnet-5-5` for `standard`.
- `light` no longer uses the retiring Haiku 4.5: Claude Code gets `sonnet` and OpenCode `anthropic/claude-sonnet-5-5`.
- Cursor's `light` default is `inherit`; `fast` is no longer a documented model value.
- `intelligence-upgrade` and `intelligence-manage-adapters` run only when the owner invokes them, and `intelligence-operator` no longer preloads them, so a forked sync never previews an update or inspects adapters on its own.

### Fixed

- A Codex agent without a `tier` gets `model_reasoning_effort = "high"`, matching the `heavy` model it resolves to; it received `medium`.

## [0.17.3]

### Fixed

- `sync` restores a package whose store copy is not the commit `intelligence.lock` pins. A pull or branch switch that moved the lock left the ignored store on the old commit, and every later sync rendered the stale content. The store now records the lock row each package was installed from, and a package without a matching record is fetched again; a store written by an earlier CLI is fetched once.
- `status --check` reports the commit the store holds and fails when it differs from the lock or is unrecorded. It printed the lock's SHA and called a stale package good.

## [0.17.2]

### Changed

- A full `sync` starts far fewer processes, which on Windows/Git Bash is where its time went. The engine runs its `find`/`sort` source enumeration once per section instead of once per caller, and reads manifest lists, model tiers, the schema stamp and the engine version in single passes. Lifecycle preflight reads every package's fields in one pass. After rendering, the input recheck and the output fingerprint run side by side. Generated output, diagnostics and exit codes are unchanged.
- Built-in adapters render concurrently where their contracts allow it: adapters sharing a managed directory run in order together, and an adapter starts after every target it `requires`. Rollback snapshots and the post-render reports overlap as well. Output still prints in adapter order and a failure restores every path with the same status; a project adapter keeps the render serial, and `INTELLIGENCE_SYNC_SERIAL=1` restores the serial order for any run.

### Fixed

- Only one command writes a project at a time. Two overlapping runs of `sync`, `update`, a package operation or an adapter change — two terminals, or an editor task beside a commit hook — interleaved their writes into the same store and outputs and both reported success; the second now refuses and names the running one. A lock is taken over only once no process its holder started is still running.
- Converting a legacy project whose content lives in a directory other than `intelligence/` — `Intelligence/`, for example — records that directory as `project.intelligence_dir`. The default pointed `AGENTS.md`, output protection and project adapters at `intelligence/`, which only a case-insensitive filesystem confused with the real directory.
- The Claude Code and Cursor summaries print `Rules: 21`, where macOS `wc` padded the counts with spaces.

## [0.17.1]

### Fixed

- Normal `sync` reports work immediately, streams renderer progress and separates cached diagnostics from a clear unchanged result.
- Unchanged-sync fingerprinting reuses open output streams instead of reopening temporary files for every path, reducing local filesystem overhead while still checking file contents.

## [0.17.0]

### Added

- Unchanged local `sync` verifies inputs and outputs, then skips rendering, output snapshots and repository discovery; `sync --force` regenerates outputs and refreshes diagnostics.
- An `owned` output path is exclusive across enabled adapters. Two adapters claiming the same path, or one nested inside another's, are refused by `sync`, `adapter enable` and `status --check`. Pointing Codex at `.agents` used to let it prune Antigravity's generated agents while both runs reported success, and a filtered `sync <adapter>` prunes those paths without ever loading the adapter whose output it destroys. Two `managed` claims on one path stay legal — that is how `.agents/skills` is shared.
- `sync` warns when generated context lands where no tool reads it: a `targets.antigravity.output` outside `.agents`, whose paths Antigravity fixes and does not configure (the warning also names an earlier `.agents/` copy still on disk, because that copy is what the tool keeps loading), and a `targets.agents.output` away from the workspace-root `AGENTS.md` while adapters that skip always-on rules depend on it carrying them.
- The Antigravity adapter reports a scoped rule that renders past the 12,000-character limit its documentation states. `targets.antigravity.warn_rule_limit` accepts `true` or omission for that limit, another positive character count, or `false`.

### Fixed

- Antigravity rule-limit warnings measure the final rendered override instead of adding the sizes of same-named rules from earlier sources.
- Onboarding quarantines `.antigravity.md` beside `GEMINI.md`, and `init` detects Antigravity from it. The Antigravity CLI reads that workspace-root file ahead of `GEMINI.md`, which already outranks `AGENTS.md`, so one left in place silently overrode every synced rule.
- A readonly Antigravity agent lists only tool names the vendor documents: `view_file` and `grep_search`. It also carried `search_web` and `read_url_content`, which no Antigravity page names, and the vendor warns that an unmapped or misspelled tool name may hang the subagent process.
- A rule body line starting with `paths:` reaches Antigravity and Cursor output unchanged. The frontmatter rewrite ran over the whole file, so a rule documenting rule syntax had its own example silently turned into `globs:`.

## [0.16.1]

### Fixed

- Alignment now collapses the duplicate `!<dir>/` negations an older CLI appended: a project initialized under `0.12.0` or earlier converges on one copy of each line instead of keeping one chain per run it made.
- Stopped the ignore files growing on every alignment in a CRLF checkout: a line was matched with its carriage return attached, so on Linux and macOS every existing line looked absent and an LF copy was appended. Presence now ignores the CR, and an append uses the ending the file already has.
- The `.gitignore` rewrite preserves what it does not own — lines above the policy's header, CRLF line endings, and a missing final newline.

## [0.16.0]

### Added

- Added `intelligence source add|remove|list` for the project's own `sources:` entries. `add` appends by default; `--first`, `--last`, `--before <entry>` and `--after <entry>` place an entry explicitly, and every mutation prints the resulting order.
- `source add` refuses an entry the engine cannot render: absolute, leaving the repository, under the CLI-managed store, unquotable in YAML, or the repository root. A missing directory is a warning, not a refusal.
- `status --check` reports such an entry in an existing manifest, through the same classifier `source add` refuses with.
- Spellings of one directory became one entry: `./x/`, `x/.` and `x/./y` normalize before an entry is stored or compared.
- The unsynced-directory warning names `intelligence source add` instead of asking for a hand edit of the manifest.

### Fixed

- Made the sources presence check exact and section-scoped: one directory may now serve two sections, and a bare `- docs/api` entry no longer blocks adding `docs`.
- A manifest edit that cannot be placed now refuses and leaves the file untouched, instead of aborting mid-command and leaving a staged `.cli.tmp` behind.

## [0.15.0]

### Changed

- Consolidated the shipped catalog from twelve skills to seven with shared context authoring, session learning, review and compaction, and adapter management; moved adapter implementation to the repository-only `dev-build-adapter` skill.
- Renamed the version-management skill to `intelligence-upgrade` to distinguish it from `intelligence-update-context`; CLI command names are unchanged.

### Breaking

- [ ] Project invocations, links, agent bindings, and deliberate overrides use the [new skill names](docs/skills.md#migrating-from-the-twelve-skill-catalog); obsolete generated names are absent after alignment and sync.
- [ ] Enabled outputs contain the seven shipped skills and their bundled references; `intelligence status --check` succeeds.
- [ ] Custom-adapter implementation workflows use the public adapter guide or a project-owned workflow; the shipped package no longer includes an adapter-development skill.

## [0.14.0]

### Added

- The update plan now reports what a package's range excludes: when the remote carries a newer stable version outside it, the package's line names that version and the command that follows it, and a separate counter keeps it out of the applicable-update count. A caret on a pre-1.0 package holds the minor, so a project could sit on `0.4.x` while `0.6.1` shipped and every plan still read "up to date".
- Added `intelligence update <@scope/name> --latest`: it moves one named package to the newest stable version and rewrites its requested range to `^<that version>`, sharing the plan's preview/ask/apply modes. It requires the package to be named, refuses a `ref:` pin and the engine-content package, and records the widened range only after the new content is installed and wired.
- Documented how to choose a package range and when to cross one in the shipped conventions.

### Fixed

- Stopped a truncated source enumeration from rendering an incomplete file and reporting success: the list of rules, agents and skills is assembled in the calling shell instead of being streamed out of a process substitution, whose writer's exit status was discarded, and the remaining pipeline is status-checked. An interrupted pipe write dropped entries silently, so an adapter wrote a short `AGENTS.md` and the run still ended `IS_STATUS=ok`; such a failure now refuses, names the directory it could not enumerate, and leaves the previous output restored.

## [0.13.0]

### Added

- Added `intelligence upgrade [--next] [--preview|--apply]`: it checks the CLI's npm channel (`next` for a prerelease or with `--next`, otherwise `latest`), prints `installed -> available` with the exact install command, and on approval replaces the installation it runs from at exactly that version, passing npm the prefix its own location and npm's shim prove, then confirms the result through the new launcher; a source checkout, an `npx` run, a linked checkout, a project dependency, another package manager's store or any other layout is refused before any network call, with the command that upgrades it where it lives.

### Changed

- The `update` plan and the newer-schema messages now name `intelligence upgrade` (with `--next` for a prerelease line) instead of a raw `npm install -g` command, the plan asks the registry in the same global configuration the install will use, and it no longer proposes a downgrade when the installed CLI is ahead of its channel; the update meta-skill runs `upgrade` after approval.
- The npm launcher exports the installed package name, shim name and launcher path beside its version, so `update` and `upgrade` address the package that is actually installed and nothing in `cli/` names it.

## [0.12.1]

### Fixed

- Stopped `.gitignore` growing by one line on every project alignment: the re-inclusion repair probed the parent directory, which the policy's own `dir/*` ignore matches, so it re-appended a negation that was already last. It now probes the include target and only moves the negation chain when the chain is not already at the end of the file.

## [0.12.0]

### Added

- Added the built-in `antigravity` adapter: path-scoped rules become `.agents/rules/*.md` with `trigger: glob`, agents become `.agents/agents/*.md` subagents, and skills join the shared `.agents/skills/` directory while `AGENTS.md` keeps carrying always-on rules.
- `init` now detects Antigravity from `GEMINI.md` or an existing `.agents/rules`, `.agents/agents` or `.agents/workflows` directory, and preserves `GEMINI.md` in the onboarding backup before quarantining it.
- Added the `go-api-with-antigravity` example and its adapter assertions to the example smoke matrix.

### Changed

- `init` now treats only `.agents/skills` as a Codex marker instead of the whole `.agents/` root, so an Antigravity-only workspace no longer enables Codex as well.

## [0.11.9]

### Fixed

- Rejected malformed lock structure and invalid source identities before lifecycle writes or previews, including installed stores; status and package reports now mark invalid locked content as unchecked while independent diagnostics remain available.
- Unified lock validation and reads, preserved escaped values through repeated rewrites, and removed per-field parsing processes from validation.
- Refused legacy mirrors without valid recorded SHAs before conversion writes while preserving offline conversion of valid stamped mirrors; documented recovery for damaged locks.

## [0.11.8]

### Fixed

- Restored packages from their exact locked commits after branches or tags move, refused unavailable or invalid commit identities without rewriting the lock, and made the offline development-bundle verification exception explicit.
- Preserved normalized checkout bytes when acquiring explicit commit refs under inherited Git settings.

### Changed

- Rebuilt the roadmap around safe skill imports, marketplace formats and focused adapter growth, accepted the importer/output-adapter boundary, and added official references for supported adapters.

### Added

- Added the repository-local `dev-run-roadmap` skill to deliver one roadmap batch through a merge-ready PR, with explicit owner approval for merge and release.

## [0.11.7]

### Changed

- Let a CLI older than the project keep working when `schema_version` is ahead by a minor or patch version: every project-aware command prints one warning naming both versions and proceeds, `status --check` reports the state as a note, and nothing restamps the project or re-pins its engine content downward. Only a newer major version is still refused with `ahead-of-engine` and exit code 4.

## [0.11.6]

### Fixed

- Resolved a `ref:`-pinned package against its remote commit during `intelligence update`, so a branch or `HEAD` pin follows upstream instead of reporting "up to date" forever while a fresh clone's frozen restore refused it as moved.
- Reported an unreachable remote or a ref deleted upstream as unchecked rather than up to date, and a `ref:` naming a commit as a pin that cannot move.

### Changed

- Printed the resolved commit beside a `ref:` pin in `intelligence package list`, `intelligence status --check` and the update plan.

## [0.11.5]

### Fixed

- Warned when a Codex-enabled `AGENTS.md` exceeds its project-instruction byte threshold, including during compact syncs, with one manifest field that accepts `false` to disable the warning or a positive byte count to change its trigger.
- Resolved default, directory and file forms of the shared agents output through one path rule, and stopped omitted target fields from borrowing values from the next manifest target.

### Added

- Reported always-on and custom source-context byte totals, file counts, and the rendered `AGENTS.md` size after every successful sync, including compact mode.
- Added a recommended 32 KiB `AGENTS.md` budget to the intelligence-layer audit.
- Added `/intelligence-compact-context` for approval-gated semantic compaction of rules, agents, and skills using scope, ownership, and progressive disclosure before prose shortening.

## [0.11.4]

### Changed

- Batched the sync engine's per-file processing into one awk pass per adapter section, cutting process count from O(files × adapters) to O(adapters); a full multi-adapter sync on Windows dropped from minutes to seconds and generated output stayed byte-identical.
- Cached manifest section and target parsing for the duration of a sync run, and memoized repeated output-path validations.
- Shared `.agents/skills/` content is now copied once per sync; the Codex, Pi and opencode adapters replay the first population instead of re-copying every skill.
- Pruned the unsynced-directory scan so it no longer walks `.git`, `node_modules`, `vendor`, `dist` or generated tool outputs.

## [0.11.3]

### Fixed

- Advanced stale npm `next` tags with stable releases without replacing a newer preview line.

## [0.11.2]

### Changed

- Made stable npm installation the documented default while keeping `next` for prerelease testing.

### Fixed

- Preserved multiline target header block scalars when enabling an adapter missing from the manifest.

## [0.11.1]

### Changed

- Quarantined backed-up legacy root instructions before the first render; failed or interrupted sync restores them exactly.
- Added consent-gated, sanitized GitHub issue drafting to `/intelligence-sync`, with session, personal, project-local, or team opt-out scope.

### Fixed

- Made settings reinclusions effective after pre-existing broad tool-directory ignores and made `status --check` detect overridden rules.
- Stopped suggesting `git rm --cached` for legacy paths already quarantined as worktree deletions.
- Made npm package smoke fail if repository-only CLI tests enter the published tarball.
- Made repository purity require the committed `AGENTS.md` entry point explicitly.

## [0.11.0]

### Breaking

- [ ] Project automation uses only `init`, `sync`, `update`, `package`, `adapter`, `status`, and `registry` lifecycle commands.
- [ ] The project has a root `intelligence.yaml`; the legacy nested `config.yaml` and vendored engine are gone.
- [ ] `intelligence.lock` is committed and `.intelligence/` is gitignored.
- [ ] The manifest uses `packages:`; no legacy `packs:` entries or mirrors remain.
- [ ] Each manifest package stores only requested `version` or `ref`; resolved source details remain in `intelligence.lock`.
- [ ] The manifest has one top-level `schema_version` and no obsolete `sync_version` key.
- [ ] `schema_version` and the exact `@ainova-systems/sync` pin match the installed CLI engine.
- [ ] Package artifacts use `<content-dir>` and adapters use `IS_CONTENT_REL`; no `<umbrella>` or `IS_UMBRELLA_REL` tokens remain.
- [ ] `intelligence sync` followed by `intelligence status --check` succeeds.

### Added

- Added versioned adapter contracts for owned, shared, legacy, preserved, required, ignored, and tracked paths.
- Added initial-onboarding backup manifests so recovery skills can distinguish original files from generated output.
- Added `/intelligence-learn-from-repository` for approval-gated repository onboarding after initialization or legacy conversion.
- Added the `@ainova-systems/intelligence` npm CLI with seven public lifecycle commands.
- Added root manifests, committed package locks, and restorable gitignored package stores.
- Added `intelligence init` as the single entry point for new setup, legacy Intelligence Sync conversion, project alignment, restoration, and first sync.
- Added `intelligence sync` restoration of a missing package store from the committed lock before rendering adapters.
- Added `intelligence update` plans covering the installed CLI, project schema/content, and package ranges.
- Added `update --preview`, interactive confirmation by default, and `update --apply` for non-interactive application.
- Added `package add|remove|list|search` for the complete package lifecycle.
- Added `adapter list|create|enable|disable|remove` for built-in and project-owned adapters.
- Added `status` for a quick project summary and `status --check` for deep consistency checks.
- Added registry-only name resolution through the manifest's ordered trust list and explicit `github:` or `git+` sources.
- Added stable-tag semver resolution, exact locks, offline bundled sync content, and frozen SHA verification during restore.
- Added npm publishing gates, cross-platform package smoke tests, and five hermetic CLI test suites.

### Changed

- Made multi-adapter sync transactional; a failure restores every selected adapter path to its exact pre-sync state.
- Split learning by lifecycle: `/intelligence-learn-from-repository` owns onboarding; `/intelligence-learn-from-context` captures later session lessons.
- Preserved custom root `AGENTS.md` in the initial backup and linked it from generated onboarding context until migration finishes.
- Added visible start/completion progress around init's compact sync, then printed adapter, Git policy, learning, and starter-package guidance.
- Ordered starter-package installation before repository learning and added package/project duplicate review.
- Kept newly enabled adapters inside the visible target list, before following commented manifest sections.
- Made repository learning migrate legacy root instructions into project-owned rules instead of preserving parallel entry points.
- Preserved existing AI instruction paths before first sync and restored format-aware, approval-gated onboarding migration guidance.
- Restored legacy tool-marker detection for `.cursorrules`, `.agents/`, and Copilot instruction, agent, and skill paths.
- Added `sync --compact`, which prints final status on success and full diagnostics on failure.
- Changed npm publication to run only when a matching tagged GitHub Release is published from `main`.
- Renamed the early CLI manifest schema stamp from `sync_version` to `schema_version`; `intelligence init` aligns RC manifests automatically.
- Reduced every manifest package entry to requested `version` or `ref`; resolved URL/path, tag/ref, and SHA now live only in `intelligence.lock`.
- Separated the products: `ainova-systems/intelligence-sync` archives legacy Intelligence Sync; `ainova-systems/intelligence` contains Intelligence.
- Consolidated package, adapter, project-state, conversion, alignment, and restore operations behind the seven lifecycle commands.
- Made mutating project-aware commands align older Intelligence schema and sync content before continuing.
- Made CI refuse tracked auto-upgrades and direct users to run `intelligence init --apply` locally, review, and commit the result.
- Made registries the only package-name resolver; the CLI has no built-in catalogue or name-to-GitHub guessing.
- Kept all engine meta-skills, including `intelligence-sync` and `intelligence-update`, in the CLI-installed sync package.
- Reduced meta-skills to CLI interpretation, changelog verification, and external tool-format judgement.
- Separated executable code in `engine/` from installable content in `packages/sync/`; projects contain no engine scripts.
- Removed legacy Intelligence Sync packs, mirrors, engine-side fetching, `update.sh`, migration chain, layout branches, and vendored compatibility jobs.

### Security

- Added Intelligence exclusions to existing publisher/build ignore files and exact untrack commands for Git-indexed ignored paths.
- Refused adapters with missing, malformed, unsupported, or unsafe ownership contracts before enable or sync.
- Validated package names, source URLs, refs, paths, and dispatcher command names before filesystem or Git operations.
- Staged package changes and project conversion before replacing live state; locked restoration refetches and verifies SHAs.
- Added containment checks, unpredictable temporary paths, YAML escaping, interrupt rollback, and fail-closed source validation.

### Fixed

- Excluded init-owned `_backup/` paths from unsynced-source warnings.
- Fixed tilde ranges, annotated-tag resolution, empty lockfile paths, and comment-preserving manifest edits.
- Fixed stale package sources during update, registry repoints under unchanged tags, and partial package replacement.
- Fixed package/project source precedence so project artifacts override same-named package artifacts.
- Fixed project-conversion rollback of `.gitignore` and preview handling without mutating the live legacy project.
- Fixed legacy conversion to reject conflicting Intelligence state and roll back every failure before verified sync.
- Fixed lifecycle alignment to refuse a missing package lock instead of creating a partial replacement.
- Fixed explicit `init --apply` alignment under CI and filtered sync of disabled adapters.
- Added committed locks to runnable examples so smoke tests exercise frozen store restoration directly.
