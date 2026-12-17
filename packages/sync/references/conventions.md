# Intelligence Authoring Conventions

Intelligence stores project-owned AI rules, agents and skills as tool-neutral Markdown. The CLI installs shared packages, and the sync engine renders each enabled target's native files.

## Choose the right artifact

| Type | Intent | Loading | Content |
|---|---|---|---|
| **Rule** | The model respects a constraint or convention | Automatic: always-on or path-scoped | Required patterns, invariants, architecture and examples |
| **Skill** | The model performs a procedure | Explicit invocation | Ordered steps, decisions and verification |
| **Agent** | The model adopts a role or expertise boundary | Explicit selection or skill binding | Expertise, boundaries and build/verify behavior |

Use these tests:

- “The model should consider this during every task in scope” → rule.
- “The model should execute these steps” → skill.
- “The model should reason as this specialist” → agent.

Do not bury conventions in agents, workflows in rules or reusable expertise in skills. Each misplaced concern either fails to load when needed or consumes context when it is not needed.

## Intelligence project structure

```text
project/
├── intelligence.yaml       # root manifest and schema_version contract
├── intelligence.lock       # resolved packages; commit it
├── intelligence/           # project-owned content; name is configurable
│   ├── rules/
│   │   ├── context.md
│   │   └── backend.md
│   ├── agents/
│   │   └── backend-developer.md
│   ├── skills/
│   │   └── backend-add-endpoint/
│   │       └── SKILL.md
│   └── adapters/           # optional project adapters
│       └── mytool.sh
├── .intelligence/          # CLI-managed package store; gitignored
│   └── packages/
│       └── @scope/name/
├── AGENTS.md               # generated canonical context; normally committed
└── .claude/ .cursor/ ...   # generated tool-native output
```

The content directory defaults to `intelligence/`. A project may set `project.intelligence_dir` in `intelligence.yaml`; never infer or hardcode the default when the manifest is available.

Project-authored rules, agents, skills and adapters live in the content directory. Installed package content lives under `.intelligence/packages/` and is replaced by CLI lifecycle/package operations; edit it only in its source repository. The executable engine remains with the installed CLI, outside the project.

The `intelligence-` name prefix is reserved for artifacts shipped by `@ainova-systems/sync`. Project artifacts use their project or domain prefix.

## Manifest, packages and sources

The engine consumes ordinary local source paths:

```yaml
project:
  name: payments
  intelligence_dir: "intelligence"  # optional; this is the default

schema_version: "0.11.1"

sources:
  rules:
    - ".intelligence/packages/@ainova-systems/sync/rules"
    - "intelligence/rules"
  agents:
    - ".intelligence/packages/@ainova-systems/sync/agents"
    - "intelligence/agents"
  skills:
    - ".intelligence/packages/@ainova-systems/sync/skills"
    - "intelligence/skills"
```

A package's directory may also be named by the package instead of its store path: `@ainova-systems/sync/rules` names folder `rules` of the package `packages:` declares as `@ainova-systems/sync`, and `sync:rules` names it through the alias that package declares (`intelligence package alias @ainova-systems/sync sync`). Both render exactly as the store path, and both are installed package content like it: edit that content in its source repository. The CLI writes store paths and never rewrites a reference a person wrote; an `@scope/name/...` entry for a package `packages:` does not declare is an ordinary project path.

Missing project-owned source directories are skipped, so a package-only project need not create empty `rules/`, `agents/` or `skills/` directories. Source order matters: of two artifacts with one name, the later source's renders everywhere, `AGENTS.md` included, and the earlier one renders nowhere (see [Artifact names](#artifact-names-and-local-artifacts)). Package sources are wired before project sources so the project can override a package artifact deliberately. A change the package later makes to that artifact never renders, so every sync counts the package copies a later source hides, the project's or another package's, in one `WARNING:` line, and `intelligence status --check` names each, with the package and the version its lock pins. One project directory overriding another is the project's own arrangement and is reported nowhere.

Project-owned entries are managed with `intelligence source add|remove|list` rather than by hand — it validates the path against the way the engine resolves it and prints the resulting order. `add` appends by default; `--before <entry>` / `--after <entry>` place content that should behave like a package ahead of the project's own directories.

Every full sync also walks the project for `rules/`, `agents/` and `skills/` directories inside a folder named like the content directory that no `sources:` entry wires, and prints `WARNING: NOT SYNCED: <path>` for each. The walk never enters generated output, the package store, `.git`, `node_modules`, `vendor` or `dist`, nor anything the manifest's `ignore:` or `submodules:` lists. List a working temp folder or a scratch checkout of the repository in `ignore:`: the walk would otherwise read every directory in it on each full sync and report the copy's sources as unwired.

```yaml
ignore:
  - "Temp"
  - "tmp/**"
  - "apps/web/build"
```

An entry without a `/` skips every directory of that name, one with a `/` skips every directory whose path ends that way, and a trailing `/**` is the directory itself. Entries match as `find` patterns, so `*.tmp` skips every directory ending in `.tmp`.

The CLI owns package and registry blocks:

```yaml
packages:
  "@acme/backend":
    version: "^1.2.0"

registries:
  - "https://github.com/acme/intelligence-registry.git"
```

Do not put Git URLs or remote tokens directly in `sources:`. Use:

```bash
intelligence package add @acme/backend
intelligence package add github:acme/backend-intelligence
intelligence package add 'git+https://git.example.com/acme/backend.git@main#package'
```

