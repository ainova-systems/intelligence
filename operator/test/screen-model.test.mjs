// The issue gate's screen command: the gate's request becomes a Decisions API request, and only
// probabilities come back.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { ask, decisionRequest, gateAnswer } from '../screen-model.mjs';

const checks = JSON.parse(readFileSync(new URL('../screen-checks.json', import.meta.url), 'utf8'));
const request = { model: 'm1', preamble: checks.preamble, text: 'Title: t\n\nbody', checks: { promptInjection: checks.checks.promptInjection } };

test('the checks file holds only the preamble and the checks', () => {
  assert.deepEqual(Object.keys(checks), ['preamble', 'checks']);
  assert.equal(Object.keys(checks.checks).length, 11);
});

test('each check becomes one yes/no question carrying the preamble', () => {
  const body = decisionRequest(request);
  assert.equal(body.model, 'm1');
  assert.equal(body.state, 'Title: t\n\nbody');
  assert.equal(body.questions.promptInjection.type, 'noul');
  assert.ok(body.questions.promptInjection.instructions.startsWith(checks.preamble));
  assert.deepEqual(body.questions.promptInjection.criteria, { true: checks.checks.promptInjection.true, false: checks.checks.promptInjection.false });
});

test('only probabilities are answered; anything else is left out for the gate to flag', () => {
  assert.deepEqual(gateAnswer('m1', { answers: { a: { type: 'noul', noul: 0.4 }, b: { type: 'noul', noul: 1.5 }, c: { type: 'text', text: 'no' } } }), { model: 'm1', answers: { a: 0.4 } });
});

test('a missing key or a failed call throws, so the screen is retried rather than judged', async () => {
  await assert.rejects(ask(request, ''), /OPENROUTER_API_KEY/);
  const failing = async () => ({ ok: false, status: 503, text: async () => 'busy' });
  await assert.rejects(ask(request, 'k', failing), /HTTP 503/);
  const sent = [];
  const fine = async (url, options) => { sent.push([url, JSON.parse(options.body)]); return { ok: true, text: async () => JSON.stringify({ answers: { promptInjection: { type: 'noul', noul: 0.02 } } }) }; };
  assert.deepEqual(await ask(request, 'k', fine), { model: 'm1', answers: { promptInjection: 0.02 } });
  assert.equal(sent[0][0], 'https://openrouter.ai/api/v1/decisions');
});
