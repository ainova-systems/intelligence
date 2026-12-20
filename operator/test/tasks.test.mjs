// The task list discovery publishes (lib/tasks.mjs): one card per logical task from issue to merge,
// the real stages and owner waits, the runtime contract's limits, and a partial list - never an empty
// one - when a read fails.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { buildTasks, clip, LIMITS, safeLink } from '../lib/tasks.mjs';

const config = JSON.parse(readFileSync(new URL('../config.json', import.meta.url), 'utf8'));
const workflow = 'development';
const REPO = 'https://github.com/o/r';
const pr = (number, more = {}) => ({
  number, url: `${REPO}/pull/${number}`, title: `Change ${number}`, role: 'development', milestone: 'Development',
  labels: new Set(), notes: [], closes: [], createdAt: '2026-12-18T10:00:00Z', ...more,
});
const issue = (number, more = {}) => ({
  number, url: `${REPO}/issues/${number}`, title: `Request ${number}`, state: 'open', trusted: true, closingPrs: [],
  createdAt: '2026-12-17T10:00:00Z', revisedAt: '2026-12-17T11:00:00Z', ...more,
});
const build = (input) => buildTasks({ prs: [], issues: [], recent: { prs: [], issues: [] }, config, workflow, ...input });
const byId = (list) => new Map(list.tasks.map((task) => [task.id, task]));

test('an issue and the pull request that delivers it are one card, keyed by the issue', () => {
  const list = build({ prs: [pr(99, { closes: [62] })], issues: [issue(62)], decisions: new Map([[99, { request: { operation: 'implement', input: {} } }]]) });
  assert.equal(list.tasks.length, 1);
  const [task] = list.tasks;
  assert.equal(task.id, 'issue-62');
  assert.deepEqual(task.subjects, [{ workflow, subject: 'issue-62' }, { workflow, subject: 'pr-99' }]);
  assert.deepEqual(task.links.map((link) => link.ref), [`${REPO}/pull/99`, `${REPO}/issues/62`]);
  assert.equal(task.phase, 'in_progress');
  assert.equal(task.stage, 'development');
  assert.equal(task.next, 'the runtime implements the next round');
});

test('the card keeps its id when the platform, not the body, links the pull request to the issue', () => {
  const list = build({ prs: [pr(99)], issues: [issue(62, { closingPrs: [{ number: 99, state: 'open' }] })] });
  assert.deepEqual(list.tasks.map((task) => task.id), ['issue-62']);
});

test('the queue milestone shows whether planning started', () => {
  const queued = pr(5, { role: 'queue', milestone: 'In Queue' });
  assert.deepEqual(pick(build({ prs: [queued] }).tasks[0]), ['ready', 'waiting for planning']);
  assert.deepEqual(pick(build({ prs: [queued], jobs: [{ subject: 'pr-5', status: 'running' }] }).tasks[0]), ['in_progress', 'planning']);
  const reviewed = { ...queued, notes: [{ body: `## Plan review - REVISE\nhead: ${'a'.repeat(40)}\n`, createdAt: '2026-12-19T10:00:00Z' }] };
  assert.deepEqual(pick(build({ prs: [reviewed] }).tasks[0]), ['in_progress', 'plan review']);
});
const pick = (task) => [task.phase, task.stage];

test('a question on the task waits for the owner, from the runtime wait or the label', () => {
  const asked = build({ prs: [pr(7, { closes: [3] })], issues: [issue(3)], waits: [{ subject: 'pr-7', key: 'k' }] }).tasks[0];
  assert.equal(asked.needsOwner, true);
  assert.equal(asked.why, 'a question waits for the owner');
  const labelled = build({ prs: [pr(7, { labels: new Set([config.labels.question]) })] }).tasks[0];
  assert.equal(labelled.needsOwner, true);
  assert.equal(build({ prs: [pr(7)] }).tasks[0].needsOwner, false);
});

