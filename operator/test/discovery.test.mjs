// Discovery against the operator-development pack's discovery contract, and the routing rows this
// repository's configuration uses. The pack's own cases come from its discovery-contract.mjs, read
// from the installed packages (INTELLIGENCE_PACKAGES, else .intelligence/packages).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';
import {
  answers, heldDecision, otherJobs, isOwnerInput, ownerInput, profileValues, roleOf, route, sameHead, slotOf, staleClaim, stageReport,
} from '../lib/discovery.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const PACKAGES = process.env.INTELLIGENCE_PACKAGES || join(ROOT, '.intelligence', 'packages');
const contract = await import(pathToFileURL(join(PACKAGES, '@ainova-systems', 'operator-development', 'skills', 'operator-contract', 'scripts', 'discovery-contract.mjs')).href);
const forge = await import(pathToFileURL(join(PACKAGES, '@ainova-systems', 'operator-development', 'skills', 'operator-contract', 'scripts', 'forge-github.mjs')).href);
const config = forge.checkOperatorConfig(JSON.parse(readFileSync(join(ROOT, 'operator', 'config.json'), 'utf8')), 'operator/config.json');
const profile = profileValues(readFileSync(join(ROOT, 'intelligence', 'rules', 'dev-project-profile.md'), 'utf8'));
const factors = profile.pr_success_factors.split(',').map((f) => f.trim());

const HEAD = 'a'.repeat(40);
let id = 0;
const note = (body, extra = {}) => ({ id: `n${++id}`, kind: 'comment', author: 'owner', authorRole: 'owner', body, createdAt: new Date(Date.UTC(2026, 11, 19, 10, 0, id)).toISOString(), url: `https://github.com/o/r/pull/1#issuecomment-${id}`, ...extra });
const report = (stage, verdict, extra = '') => note(`## ${stage} - ${verdict}\nhead: ${HEAD}${extra}\n\nfindings`);
const pr = (role, more = {}) => ({
  number: 1, role, milestone: config.milestones[role], labels: new Set(more.labels ?? []), head: HEAD, draft: false, mergeable: 'clean',
  notes: more.notes ?? [], ci: 'success.x', ciState: 'success', unresolved: 0, digests: { steps: '111111111111', body: '222222222222' }, ...more,
  ...(more.labels ? { labels: new Set(more.labels) } : {}),
});
const routed = (p) => { const r = route(p, { config, factors }); return r.skip ? { skip: true } : { operation: r.operation, ...(r.reason ? { reason: r.reason } : {}), key: r.key }; };

test('the configuration passes the forge script and the issue gate settings', () => {
  assert.equal(config.issueGate.roles.join(','), 'admin,maintain');
  assert.equal(config.labels.admitted, 'owner:admitted');
  assert.deepEqual(contract.digestExclusions(profile.digest_exclude, config), []);
});

test('stale claims follow the contract', () => {
  assert.ok(contract.assertStaleClaims(staleClaim) > 0);
});

test('held claims follow the contract', () => {
  assert.ok(contract.assertHeldClaims(heldDecision) > 0);
});

test('the queue and plan review routes follow the contract', () => {
  assert.ok(contract.assertPlanReviewRoutes((input) => {
    if (input.covered) return null;
    const notes = [];
    if (input.report !== 'none') notes.push({ ...report('Plan review', 'REVISE'), id: input.report });
    if (input.ownerInput !== 'none') notes.push({ ...note('Please keep the flag name.'), id: input.ownerInput });
    const answer = route(pr(input.milestone, { head: input.head, notes }), { config, factors });
    return answer.skip ? null : answer;
  }) > 0);
});

test('stage reports are read from their first two lines', () => {
  assert.deepEqual(stageReport(note(`## Product review (change) - APPROVE\nhead: ${HEAD} - body: 222222222222\n\ntext`)), { stage: 'Product review (change)', verdict: 'APPROVE', title: '## Product review (change) - APPROVE', head: HEAD, body: '222222222222' });
  assert.equal(stageReport(note('## Plan\n\nsteps')), null);
  assert.ok(sameHead(HEAD.slice(0, 7), HEAD));
  assert.ok(!sameHead('abc', 'abcdef0'));
});