Registries are an ordered trust list and the only resolver for a package name. There is no built-in catalog and no `@org/name` → GitHub guessing. An explicit `github:` or `git+` spec bypasses registry lookup. In every case the manifest stores only requested `version` or `ref`; resolved URL/path and SHA live in the lock.

Stable Git tags provide package versions. Semver ranges select the highest matching stable tag; a `ref:` pin names a branch or commit and does not move during `intelligence update`. One package name has one version per project.

### Choosing a range

`package add` without an explicit range writes `^<the version it installed>`, npm's caret. The caret holds the **leftmost non-zero** component, and that is the whole story:

| Requested | Follows automatically | Stops at |
|---|---|---|
| `^1.4.0` | every later `1.x` | `2.0.0` |
| `^0.4.0` | every later `0.4.x` | `0.5.0` |
| `~1.4.0` | every later `1.4.x` | `1.5.0` |
| `1.4.0` | nothing | it is a pin |
| `latest` | every stable tag | nothing |

**A pre-1.0 package therefore follows patches only.** SemVer treats a `0.x` minor as a major, so `^0.4.0` is a ceiling at `0.5.0` and the project stays on `0.4.x` while `0.5`, `0.6` and later ship. That is the correct reading of the range, not a defect — but it is the single most common surprise, because the same spelling behaves differently once the package reaches `1.0.0`.

Practice:

- **Keep the caret.** It is the right default at both stages: automatic patches, and a deliberate decision at every boundary that SemVer says may break.
- **Read `intelligence update --preview` as two answers.** The move is what the range allows; the `available outside '<range>'` note is what it excludes, and it prints the command that follows it. That note never joins the counter, because no ordinary mode of `update` installs it.
- **Cross a boundary deliberately.** Read the package's changelog for every version crossed, then `intelligence update @scope/name --latest`: it takes the newest stable version and rewrites the requested range to `^<that version>`, so the manifest still records what the project asked for and the next boundary is still a decision. `intelligence update --latest` does the same for every package in one plan, a line per crossing, so read each changelog it names before confirming; a `ref:` pin keeps following its ref, and naming one with the flag refuses, since it is frozen by intent. Without the flag `update` never widens a range, because a command that granted itself permission to install would make the range meaningless.
- **Review the generated diff, not just the lock.** A package minor may rename or drop an artifact. A renamed skill breaks every `/skill-name` that invoked it, and a renamed artifact silently ends the override relationship a same-named project artifact had, so the project's version stops winning and the package's content appears instead.
- **`latest` and `*` are for a package you own and release in lockstep.** Anywhere else they hand an upstream author write access to your agents' behavior between two syncs.
- **Never pin a range to dodge a broken release.** Pin the exact version (`1.4.2`), record why, and remove the pin when the fix ships — a narrowed range hides the reason and outlives the incident.

Commit `intelligence.lock`. It records requested versions, source URLs and paths, resolved refs and commit SHAs. After cloning, or after a pull that moved the lock, `intelligence sync` restores every package the store lacks or holds at another commit, strictly from that lock, before rendering; manifest/lock or SHA drift is refused. Re-run `package add` when deliberately changing a source.

`@ainova-systems/sync` is ordinary package content exact-pinned to the bundled engine version. `intelligence init` installs it unless `--bare` is used. Only `intelligence update` moves that pin and `schema_version` to the installed CLI; every other command keeps them as committed, and package-range updates never move the pin independently.

## Layout tokens

Package-owned artifacts cannot assume the project's content-directory name or their installed package path. They use tokens expanded by every adapter through `finalize_output_file`:

| Token | Expansion |
|---|---|
| `<content-dir>` | Repo-relative content directory, usually `intelligence` |
| `<module>` | Installed sync package, usually `.intelligence/packages/@ainova-systems/sync` |
| `<manifest>` | `intelligence.yaml` |
| `<sync-cmd>` | `intelligence sync` |
| `<package-dir>` | Root of the installed package the artifact came from, for example `.intelligence/packages/@ainova-systems/core`; in an artifact the project authored, the content directory |

Expansion applies to frontmatter and bodies. Thus `paths: ["<content-dir>/**"]` reaches every native scoped-rule format with the project's real directory name.

`<package-dir>` is the one token whose value depends on the artifact. Sync renders only rules, agents and skills, so a file a package ships beside them, such as a package-level `references/` folder, exists in a project only in the package store. A package artifact names it as `<package-dir>/references/<file>.md`, and every tool reaches the installed file, whichever spelling `sources:` uses for the package. The token renders in every file of the artifact, a skill's bundled files included, and in `AGENTS.md`, `AGENTS.override.md` and every other channel the artifact reaches. A CLI before `0.27.0` leaves it as written, so a package uses it only in a release that requires CLI `0.27.0` or later.

Project-authored artifacts normally use their known project paths directly. Tokens are useful only when the same artifact must work under different content-directory or package-store locations.

The five tokens are reserved in every source, so a placeholder that means something else, such as a module name, needs a backslash: `\<module>` renders as `<module>`. Sync prints a `WARNING:` line with the file and line when a project source holds a token joined to the text around it (`<module>_update_N`, `modules/<module>.md`) or used as an XML element closed on the same line (`<manifest></manifest>`).

## Naming

Rule filenames, agent names and skill names share a domain prefix such as `backend-`, `frontend-`, `devops-`, `core-`, `tests-`, a project codename or a monorepo component. Pick the domain from repository structure and reuse it.

