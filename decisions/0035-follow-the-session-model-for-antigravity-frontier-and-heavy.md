# 0035 — Follow the session model for Antigravity's frontier and heavy tiers

Date: 2026-12-15
Status: accepted
Amends 0013: point 2's bullet "Antigravity maps `frontier` and `heavy` to `pro`". The rest of 0013 stands as 0015 and 0029 left it.

## Context

An Antigravity agent file takes a `model` of `inherit`, `flash` or `pro` and
nothing else ([custom subagents](https://antigravity.google/docs/subagents),
checked 2026-12-15). The page does not say which model each value runs.
Antigravity itself now offers Gemini 4 Carbon, which Google calls its most
capable reasoning model, Gemini 4 Neon, the default for new conversations on paid
plans, and Gemini 4 Hydrogen, the fast model every plan has
([models](https://antigravity.google/docs/models), checked 2026-12-15).

Running agents of each kind through Antigravity's CLI on 2026-12-15 showed:

- `flash` ran `gemini-4-hydrogen-tiered-high` and `pro` ran
  `gemini-4-hydrogen-tiered-xhigh`, both with the session on Claude Sonnet 5.5
  and again with it on Gemini 4 Carbon;
- `inherit` ran the session's model, `gemini-4-carbon-medium` in a Carbon session;
- an agent naming any other value - `gemini-4-neon-high`, `gemini-4-neon`, the
  internal `gemini-4-neon-tiered-high`, the picker label `Gemini 4 Neon (High)`,
  an unknown ID - was not loaded at all, with nothing in the output or the log,
  while a `pro` agent in the same folder was.

So decision 0013's `pro` for `frontier` and `heavy` runs the fast model whatever
the person chose, and no agent can reach Neon or Carbon through it. A project
that tried to pin one under `models.antigravity` lost the agent silently instead.

## Decision

1. Antigravity maps `frontier` and `heavy` to `inherit`, so those agents run the
   model the session runs. `standard` and `light` keep `flash`.
2. A `models.antigravity` value other than `inherit`, `flash` or `pro` renders
   `inherit`, and sync prints one `WARNING:` line per tier naming the key and the
   value. Only a manifest override can produce such a value.
3. The tier vocabulary and every other tool's mapping do not change.

## Consequences

- In a session on Gemini 4 Neon or Carbon, `frontier` and `heavy` agents run it.
  In a session on Hydrogen - every Free and Plus account by default - they run
  Hydrogen at the session's effort rather than at `xhigh`.
- `frontier` and `heavy` still render identical Antigravity agents, as they did
  under `pro`.
- A project that wants the earlier mapping pins `models.antigravity.frontier: pro`
  and `models.antigravity.heavy: pro`; sync's model-drift report names both.
- The mapping rests on observed behaviour the vendor does not document. The
  `dev-update-model-defaults` run that re-reads the subagents page is where a
  documented model list, or a change in what `flash` and `pro` run, reopens it.

## Rejected

- **Concrete model IDs, such as `gemini-4-carbon-high`.** Antigravity skips the
  agent. The IDs also carry the reasoning effort, which decision 0015 keeps out of
  the tier, and Carbon and Neon are not on every plan.
- **Keeping `pro`.** It runs Hydrogen in every session, so `frontier` selects
  nothing the person can raise.
- **`inherit` for every tier.** `standard` and `light` would follow a Carbon
  session too, at Carbon's cost, where `flash` keeps them on the fast model.
- **Rendering an unsupported override as written.** The agent disappears from
  Antigravity with no message from either tool.
