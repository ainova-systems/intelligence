// discover.mjs's claim handling around the routing: a stale claim is taken over, a held one is asked
// about in its slot and handed over once answered, and coverage by a job or a wait skips.
import assert from 'node:assert/strict';
import { test } from 'node:test';

process.argv = process.argv.slice(0, 2);
const { decide, endedWork, passResult } = await import('../discover.mjs');

const HEAD = 'c'.repeat(40);
const base = {
  number: 3, role: 'development', milestone: 'Development', head: HEAD, draft: false, mergeable: 'clean', slot: 'w1',
  notes: [], ci: 'success.x', ciState: 'success', unresolved: 0, digests: { steps: 'none', body: '222222222222' }, labels: new Set(['ai:processing']),
};
const state = (more = {}) => ({ jobs: [], waits: [], claims: new Map(), ...more });

test('a job or an open question covering the pull request skips it', () => {
  assert.ok(decide(base, state({ jobs: [{ id: 'j1', subject: 'pr-3', status: 'running' }] })).skip);
  assert.ok(decide(base, state({ waits: [{ subject: 'pr-3', key: 'r:1' }] })).skip);
});

test("a stopped run's claim is taken over", () => {
  const got = decide({ ...base, labeledAt: '2026-12-19T09:59:58Z' }, state({ claims: new Map([['pr-3', { job: 'j9', at: '2026-12-19T10:00:00Z' }]]) }));
  assert.equal(got.request.operation, 'implement');
  assert.match(got.request.key, /:stale-j9$/);
  assert.equal(got.request.input.staleClaim, 'j9');
  assert.equal(got.request.member, 'w1');
});

test('a claim no run holds is looked at in its slot, and handed over once the owner answers', () => {
  const since = '2026-12-19T08:00:00Z';
  const now = '2026-12-19T10:30:00Z';
  const asked = decide({ ...base, labeledAt: since }, state(), { now });
  assert.deepEqual([asked.held.operation, asked.held.member, asked.held.key], ['held-claim', 'w1', `held:${since}:2`]);
  const held = { id: 'h', kind: 'comment', authorRole: 'owner', body: `Stopped.\n<!-- operator:held ${since} -->\n<!-- operator:note -->`, createdAt: '2026-12-19T09:10:00Z', url: 'https://x/pull/3#issuecomment-11' };
  const reply = { id: 'r', kind: 'comment', authorRole: 'owner', body: 'Use the first option.', createdAt: '2026-12-19T09:20:00Z', url: 'https://x/pull/3#issuecomment-12' };
  const answered = decide({ ...base, labeledAt: since, notes: [held, reply] }, state(), { now });
  assert.equal(answered.held.key, `held:${since}:2:a-12`);
  assert.equal(answered.held.input.then.operation, 'implement');
  assert.match(answered.held.input.then.key, /:held-11$/);
  assert.equal(answered.held.input.then.input.reply, reply.url);
  assert.ok(decide({ ...base, labeledAt: '2026-12-19T10:20:00Z' }, state(), { now }).skip, 'younger than heldClaimMinutes');
});

test('standalone, any claim skips', () => {
  assert.ok(decide({ ...base, labeledAt: '2026-12-19T08:00:00Z' }, state(), { standalone: true }).skip);
});

test('stalled CI is restarted even while the pull request waits on it as a skip', async () => {
  const { stalledCi } = await import('../discover.mjs');
  const waiting = { ...base, role: 'verification', labels: new Set(), ciState: 'pending', runs: [{ databaseId: 1 }] };
  assert.ok(decide(waiting, state()).skip, 'verification waits while CI runs');
  const forge = { stalledRuns: (runs) => runs, unscheduledRuns: (runs) => runs, ciRestartStep: (raw, runs) => (runs.length ? 'reopen' : null) };
  assert.equal(stalledCi(waiting, forge).step, 'reopen');
  assert.equal(stalledCi({ ...waiting, ciState: 'success' }, forge), null);
  assert.equal(stalledCi({ ...waiting, labels: new Set(['owner:onhold']) }, forge), null);
});

test('a pass ends the kept work of pull requests no longer open, and only under the runtime', () => {
  const kept = { jobs: [], waits: [{ subject: 'pr-8' }], tabs: [{ subject: 'pr-7' }, { subject: 'pr-3' }, { subject: 'issue-62' }], claims: new Map([['pr-9', {}]]) };
  const open = [{ number: 3 }];
  assert.deepEqual(endedWork(kept, open, { slotHolds: [{ subject: 'pr-6' }] }), ['pr-6', 'pr-7', 'pr-8', 'pr-9']);
  assert.deepEqual(endedWork(kept, open, { standalone: true }), []);
  assert.deepEqual(endedWork({ ...kept, tabs: null }, open), [], 'a failed tabs read ends nothing');
  const ended = passResult({ next: [], lines: ['ended: pr-7'], ended: ['pr-7'] });
  assert.equal(ended.status, 'done');
  assert.deepEqual(ended.endSubjects, ['pr-7']);
  assert.equal(ended.message, '1 ended');
  const idle = passResult({ next: [], lines: [] });
  assert.equal(idle.status, 'noop');
  assert.equal('endSubjects' in idle, false);
});

test('the task list rides on every pass result, and a pass without one publishes none', async () => {
  const { passResult: result } = await import('../discover.mjs');
  const quiet = result({ next: [], lines: [], tasks: [{ id: 'pr-1', title: 'x', phase: 'ready' }], tasksComplete: true });
  assert.equal(quiet.status, 'noop');
  assert.deepEqual([quiet.tasks.length, quiet.tasksComplete], [1, true]);
  const none = result({ next: [], lines: [] });
  assert.equal('tasks' in none, false);
  assert.equal('tasksComplete' in none, false);
});

test('a fault in the task list publishes nothing and leaves the requests alone; a failed recent read is partial', async () => {
  const { taskList, passResult: result } = await import('../discover.mjs');
  const pass = { prs: [], decisions: new Map(), issues: [], candidates: [], cleanup: [], free: [], state: { jobs: [], waits: [] } };
  assert.equal(taskList({ ...pass, prs: null }, () => ({ prs: [], issues: [] })), null);
  const next = [{ operation: 'plan', subject: 'pr-2', key: 'k' }];
  const failed = result({ next, lines: [], tasks: undefined });
  assert.deepEqual([failed.status, failed.next, 'tasks' in failed], ['done', next, false]);
  assert.deepEqual(taskList(pass, () => null), { tasks: [], tasksComplete: false });
});