test('owner input is unmarked text of an owner or member after the latest stage report', () => {
  const notes = [note('before'), report('Code review', 'CLEAN'), note('a pipeline note <!-- operator:note -->'), note('from outside', { authorRole: 'other' }),
    note('', { kind: 'review', state: 'commented', inline: ['inline remark'] }), note('', { kind: 'review', state: 'approved' }), note('after')];
  const got = ownerInput(notes, config);
  assert.equal(got.report.title, '## Code review - CLEAN');
  assert.deepEqual(got.input.map((item) => item.body), ['', 'after']);
  assert.ok(isOwnerInput(note('', { kind: 'review', state: 'changes_requested' }), config));
});

test('a slot comes from the slot comment, else from the branch', () => {
  const prefixes = ['feature/', 'fix/', 'ci/'];
  assert.equal(slotOf({ head: { ref: 'feature/w2-add-x' } }, [], config, prefixes), 'w2');
  assert.equal(slotOf({ head: { ref: 'fix/issue-92-x' } }, [], config, prefixes), null);
  assert.equal(slotOf({ head: { ref: 'fix/issue-92-x' } }, [note('Adopted. <!-- operator:slot w1 -->\n<!-- operator:note -->')], config, prefixes), 'w1');
  assert.equal(slotOf({ head: { ref: 'fix/x' } }, [note('<!-- operator:slot w9 -->\n<!-- operator:note -->')], config, prefixes), null);
});

test('milestone titles map to their roles', () => {
  assert.equal(roleOf('Plan Review', config), 'planReview');
  assert.equal(roleOf('Backlog', config), null);
  assert.equal(roleOf(null, config), null);
});

test('rows before the phases: outside the pipeline, on hold, closed by the owner, conflicting, revalidated', () => {
  assert.deepEqual(routed({ ...pr('development'), role: null }), { skip: true });
  assert.deepEqual(routed(pr('development', { labels: ['owner:onhold'] })), { skip: true });
  assert.deepEqual(routed(pr('humanReview', { labels: ['owner:rejected', 'owner:cancelled'] })), { operation: 'intake', key: `close:owner:cancelled:${HEAD}` });
  assert.deepEqual(routed(pr('verification', { mergeable: 'conflicting' })), { operation: 'implement', reason: 'conflict', key: `conflict:${HEAD}` });
  assert.deepEqual(routed(pr('queue', { mergeable: 'conflicting' })).operation, 'plan');
  assert.deepEqual(routed(pr('humanReview', { labels: ['owner:revalidate'], revalidateEvent: 7 })), { operation: 'verify', key: `revalidate:${HEAD}:7` });
});

test('development: implement, except while CI runs after a clean review or a terminal outcome waits for the owner', () => {
  const clean = report('Code review', 'CLEAN');
  assert.deepEqual(routed(pr('development', { notes: [clean], ciState: 'pending', ci: 'pending.x' })), { skip: true });
  assert.equal(routed(pr('development', { notes: [clean], ciState: 'pending', ci: 'pending.x', unresolved: 1 })).operation, 'implement');
  assert.deepEqual(routed(pr('development', { notes: [clean] })), { operation: 'implement', key: `implement:${HEAD}:success.x:none:${clean.id}` });
  const outcome = report('Outcome', 'MANUAL');
  assert.deepEqual(routed(pr('development', { labels: ['ai:manual'], notes: [outcome] })), { skip: true });
  const answer = note('Go with the second option.');
  assert.equal(routed(pr('development', { labels: ['ai:manual'], notes: [outcome, answer] })).key, `implement:${HEAD}:success.x:${answer.id}:${outcome.id}`);
  assert.equal(routed(pr('codeReview', { notes: [clean] })).key, `review-lost:${HEAD}:success.x:none:${clean.id}`);
});

test('verification waits for CI, then verifies', () => {
  assert.deepEqual(routed(pr('verification', { ciState: 'pending' })), { skip: true });
  assert.deepEqual(routed(pr('verification')), { operation: 'verify', key: `verify:${HEAD}:success.x:qa-none:none` });
});