test('owner review needs the owner until the pull request is accepted', () => {
  const review = pr(8, { role: 'humanReview', milestone: 'Human Review' });
  const waiting = build({ prs: [review], decisions: new Map([[8, { skip: 'waiting for the owner' }]]) }).tasks[0];
  assert.deepEqual([waiting.phase, waiting.stage, waiting.needsOwner, waiting.next], ['review', 'owner review', true, 'the owner accepts or returns it']);
  const accepted = build({ prs: [{ ...review, labels: new Set([config.labels.accepted]) }], decisions: new Map([[8, { request: { operation: 'merge', input: {} } }]]) }).tasks[0];
  assert.equal(accepted.needsOwner, false);
});

test('an ai:manual or ai:failed outcome needs the owner only until they answer it', () => {
  for (const label of ['ai:manual', 'ai:failed']) {
    const stopped = pr(12, { labels: new Set([label]) });
    const unanswered = build({ prs: [stopped], decisions: new Map([[12, { skip: `${label} waits for the owner` }]]) }).tasks[0];
    assert.equal(unanswered.needsOwner, true, label);
    const answered = build({ prs: [stopped], decisions: new Map([[12, { request: { operation: 'implement', input: {} } }]]) }).tasks[0];
    assert.equal(answered.needsOwner, false, label);
  }
});

test('an unreadable time is left out rather than failing the list', () => {
  const list = build({ issues: [issue(13, { revisedAt: 'not a time', createdAt: undefined })] });
  assert.equal(list.tasks[0].updatedAt, undefined);
  assert.equal(list.tasksComplete, true);
});

test('a hold is the owner\'s, but not an action asked of them', () => {
  const held = build({ prs: [pr(9, { labels: new Set([config.labels.onhold]) })], decisions: new Map([[9, { skip: 'owner:onhold stands' }]]) }).tasks[0];
  assert.deepEqual([held.why, held.needsOwner], ['held by the owner', false]);
});

test('queue issues show the gate, admission and intake', () => {
  const list = byId(build({
    issues: [
      issue(1),
      issue(2, { trusted: false, gate: { step: 'wait', reason: 'assessment concerns: owner:admitted is not applied' } }),
      issue(3, { trusted: false, gate: { step: 'screen', reason: 'the screen has not judged this text' } }),
      issue(4, { trusted: false, gate: { step: 'rejected', reason: 'the screen rejected this text' } }),
    ],
    candidates: [1],
    freeSlots: 0,
  }));
  assert.deepEqual(pick(list.get('issue-1')), ['ready', 'queued']);
  assert.equal(list.get('issue-1').next, 'intake takes it when a slot frees');
  assert.deepEqual([...pick(list.get('issue-2')), list.get('issue-2').needsOwner], ['backlog', 'waiting for admission', true]);
  assert.deepEqual([...pick(list.get('issue-3')), list.get('issue-3').needsOwner], ['backlog', 'screening', false]);
  assert.deepEqual([...pick(list.get('issue-4')), list.get('issue-4').needsOwner], ['backlog', 'screen rejected', false]);
});

test('the shared queue subject is never attached to a card', () => {
  const list = build({ prs: [pr(10)], issues: [issue(11)], candidates: [11], jobs: [{ subject: 'queue', status: 'running' }], waits: [{ subject: 'queue', key: 'q' }] });
  for (const task of list.tasks) {
    assert.ok(task.subjects.every((s) => s.subject !== 'queue'));
    assert.equal(task.needsOwner, false);
  }
});