- Skills: `<domain>-<verb>-<noun>`, for example `backend-add-endpoint`.
- Agents: `<domain>-<role>`, for example `backend-code-reviewer`.
- Rules: `<domain>.md`, for example `backend.md`.

Common skill verbs:

| Verb | Meaning |
|---|---|
| `add-` | Add one member to an existing set |
| `create-` | Create a new container or top-level artifact |
| `update-` | Revise existing state selectively |
| `run-` | Execute an operation |
| `review-` | Perform read-only analysis |
| `test-` | Verify behavior |
| `remove-` | Remove an artifact safely |

The verb describes the outcome, not whether the skill implements the work or delegates to another command or skill.

## Artifact names and local artifacts

An artifact's name is its file name without a leading `.`, `.md` and a trailing `.local`; a skill's is its directory name without the leading `.` and the trailing `.local`. `backend.md`, `.backend.md` and `backend.local.md` are all the rule `backend`, `deploy.local/` is the skill `deploy`, and every generated copy carries the name: `.claude/rules/backend.md`, `.cursor/rules/backend.mdc`, `.claude/skills/deploy/`. A leading dot means nothing — a dotfile source renders like any other.

Names stay unique. Across sources the later source's artifact renders and the earlier one does not, in `AGENTS.md` as in every tool's output; a skill a later source overrides is replaced whole, resources included. Sync refuses two artifacts with one name in one source directory (`backend.md` beside `.backend.md`), and a local and a non-local artifact with one name anywhere in the sources: a local file that overrode or yielded to a committed one would change what committed output holds.

A **local** artifact is personal or machine-specific guidance — the OS, the shell, a local service, a personal habit — that only this clone loads: a rule or agent named `*.local.md`, or a skill directory named `*.local/`. `intelligence init` writes the matching patterns, for the project's content directory, into its managed `.gitignore` block, so Git and sync agree on which files are local:

```gitignore
intelligence/rules/*.local.md
intelligence/agents/*.local.md
intelligence/skills/*.local/
```

Sync renders a local artifact only into outputs Git ignores, and never into one it tracks: not `AGENTS.md`, not OpenCode's slash commands, not Copilot's output under `commit_output: true`. A clone without the file therefore renders the same committed files, and `intelligence sync --check` passes in CI. A local always-on rule reaches each tool through that tool's own always-on channel (see [Routing](#routing)), since `AGENTS.md` cannot carry it; OpenCode has none, and sync says so. `intelligence status --check` reports a missing pattern, and `intelligence init` restores it.

A pattern never applies to a file Git already tracks, and a source outside the content directory has no pattern at all. `intelligence status --check` therefore names every file with a local name that Git tracks in a project-owned source: rename it to share it, or `git rm --cached` it to keep it on this machine.

## Selecting adapters

Every rule, agent and skill renders to every enabled adapter. Two frontmatter fields narrow that, for guidance that matters to one tool or should cost no other tool context:

```yaml
---
targets: [claude, cursor]      # only these adapters; without it, every enabled one
exclude_targets: [committed]   # remove these from that set
---
```

Both take adapter ids — built-in or the project's own — and the group `committed`: every output path Git tracks, resolved per path from each adapter's contract. `AGENTS.md` always belongs to it, and so do OpenCode's slash commands and, under `commit_output: true`, Copilot's output; OpenCode's agents and the shared `.agents/skills/` do not. Write them in the list syntax `paths:` takes — a flow list `[a, b]` or a block list — and in `SKILL.md` for a skill. `targets: []` renders the artifact nowhere. Sync removes both fields from every generated copy.

An id that names no adapter refuses the sync. An adapter that is not enabled is simply no target: enablement stays the manifest's decision. A local artifact excludes `committed` already, and one whose `targets` names a committed output — `agents`, `committed`, or an adapter all of whose output Git tracks — refuses the sync, because every other clone and CI render that output without it.

Two paths are shared, not per tool, and a filter can withhold an artifact from a shared path but never from one of its readers. An artifact whose set contains `agents` goes into `AGENTS.md` and reaches every tool that reads it. A skill whose set contains any reader of `.agents/skills/` — Antigravity, Codex, Pi, OpenCode — lands there for all of them. Sync prints a `WARNING:` line when a shared path delivers an artifact to an enabled adapter outside its set, and when an adapter in its set can receive it through no channel. An artifact with neither field nor a `.local` name keeps the routing, and the warnings, it always had.

## Agent conventions

```yaml
---
name: backend-developer
description: "Implements backend features"
tier: heavy
access: full
skills:
  - backend-add-endpoint
---

# Backend developer

Agent instructions in Markdown.
```

An agent stays thin: **Expertise** → **Boundaries** → **Build & Verify**. Its role, limits and proof of completion belong here; reusable constraints belong in rules and reusable procedures belong in skills.

Do not instruct an agent to read rules or restate their content. Claude loads its generated rules for its subagents, while Cursor, Copilot, Codex, Pi, OpenCode and Antigravity receive always-on rules through `AGENTS.md`. Duplicating a rule in an agent spends context twice and creates a copy that drifts.

`tier`, `access` and `effort` each take one keyword, as do `context`, `agent`, `model` and a skill's `disable-model-invocation`. A YAML comment after the keyword, a `#` after a space and outside quotes (`access: runner # runs the tests`), is no part of it in any tool or in sync's warnings; inside quotes the `#` belongs to the value. Free-text fields such as `description` keep every character.