test('human review: re-verify what changed, judge the product, merge on the accept', () => {
  const passed = [report('Verification', 'PASS', ' - steps: 111111111111'), note('Verified steps: 111111111111\n<!-- operator:verified 111111111111 -->\n<!-- operator:note -->'),
    note('Reviewed. <!-- operator:reviewed 222222222222 -->\n<!-- operator:note -->')];
  const approve = report('Product review (change)', 'APPROVE', ' - body: 222222222222');
  const ready = { notes: [...passed, approve], labels: ['ai:completed', 'ai:verified', 'ai:reviewed', 'ai:approved'] };
  assert.deepEqual(routed(pr('humanReview', ready)), { skip: true });
  assert.deepEqual(routed(pr('humanReview', { ...ready, labels: [...ready.labels, 'owner:accepted'], acceptedEvent: 9 })), { operation: 'merge', key: `merge:${HEAD}:9` });
  assert.equal(routed(pr('humanReview', { ...ready, digests: { steps: '333333333333', body: '222222222222' } })).key, `steps:${HEAD}:s-333333333333`);
  assert.equal(routed(pr('humanReview', { ...ready, digests: { steps: '111111111111', body: '444444444444' } })).key, `body:${HEAD}:b-444444444444`);
  assert.equal(routed(pr('mergeQueue', { ...ready, head: 'b'.repeat(40) })).key, `moved:${'b'.repeat(40)}`);
  const feedback = note('The help text still names the old flag.');
  assert.equal(routed(pr('humanReview', { ...ready, notes: [...ready.notes, feedback] })).key, `feedback:${HEAD}:${feedback.id}`);
  assert.deepEqual(routed(pr('humanReview', { ...ready, labels: ['ai:completed', 'ai:verified', 'ai:reviewed', 'owner:accepted'] })),
    { operation: 'product-review', key: `product-review:${HEAD}:222222222222:none` });
});

test('an owner reply after a question answers the wait that asked it', () => {
  const question = note('Which name?\n<!-- operator:question run1:1 -->\n<!-- operator:note -->');
  const reply = note('Use --strict.');
  const waits = [{ subject: 'pr-1', key: 'run1:1', on: 'answer' }, { subject: 'pr-2', key: 'run2:1', on: 'answer' }];
  const found = answers(waits, (n) => (n === 1 ? [question, reply] : [note('<!-- operator:question run2:1 -->')]), config);
  assert.deepEqual(found.map((item) => [item.wait.subject, item.reply.id]), [['pr-1', reply.id]]);
});

test('profile values are read without their comments', () => {
  assert.deepEqual(profileValues('- a: b <!-- c -->\n- d_e: f, g\ntext'), { a: 'b', d_e: 'f, g' });
  assert.equal(profile.operator_config, 'operator/config.json');
});

test('the issue gate asks for the stage each open, untaken issue stands at', () => {
  const issues = [{ number: 5, gate: { step: 'screen', digest: 'd5' }, closingPrs: [] }, { number: 6, gate: { step: 'admitted', digest: 'd6' }, closingPrs: [] }];
  assert.deepEqual(contract.issueGateRequests(issues, [], config).map((r) => r.key), ['screen:5:d5']);
});

test('discovery run inside a job does not wait on that job', () => {
  const jobs = [{ id: 'jabc', subject: 'queue' }, { id: 'jdef', subject: 'pr-7' }];
  assert.deepEqual(otherJobs(jobs, 'jabc-a1').map((job) => job.id), ['jdef']);
  assert.deepEqual(otherJobs(jobs, 'jabc-a12').map((job) => job.id), ['jdef']);
  assert.deepEqual(otherJobs(jobs, undefined), jobs);
  assert.deepEqual(otherJobs(jobs, 'jzzz-a1'), jobs);
});

test('a pull request no longer open ends the work the runtime keeps for it, in the shapes discovery reads', () => {
  const tabs = [
    { workflow: 'development', subject: 'pr-100', operation: 'verify', member: 'w2' },
    { workflow: 'development', subject: 'pr-99', operation: 'plan', member: 'w1' },
    { workflow: 'issues', subject: 'issue-62', operation: 'plan', member: 'w1' },
    { workflow: 'development', subject: 'queue', operation: 'intake', member: 'w1' },
  ];
  const waits = [{ subject: 'pr-98', key: 'q:1' }];
  const claims = ['pr-99', 'pr-97'];
  const open = [{ number: 99 }, { number: 102 }];
  assert.deepEqual(contract.endedSubjects({ slotHolds: [], waits, tabs, claims }, open), ['pr-97', 'pr-98', 'pr-100']);
  assert.deepEqual(contract.endedSubjects({ waits: [], tabs: [], claims: [] }, open), []);
  assert.throws(() => contract.endedSubjects({ tabs }, undefined));
});
