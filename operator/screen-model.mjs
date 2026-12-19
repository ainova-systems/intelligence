#!/usr/bin/env node
// The issue gate's screen command (operator_config issueGate.screen.command): asks one decision model
// through OpenRouter's Decisions API and prints its probabilities. The model has no tools and returns
// only a probability per check, so an issue's text can steer nothing on this host.
//
// stdin:  { model, preamble, text, checks: { <name>: { instructions, true, false } } }
// stdout: { model, answers: { <name>: <probability 0..1> } }
//
// OPENROUTER_API_KEY comes from the environment: the runtime's credentials file that operator.yaml
// names, never the repository or the configuration. Any failure exits non-zero, so the screen is
// retried rather than judged.
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

export const ENDPOINT = 'https://openrouter.ai/api/v1/decisions';

/** The Decisions API request for one gate request: one yes/no question per check, the text as state. */
export function decisionRequest({ model, preamble, text, checks }) {
  const questions = {};
  for (const [name, check] of Object.entries(checks ?? {})) {
    questions[name] = { type: 'noul', instructions: `${preamble}\n\n${check.instructions}`, criteria: { true: check.true, false: check.false } };
  }
  return { model, state: text, questions };
}

/** The gate's answer from a Decisions API response: only probabilities; a check without one is left out, which the gate counts as a flag. */
export function gateAnswer(model, response) {
  const answers = {};
  for (const [name, answer] of Object.entries(response?.answers ?? {})) {
    if (answer?.type === 'noul' && typeof answer.noul === 'number' && answer.noul >= 0 && answer.noul <= 1) answers[name] = answer.noul;
  }
  return { model, answers };
}

export async function ask(request, key, fetchImpl = fetch) {
  if (!key) throw new Error('OPENROUTER_API_KEY is not set: put it in the credentials file operator.yaml names');
  const response = await fetchImpl(ENDPOINT, {
    method: 'POST',
    headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(decisionRequest(request)),
    signal: AbortSignal.timeout(60_000),
  });
  const text = await response.text();
  if (!response.ok) throw new Error(`${request.model}: HTTP ${response.status} ${text.slice(0, 200)}`);
  return gateAnswer(request.model, JSON.parse(text));
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  try {
    const request = JSON.parse(readFileSync(0, 'utf8'));
    process.stdout.write(`${JSON.stringify(await ask(request, process.env.OPENROUTER_API_KEY))}\n`);
  } catch (error) {
    process.stderr.write(`${String(error?.message ?? error)}\n`);
    process.exitCode = 1;
  }
}