### Tier mappings

| Tier | Claude | Cursor | Copilot / Codex | OpenCode | Antigravity | Typical use |
|---|---|---|---|---|---|---|
| `frontier` | `fable` | `inherit` | `gpt-6.3-astra` | `anthropic/claude-fable-5-2` | `inherit` | long-horizon autonomous work, the hardest reasoning, where capability outweighs cost |
| `heavy` | `opus` | `inherit` | `gpt-6.3-astra` | `anthropic/claude-opus-5-5` | `inherit` | implementation, complex reasoning, migration |
| `standard` | `sonnet` | `inherit` | `gpt-6.2-sol` | `anthropic/claude-sonnet-5-5` | `flash` | review, validation, analysis |
| `light` | `haiku` | `inherit` | `gpt-6-luna` | `anthropic/claude-haiku-5-5` | `flash` | lookups and simple formatting |

A tier selects the model only and never sets a reasoning effort — that is `effort:`, below. Where two tiers share a model they therefore render identical agents: `frontier` and `heavy` in Codex and Copilot. Claude Code's `fable` and `haiku` aliases resolve to the current Fable and Haiku models ([model configuration](https://code.claude.com/docs/en/model-config), checked 2026-12-15), and OpenCode takes the [models.dev](https://opencode.ai/docs/models/) catalog ID of the same model. Cursor and Antigravity have fewer native levels than there are tiers, so several tiers share one value there. An Antigravity agent takes only `inherit`, `flash` or `pro`, and `flash` and `pro` both run Gemini 4 Hydrogen, so `frontier` and `heavy` take `inherit`: the model the session runs, Gemini 4 Neon or Carbon when one is chosen. Antigravity skips an agent with any other model without a word, so a `models.antigravity` value outside those three renders `inherit` and sync prints a `WARNING:` line once per tier.

The vocabulary is tool-neutral. Adapters resolve it through `get_model()`. Override a default under `models.<tool>.<tier>` in `intelligence.yaml` only when the project needs a pin; sync reports drift when that override differs from the current default. Another tier name works only where `models.<tool>.<tier>` defines it; elsewhere — a typo, as a rule — the agent renders with an empty `model` and sync warns once per tool and tier.

An agent's own `model:` is not read: the tier selects the model in every tool, and Claude Code and Cursor write theirs in its place. Sync prints a `WARNING:` line naming the file, once however many tools render it.

### Effort mappings

`effort:` asks for a reasoning effort, independently of the model `tier` selects. The scale, lowest first, is `low`, `medium`, `high`, `xhigh`, `max`, `ultra`, matched exactly. Write it only where an agent or skill needs a level other than the tool's own setting: without it, no tool receives an effort.

| `effort:` | Claude agents and skills (`effort:`) | Codex agents (`model_reasoning_effort`) | Copilot, Cursor, OpenCode, Antigravity and Pi agents |
|---|---|---|---|
| `low`, `medium`, `high`, `xhigh`, `max` | the same level | the same level | not emitted |
| `ultra` | `max` | `ultra` | not emitted |
| absent, empty or off the scale | not emitted | not emitted | not emitted |

A level a tool lacks becomes the nearest lower level it has. Which levels a particular model supports is left to the tool: a manifest can override the model, and Claude Code itself falls back to the highest level the active model supports at or below the one requested. Tools without a per-agent effort field keep their own setting.

A value off the scale — `hiigh`, `High` — never fails a sync. Sync prints a `WARNING:` line naming the file, the value and the allowed levels — `sync --compact` and `init` show it too — and renders the artifact as if `effort:` were absent, because packages arrive from many sources and one author's typo must not block another team. An empty `effort:` is simply absent.

Skills take the same field. `.claude/skills/` receives Claude's level, the shared `.agents/skills/` tree keeps a valid level as written, and Copilot's and Cursor's skill copies carry none; an empty or off-scale value is removed from every copy. Codex has no per-skill effort.

### Access mappings

`access:` takes three values. `full` inherits ordinary tool permissions. `readonly` reads and searches, with no edits and no commands. `runner` reads, searches and runs commands, with no edit tools; a command can still write a file, so for commands the limit is the agent's own instructions and the tool's sandbox. Each adapter renders the value as the target's closest native restriction:

| Target | `readonly` | `runner` |
|---|---|---|
| Claude | `tools: Read, Grep, Glob, Bash`, `disallowedTools: Write, Edit` | the same |
| Cursor | `readonly: true` | the same |
| Copilot | `tools: ["read", "search"]` | `tools: ["read", "search", "execute"]` |
| Codex | `sandbox_mode = "read-only"` | no `sandbox_mode`; an instruction to run commands and not edit files |
| OpenCode | `permission:` `edit: deny`, `bash: deny` | `edit: deny`, `bash: allow` |
| Antigravity | `tools:` `view_file`, `grep_search` | adds `run_command` |
| Pi | an instruction against edits and mutating commands | an instruction allowing commands, against edits |