test('finished tasks within the window are done or cancelled; a closed attempt of an open issue adds no card', () => {
  const list = byId(build({
    issues: [issue(20)],
    candidates: [20],
    recent: {
      prs: [
        { number: 30, url: `${REPO}/pull/30`, title: 'Merged', state: 'merged', closedAt: '2026-12-19T10:00:00Z', labels: [], closes: [21] },
        { number: 31, url: `${REPO}/pull/31`, title: 'Rejected attempt', state: 'closed', closedAt: '2026-12-19T11:00:00Z', labels: [config.labels.rejected], closes: [20] },
        { number: 32, url: `${REPO}/pull/32`, title: 'Dropped', state: 'closed', closedAt: '2026-12-19T12:00:00Z', labels: [config.labels.cancelled], closes: [] },
      ],
      issues: [
        { number: 21, url: `${REPO}/issues/21`, title: 'Delivered', stateReason: 'completed', closedAt: '2026-12-19T10:01:00Z' },
        { number: 22, url: `${REPO}/issues/22`, title: 'Declined', stateReason: 'not_planned', closedAt: '2026-12-19T09:00:00Z' },
      ],
    },
  }));
  assert.deepEqual([...list.keys()].sort(), ['issue-20', 'issue-21', 'issue-22', 'pr-32']);
  assert.deepEqual([list.get('issue-20').phase], ['ready']);
  assert.deepEqual([list.get('issue-21').phase, list.get('issue-21').outcome], ['done', 'merged']);
  assert.deepEqual(list.get('issue-21').subjects.map((s) => s.subject), ['issue-21', 'pr-30']);
  assert.deepEqual([list.get('issue-22').phase, list.get('issue-22').outcome], ['cancelled', 'not planned']);
  assert.deepEqual([list.get('pr-32').phase, list.get('pr-32').outcome], ['cancelled', 'cancelled']);
});

test('an issue a merged pull request delivers is done while intake closes it', () => {
  const task = build({ issues: [issue(40, { closingPrs: [{ number: 41, state: 'merged' }] })], cleanup: [40] }).tasks[0];
  assert.deepEqual([task.phase, task.outcome, task.next], ['done', 'merged', 'intake closes the issue']);
});

test('a failed read of finished tasks publishes a partial list, never an empty or shorter complete one', () => {
  const list = build({ prs: [pr(50)], recent: null });
  assert.equal(list.tasksComplete, false);
  assert.deepEqual(list.tasks.map((task) => task.id), ['pr-50']);
  assert.equal(build({ prs: [pr(50)] }).tasksComplete, true);
  assert.deepEqual(build({ recent: { prs: [], issues: [] } }), { tasks: [], tasksComplete: true });
});

test('cards stay within the contract: limits, plain text, HTTPS links, absent fields left out', () => {
  const long = pr(60, { title: `A\u0007title\n${'x'.repeat(400)}`, url: 'http://insecure.test/pull/60' });
  const task = build({ prs: [long] }).tasks[0];
  assert.ok(task.title.length <= LIMITS.title);
  assert.doesNotMatch(task.title, /[\u0000-\u001f]/);
  assert.equal(task.links, undefined);
  for (const [key, value] of Object.entries(task)) assert.notEqual(value, undefined, key);
  assert.ok(['backlog', 'ready', 'in_progress', 'review', 'done', 'cancelled'].includes(task.phase));
  assert.match(task.updatedAt, /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/);
  assert.equal(clip('a\tb\u0000c', 60), 'a b c');
  assert.equal(safeLink('x', 'javascript:alert(1)'), null);
  assert.equal(safeLink('x', `https://h/${'p'.repeat(600)}`), null);
});

test('past the card limit the list is partial', () => {
  const many = Array.from({ length: LIMITS.tasks + 5 }, (_, i) => issue(i + 1));
  const list = build({ issues: many });
  assert.equal(list.tasks.length, LIMITS.tasks);
  assert.equal(list.tasksComplete, false);
});

test('two open pull requests delivering one issue keep a card each', () => {
  const list = build({ prs: [pr(70, { closes: [5] }), pr(71, { closes: [5] })], issues: [issue(5)] });
  assert.deepEqual(list.tasks.map((task) => task.id), ['issue-5', 'pr-71']);
  const second = list.tasks[1];
  assert.deepEqual(second.subjects, [{ workflow, subject: 'pr-71' }]);
  assert.deepEqual(second.links.map((link) => link.ref), [`${REPO}/pull/71`]);
});