The targets differ on commands. `readonly` still runs them in Claude, and in Codex, whose [subagent documentation](https://learn.chatgpt.com/docs/agent-configuration/subagents) says a custom agent file cannot set `sandbox_mode`, so every Codex agent runs in the parent session's sandbox and no key removes its edit tool. Cursor has no field for commands without edits: its `readonly: true` blocks edits and state-changing shell commands, for both values. A later release removes the shell from `readonly` in Claude and Codex, so an agent that has to run commands, such as a verifier, declares `runner`.

Use only `full`, `readonly` or `runner` in source agents. Any other value renders as `full` in every target, and sync prints a `WARNING:` line naming the file, the value and the allowed values. Tool-specific permission syntax belongs in adapters.

A source `tools:` or `disallowedTools:` passes through to Claude Code while `access:` writes no such key there. When it does, the `access:` value replaces the source key and sync prints a `WARNING:` line naming the file. Cursor drops both keys, and treats a source `readonly:` the same way: it passes through under `full`, and under `readonly` or `runner` the `access:` value replaces it, with the same warning. Each warning appears only while that tool renders the agent: its target is enabled, and the agent's `targets:` and `exclude_targets:` leave it in.

## Rule conventions

```yaml
---
paths:
  - "src/backend/**"
  - "config/**"
description: "Backend conventions"
---

# Backend conventions

Rule content in Markdown.
```

Frontmatter opens only on the first line: a rule that starts with anything else, a blank line or a byte-order mark included, has none, and every target receives its whole text.

`paths:` is optional:

- With `paths:`, the rule is scoped to matching repository files. Write it as a block list, indented or at the key's own indent, or as a flow list (`["src/**", "config/**"]`); every tool receives the same patterns, and a comment line or a comment after an item is no pattern.
- Without `paths:`, the rule is always-on project context.

### Routing

| Source rule | Claude | Cursor | Antigravity | Copilot | Codex / Pi / OpenCode / `AGENTS.md` |
|---|---|---|---|---|---|
| Scoped | copied with `paths:` | `.mdc` with `globs:` | `.md` with `trigger: glob` and `globs:` | `.instructions.md` with `applyTo:` | listed in `AGENTS.md`; Codex gets routing in its override; Pi gets on-demand files and an extension |
| Always-on | copied | omitted | omitted | omitted | inlined once into `AGENTS.md` |
| Always-on, not in `AGENTS.md` | copied | `.mdc` with `alwaysApply: true` | `.md` with `trigger: always_on` | `.instructions.md` with `applyTo: "**"` | Codex: `AGENTS.override.md`; Pi: added to the system prompt by its extension; OpenCode: none |

Cursor, Copilot, Codex, Pi, OpenCode and Antigravity consume `AGENTS.md`, so always-on rules are not duplicated in their tool-specific channels. Claude receives the full rule set in `.claude/rules/`. Claude Code 2.1.277 and later also reads `AGENTS.md` when no `CLAUDE.md`, `.claude/CLAUDE.md` or `CLAUDE.local.md` exists in the working directory or above it ([memory docs](https://code.claude.com/docs/en/memory#agents-md)), so the always-on rules load twice until `.claude/settings.json` carries `"claudeMdExcludes": ["**/AGENTS.md"]`. Sync never edits that file; while the entry is missing, every sync prints it in a `WARNING:` line and `intelligence status --check` prints it as a note. Codex's override lists scoped patterns and source links with an instruction to read matching rules on demand; this depends on the model following the instruction, not native glob-triggered loading. OpenCode users may configure `instructions:` globs themselves. See [adapter routing](adapters.md#rules) for delivery details.

An always-on rule `AGENTS.md` does not carry — a local one, or one whose set leaves `agents` out (see [Selecting adapters](#selecting-adapters)) — reaches each tool in its set through that tool's own channel instead, the last row. Codex reads `AGENTS.override.md` instead of `AGENTS.md` in the same directory, so the file holds the whole `AGENTS.md` plus scoped routing and additional always-on rules; it is ignored, exists while either needs it, and one Intelligence did not generate is never touched. Antigravity's `trigger: always_on` belongs to the same undocumented key family as its `trigger: glob`. OpenCode reads instructions only from `AGENTS.md` or its committed `opencode.json`, so it can receive neither a local nor a tool-targeted always-on rule.

Keep always-on rules small. Put narrow framework or component guidance behind `paths:` so unrelated tasks do not pay its context cost.

## Skill conventions

Skills follow the [Agent Skills standard](https://agentskills.io). Required fields are `name` and `description`.

```yaml
---
name: backend-add-endpoint
description: "Add a backend endpoint"
argument-hint: "<route-name>"
---

# Add a backend endpoint

1. Inspect the existing route pattern.
2. Implement the endpoint.
3. Run focused tests.
4. Report the changed route and verification.
```

Write `argument-hint` as one quoted string. Use `<name>` for a required argument, `[name]` for an optional one and `|` between alternatives. For example, `argument-hint: "<enable|disable> <adapter> [--preview]"` requires one action and an adapter name. The preview flag is optional. Omit the field for a skill that takes no arguments.

Standard optional fields (`license`, `compatibility`, `metadata`, `allowed-tools`) and tool extensions pass through unchanged. `effort:` is the exception: sync renders it per tool, as [Effort mappings](#effort-mappings) describes. `targets:` and `exclude_targets:` select the adapters that receive the skill and are removed from every copy ([Selecting adapters](#selecting-adapters)).

`disable-model-invocation: true` makes a skill one only a person starts, as a slash command. The flag hides the procedure, not the act: Claude Code keeps the skill's description out of the model's context, so a request in words such as "commit this" never reaches the skill and is carried out without its checks. Keep the flag for a skill that starts a named person's decision, such as approving a plan, moving versions or changing adapters; the person typing the command after seeing what it acts on is the yes, so the skill does not ask again. A skill with side effects stays model-invocable, and its description names the requests that should reach it.

Claude Code, Cursor, Copilot, OpenCode and Pi read the field itself; Codex does not, so sync writes `agents/openai.yaml` with `allow_implicit_invocation: false` beside the skill in `.agents/skills/`. Keep the source to the field. A skill that ships its own `agents/openai.yaml` keeps everything else in it: sync adds the policy when the file sets none, and refuses one that sets it otherwise or not as a plain `allow_implicit_invocation: false` directly under `policy:`.

`context: fork`, `agent`, `background` and `model` are Claude Code fields, and sync copies them unchanged. A forked skill runs as a subagent of the `agent` type that receives the skill as its prompt, sees none of the conversation and has no `AskUserQuestion` tool. In an interactive session it runs in the background by default, so the caller's turn goes on before the result arrives, and a skill whose result its caller needs in the same turn sets `background: false` ([skills](https://code.claude.com/docs/en/skills#run-skills-in-a-subagent), [subagents](https://code.claude.com/docs/en/sub-agents#available-tools)). Without `context: fork`, `agent` selects nothing, and `model` switches the session's model for the rest of the turn, which then re-reads the whole conversation without the prompt cache ([prompt caching](https://code.claude.com/docs/en/prompt-caching#switching-models)). Sync prints a `WARNING:` line for either field without `context: fork`, and for `tier:` on a skill, which only an agent reads. Of the other targets, only Copilot in VS Code documents `context: fork`, as experimental, and none documents `agent`, `background` or `model` for a skill (checked 2026-11-07).

Fork a skill whose inputs are files and arguments, that asks nothing on the way, and whose work is heavy reading, auditing or judging: the caller's context stays small and the work gets an independent reader. Keep a skill inline, with no `agent`, when its input is the conversation or its job is a dialogue or an approval with the person. A fork whose agent can edit (no `agent`, `general-purpose`, or an agent whose `access` is neither `readonly` nor `runner`) sets `background: false`, or it and its caller change one checkout at the same time. A forked skill never asks. When it reaches a decision that belongs to the person, it stops before the write and ends its result with the decision, the options and its recommendation, so the caller asks.

These limits reject a skill instead of degrading it:

| Field | Limit | Failure mode |
|---|---|---|
| `name` | 64 characters | Rejected at load |
| `description` | 1024 characters | Rejected at load |
| `argument-hint` | Must be a string | An unquoted `[value]` is parsed as a YAML sequence |

Sync quotes free-text `description` and `argument-hint` values in generated copies. `lint_frontmatter` warns when a name or description exceeds its hard limit, but the author must shorten it.

### Description budget

Descriptions share the tool's available-artifact context budget.

| Case | Format | Target |
|---|---|---|
| Unique skill | Plain verb–noun phrase | 4–8 words |
| Similar sibling skills | Verb–noun plus a distinguishing trigger | 10–20 words, roughly 250 characters or less |

The 1024-character limit is a rejection wall, not a writing target. Curate duplicate and orphaned artifacts before compressing every description into ambiguity.

### Skill body and resources

A skill that performs work carries the decisions and verification needed for that work. A skill that dispatches to deterministic CLI behavior stays thin: it chooses the command, interprets status and adds only judgment that the program cannot provide.

Keep on-demand detail beside the skill:

```text
skill-name/
├── SKILL.md
├── references/    # detailed material loaded only when needed
├── scripts/       # deterministic or repetitive helpers
└── assets/        # templates and output resources
```

The engine copies the complete skill directory. Promote a helper outside the skill only when multiple skills share it.

A symlink inside a skills source renders as the file or directory it points at when that stays inside the same source, so one source can alias a skill or share a resource between skills. A link that leaves its source, dangles or points at a directory enclosing it is left out with a `WARNING:` line; a skill whose directory or `SKILL.md` is such a link is left out entirely. Add a skill kept elsewhere as its own source or package instead of linking it in. Generated skill directories never contain symlinks.

Size limits are backstops, not quotas. They count words, because a paragraph written as one long line passes any line cap:

| Artifact | Budget | Response |
|---|---|---|
| `SKILL.md` | 1,500 words | Move detail to `references/` |
| Reference file | 3,000 words | Add a contents list past 1,500; split if still oversized |
| Rule | 2,000 words | Split by scope or move examples behind a skill reference |
| Agent | 500 words | Move procedures and constraints into skills/rules |
| Paragraph, list item or table row | 150 words | Split it into the thoughts it holds |

## Writing discipline

- Use imperative form: “Read the manifest,” not “You should read the manifest.”
- Explain why a decision rule exists so the model can apply it to adjacent cases.
- Reserve absolute language for genuine safety, security and output-format invariants.
- Lead with the positive behavior; keep anti-patterns after the actionable guidance.
- Remove instructions that repeat tool defaults, repository facts already discoverable from files, or another artifact.
- Turn repeated deterministic work into a script or CLI command and let the skill interpret it.

Every line enters a finite context budget. Prefer subtraction, consolidation and precise scope over exhaustive prose.

## Generated output and version control

| Target | Rules | Skills | Agents |
|---|---|---|---|
| `agents` | Always-on inlined; scoped listed in `AGENTS.md` | Listed | Listed |
| Antigravity | `AGENTS.md` plus `.agents/rules/*.md` | `.agents/skills/` | `.agents/agents/*.md` |
| Claude | `.claude/rules/` | `.claude/skills/` | `.claude/agents/` |
| Cursor | `AGENTS.md` plus `.cursor/rules/*.mdc` | `.cursor/skills/` | `.cursor/agents/` |
| Copilot | `AGENTS.md` plus `.github/instructions/*.instructions.md` | `.github/skills/` | `.github/agents/` |
| Codex | `AGENTS.md`, or `AGENTS.override.md` while a rule needs it | `.agents/skills/` | `.codex/agents/*.toml` |
| Pi | `AGENTS.md` plus scoped `.pi/intelligence-sync/rules/` and its extension | `.agents/skills/` | `.pi/prompts/intelligence-agent-*.md` |
| OpenCode | `AGENTS.md` only | `.agents/skills/` plus slash commands | `.opencode/agents/*.md` |

`AGENTS.md` is regenerated by the `agents` adapter. Its optional static header is `targets.agents.header` in `intelligence.yaml`; generated rule, agent and skill sections follow it. Commit `AGENTS.md` when it is the project's shared canonical context.

By default, commit the manifest, lock, project-owned content and `AGENTS.md`. Ignore the restorable package store and tool output owned by enabled adapters. `intelligence init` and `intelligence adapter enable` add these patterns without ignoring shared tool roots or settings, and re-running `intelligence init` in an existing project applies a policy that changed since it last ran:

```gitignore
# CLI-managed package store
.intelligence/

# Local rules, agents and skills of the content directory stay on this machine
intelligence/rules/*.local.md
intelligence/agents/*.local.md
intelligence/skills/*.local/

# Root tool instructions migrate into project rules and stay ignored
CLAUDE.md
.cursorrules
GEMINI.md
.antigravity.md

# Generated Claude and Cursor content; shared settings remain trackable
.claude/*
!.claude/
!.claude/settings.json
.cursor/*
!.cursor/
!.cursor/settings.json

# Generated open-standard, Codex and Antigravity content. `.agents/` is a
# shared workspace root, so only the generated subdirectories are ignored.
.agents/skills/
.agents/rules/
.agents/agents/
.codex/agents/
AGENTS.override.md

# Generated Pi content
.pi/intelligence-sync/
.pi/extensions/intelligence-sync-rules.ts
.pi/prompts/intelligence-agent-*.md

# Generated OpenCode agents. Commands share a directory with hand-authored
# files, so they remain tracked unless the project chooses exact file ignores.
.opencode/agents/

# Generated Copilot content and its legacy root file. `.github/` also holds
# workflows, templates and hand-written files, so only these are ignored.
.github/instructions/
.github/prompts/
.github/agents/
.github/skills/
.github/copilot-instructions.md
```

Copilot output follows the same policy as Cursor and Claude Code: Copilot in the editor reads the generated files from disk after sync, so they are not committed. `.github/copilot-instructions.md` is treated like `CLAUDE.md` and `.cursorrules`: onboarding migrates it into project rules, and a copy left behind makes Copilot ignore `AGENTS.md`. Never ignore `.github/` wholesale. Copilot on github.com — code review and the coding agent — reads the repository instead of a sync; a project that wants it to see the rules, agents and skills sets `commit_output: true` on its Copilot target and runs `intelligence init`, which takes these five patterns back out of the CLI-managed block (lines above its header stay the project's own):

```yaml
targets:
  copilot: { enabled: true, output: ".github", commit_output: true }
```

`commit_output` accepts `true` or `false`; omitting it means `false`, and any other value makes sync refuse. Turning it off again restores the patterns on the next `intelligence init`.

`AGENTS.md` stays committed by default: it is the tool-neutral fallback every tool reads, and a fresh clone has it only when it is committed, before anyone has synced.

Claude Code loads project skills from the checkout a session starts in, and from 2.1.277 a Git worktree without its own `.claude/skills`, such as one not yet synced, gets the main checkout's ([skills docs](https://code.claude.com/docs/en/skills#load-skills-in-monorepos-and-subdirectories)), so a task in a worktree runs in a session started there after `intelligence sync` there.

Git tracking and release packaging are separate policies. When a project
already has `.vscodeignore`, `.npmignore`, or `.dockerignore`, the CLI appends a
small idempotent block excluding the package store, `intelligence.yaml`,
`intelligence.lock`, the complete project content directory, and enabled
adapter output. Existing entries remain untouched and absent secondary ignore
files are not created.

An ignore rule does not untrack a file already in Git. After init or adapter
enable, the CLI reports each affected tracked path that remains in the
worktree with an exact `git rm --cached -- '<path>'` command; this preserves
the local file while removing it from the index. A project that committed its
Copilot output while the policy kept it tracked gets these commands for each
generated file the first time `intelligence init` adds the Copilot patterns.
Legacy root entry points quarantined into the initial backup are ordinary
worktree deletions to review and stage, not candidates for `git rm --cached`.

Before release, inspect the packager's actual file list. An npm `files`
allowlist can force inclusion despite `.npmignore`, and a Dockerfile-specific
`<name>.Dockerfile.dockerignore` takes precedence over the root
`.dockerignore`. Use the relevant pack/list command as the final proof rather
than inferring contents from Git status.

`AGENTS.md` is the only shared root instruction entry point. During onboarding,
move useful repository guidance from legacy root files such as `.cursorrules`
and instruction-bearing `CLAUDE.md` out of their quarantined backup copies and
into project-owned rules, then verify the generated tool output. Do not restore
the original root monolith. Genuinely machine-local guidance becomes a local
rule, agent or skill (see
[Artifact names and local artifacts](#artifact-names-and-local-artifacts)), not
a new root tool-specific file.

Before the first render, `intelligence init` preserves existing AI prompt paths
under `<content-dir>/_backup/`. Its `manifest.tsv` labels the snapshot
`initial-onboarding`, lists exact original paths, and marks legacy entry points.
Those legacy paths are quarantined only for the transactional first render; a
failed render restores them, while a successful render leaves them inactive for
repository learning. The backup remains until the user approves removal.

## Project-owned adapters

Create a project adapter with:

```bash
intelligence adapter create mytool
# implement <content-dir>/adapters/mytool.sh
intelligence adapter enable mytool
```

Project adapters survive CLI upgrades and may override a built-in by name. Each adapter declares a versioned ownership contract beside its sync function; backup, rollback, dependencies and Git policy all consume it. `intelligence adapter enable mytool` runs a full transactional sync so shared context stays current. `intelligence adapter disable mytool` keeps generated output for explicit cleanup; a disabled project adapter can then be deleted with `intelligence adapter remove mytool`. See `adapters.md` for the interface and safety contract.

## Schema and command boundaries

The permanent applied-schema key is the top-level scalar `schema_version` in `intelligence.yaml`. It is not a dotfile and not the CLI package version. Do not rename, move or reshape this key: every engine must be able to decide compatibility before parsing the rest of the manifest.

The public lifecycle is deliberately compact:

- `intelligence init [--preview|--apply]` is universal: it creates a new setup, restores an existing Intelligence project as committed, or plans/applies conversion of an eligible legacy Intelligence Sync project.
- `intelligence sync [adapter] [--compact] [--force] [--check]` first restores every package the store lacks or holds at another commit, strictly from `intelligence.lock`. It skips rendering when local inputs and outputs match a previous successful run. Changes or missing outputs trigger rendering; `--force` always renders and refreshes the search for unconfigured source directories. An unchanged run replays the last full run's useful diagnostics. Compact mode shows context sizes, actionable warnings and final status on success, and all diagnostics on failure. It renders an Intelligence project at its committed versions: versions that trail the installed CLI within its major render behind one warning naming `intelligence update`; a project that needs a migration first — no `schema_version` or an older major — is refused with `needs-update`, locally and in CI alike. `--check` changes no generated file: it prints one `IS_STATUS` line and exits 0 when generated files are up to date and 2 (`out-of-date`) when sync would change them; it never moves a version.
- `intelligence update [@scope/name] [--preview|--apply]` is the only update surface. It prints the CLI/project/package plan; default mode prompts, `--preview` never writes, and `--apply` does not prompt. It never moves `ref:` pins.
- `intelligence upgrade [--next] [--preview|--apply]` replaces the installed CLI with the newest version on its npm channel (`next` for a prerelease or with `--next`, otherwise `latest`) with the same modes. It touches no project, never downgrades, and refuses an installation that npm did not make.
- `intelligence package add|remove|list|search` owns package inventory.
- `intelligence adapter list|create|enable|disable|remove` owns adapter inventory and target state.
- `intelligence status [--check]` reports state; `--check` runs deep consistency checks.

Implement Intelligence schema changes as idempotent structural checks. Stage and verify replacement state before deleting or replacing prior state. A stale engine refuses a manifest whose `schema_version` is a newer major; a newer minor or patch within the same major warns once and proceeds without restamping the project. A project behind the engine stays as committed until `intelligence update` closes the gap.

Breaking changelog entries use a `### Breaking` checklist of verifiable post-conditions. The `intelligence-upgrade` skill reads every release across the version gap, chooses the package/CLI/project command sequence and verifies those conditions after the deterministic command completes.

### Engine status contract

The engine emits one machine-readable line, `IS_STATUS=<code> [IS_DETAIL=...]`, and exits with a stable code:

| `IS_STATUS` | Exit | Meaning |
|---|---:|---|
| `ok` | 0 | Sync or operation completed |
| `migrated` | 0 | Initialization converted an older layout |
| `error` | 1 | Generic failure |
| `config-missing` | 2 | Required manifest is absent |
| `out-of-date` | 2 | `sync --check` only: sync would change generated files. A check never reports `config-missing`, and turns any other failure that would end in 2 into 1 |
| `ambiguous` | 3 | Conflicting state requiring agent/human judgment; reserved |
| `ahead-of-engine` | 4 | Manifest schema is a newer major than the engine (a newer minor or patch warns and continues) |
| `aborted-incomplete` | 5 | Staged replacement was incomplete; prior state remains |
| `needs-update` | 6 | The project needs a migration only `intelligence update` applies: no `schema_version`, or an older major |

Callers capture the real code with `command || rc=$?`. Do not use `if ! command; then rc=$?`; inside that branch `$?` is the status of the negation.

## Project entry points

| Path | Role | Git status |
|---|---|---|
| `intelligence.yaml` | Manifest and schema contract | Tracked |
| `intelligence.lock` | Resolved package state | Tracked |
| `<content-dir>/{rules,agents,skills,adapters}/` | Project source of truth | Tracked |
| `<content-dir>/{rules,agents}/*.local.md`, `<content-dir>/skills/*.local/` | Local artifacts, this clone only | Ignored |
| `.intelligence/` | Restorable package store | Ignored |
| `AGENTS.md` | Generated canonical project context | Normally tracked |
| Tool output directories | Generated native content | Built-in adapter-owned paths ignored; shared settings tracked |
