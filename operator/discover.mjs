#!/usr/bin/env node
// Discovery for this repository's Operator workflow (profile operator_discover): reads the open pull
// requests, the issue queue, the runtime's jobs, waits and claims, and asks for each subject's next
// operation as the operator-development pack's discovery contract says
// (operator-contract > references/discovery-contract.md). The decisions are operator/lib/discovery.mjs;
// this file reads and writes.
//
//   node operator/discover.mjs                     the runtime's discovery operation (contract 1)
//   node operator/discover.mjs --standalone        the next skill for each pull request, as text
//   node operator/discover.mjs --request <n>       {"next": [...]} or {"skip": "..."} for one pull request
//   node operator/discover.mjs --steps-digest <n>  the steps digest of a pull request
//   node operator/discover.mjs --body-digest <n> [--body <path>]   its body digest, or that file's
//   node operator/discover.mjs --owner-input <n>   the owner input since the latest stage report
//   node operator/discover.mjs --tasks             the task list a pass would publish, writing nothing
//
// The pack scripts are read from the installed packages (`.intelligence/packages`, or
// INTELLIGENCE_PACKAGES). Under `operator run --dry-run` (OPERATOR_DRY_RUN) it delivers no answer and
// restarts no CI: it only lists what it would do.
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import {
  answers, fingerprint, heldDecision, listOf, otherJobs, ownerInput, profileValues, roleOf, route, slotOf, staleClaim, urlNumber,
} from './lib/discovery.mjs';
import { buildTasks, RECENT_DAYS, RECENT_LIMIT } from './lib/tasks.mjs';

if (process.argv.includes('--describe')) {
  process.stdout.write('{"contract": 1}\n');
  process.exit(0);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
export const PACKAGES = process.env.INTELLIGENCE_PACKAGES || join(ROOT, '.intelligence', 'packages');
const CONTRACT = join(PACKAGES, '@ainova-systems', 'operator-development', 'skills', 'operator-contract', 'scripts');
const load = (path) => import(pathToFileURL(path).href);

const forgeLib = await load(join(CONTRACT, 'forge-github.mjs'));
const { digestExclusions, endedSubjects, issueCandidates, issueCleanup, issueGateRequests } = await load(join(CONTRACT, 'discovery-contract.mjs'));
const { admitQueueRequests } = await load(join(CONTRACT, 'queue-items.mjs'));
const { heldCommentFor, HELD_CLAIM_MINUTES } = await load(join(CONTRACT, 'held-claim.mjs'));
const { digests, qaEntries, matchedQaLines } = await load(join(PACKAGES, '@ainova-systems', 'core', 'skills', 'git-verify-pr', 'scripts', 'digest.mjs'));

const profile = profileValues(readFileSync(join(ROOT, 'intelligence', 'rules', 'dev-project-profile.md'), 'utf8'));
const configPath = process.env.OPERATOR_CONFIG || join(ROOT, profile.operator_config || 'operator/config.json');
const config = forgeLib.operatorConfig(configPath);
const section = profile.verify_section || 'Manual Verification';
const exclude = digestExclusions(profile.digest_exclude || 'none', config);
const factors = listOf(profile.pr_success_factors || 'ai:verified, ai:reviewed');
const prefixes = listOf(profile.branch_prefixes || 'feature/, bugfix/, hotfix/');
const workflow = config.workflow ?? 'development';
const dryRun = Boolean(process.env.OPERATOR_DRY_RUN);

/** The standing checks file profile qa_checks resolves to, or null. */
function qaChecksFile() {
  const value = profile.qa_checks || 'auto';
  if (value === 'none') return null;
  const path = join(ROOT, value === 'auto' ? 'docs/qa-checks.md' : value);
  return existsSync(path) ? path : null;
}

/** The steps and body digests of a body, as core's git-verify-pr > Digests computes them. */
function digestsOf(number, body) {
  const file = qaChecksFile();
  const qaLines = file ? matchedQaLines(qaEntries(readFileSync(file, 'utf8')), forgeLib.prFiles(number).files) : [];
  return digests(body, { section, exclude, qaLines });
}

function operatorCli(args) {
  return execFileSync('operator', args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], timeout: 30_000, shell: process.platform === 'win32' });
}

/** The runtime's queued and running jobs, open waits, kept tabs and claims records. */
function runtimeState() {
  const jobs = otherJobs(['queued', 'running'].flatMap((status) => JSON.parse(operatorCli(['jobs', '--status', status, '--json']))), process.env.OPERATOR_RUN_ID);
  const waits = JSON.parse(operatorCli(['waits', '--json'])).filter((wait) => (wait.status ?? 'open') === 'open');
  const claims = new Map(JSON.parse(operatorCli(['state', 'list', 'claims'])).map((item) => [item.key, item.value ?? {}]));
  // A failed tabs read ends nothing this pass and stops nothing else (discovery-contract.md > Ended work).
  let tabs = null;
  try { tabs = JSON.parse(operatorCli(['tabs', '--json'])); } catch { tabs = null; }
  return { jobs, waits, tabs, claims };
}

const NOTHING = { jobs: [], waits: [], tabs: [], claims: new Map() };

/**
 * The pull requests and issues closed within the task list's window (lib/tasks.mjs), newest first and
 * at most RECENT_LIMIT of each, or null when the read fails: the list is then published as partial,
 * never as one in which those tasks ended.
 */
function readRecent(now = Date.now()) {
  const since = new Date(now - RECENT_DAYS * 86_400_000).toISOString().slice(0, 10);
  try {
    const prs = JSON.parse(forgeLib.gh(['pr', 'list', '--state', 'closed', '--search', `closed:>=${since}`, '--limit', String(RECENT_LIMIT),
      '--json', 'number,url,title,body,state,closedAt,labels']))
      .map((raw) => ({
        number: raw.number, url: raw.url, title: raw.title, state: String(raw.state ?? '').toLowerCase(), closedAt: raw.closedAt,
        labels: (raw.labels ?? []).map((label) => label.name), closes: forgeLib.closesOf(raw.body, forgeLib.repositoryOf(raw.url)),
      }));
    const issues = config.issues ? JSON.parse(forgeLib.gh(['issue', 'list', '--state', 'closed', '--search', `closed:>=${since}`, '--limit', String(RECENT_LIMIT),
      '--json', 'number,url,title,stateReason,closedAt']))
      .map((raw) => ({ number: raw.number, url: raw.url, title: raw.title, closedAt: raw.closedAt, stateReason: String(raw.stateReason ?? 'completed').toLowerCase() })) : [];
    return { prs, issues };
  } catch {
    return null;
  }
}

/** What discovery reads about one open pull request. */
function readPr(pr, { needThreads = true } = {}) {
  const role = roleOf(pr.milestone, config);
  if (!role) return { ...pr, role, notes: [], labels: new Set(pr.labels), head: pr.head.sha, slot: null };
  const notes = forgeLib.notes(pr.number, forgeLib.gh, config);
  const read = { ...pr, role, notes, labels: new Set(pr.labels), head: pr.head.sha, slot: slotOf(pr, notes, config, prefixes) };
  const events = forgeLib.events(pr.number);
  const last = (label, event = 'labeled') => events.filter((e) => e.event === event && e.label === label).at(-1);
  read.labeledAt = last(config.labels.processing)?.createdAt ?? null;
  read.acceptedEvent = last(config.labels.accepted)?.id ?? null;
  read.revalidateEvent = last(config.labels.revalidate)?.id ?? null;
  const runs = forgeLib.readRuns(read.head);
  read.runs = runs;
  read.ciState = forgeLib.ciFromRuns(runs, config, read.head);
  read.ci = `${read.ciState}.${forgeLib.ciRunsMark(runs, config)}`;
  read.digests = digestsOf(pr.number, pr.body ?? '');
  read.unresolved = needThreads && role === 'development' ? forgeLib.readUnresolvedThreads(pr.number) : null;
  return read;
}

/** A routed request in the runtime's shape. */
function request(pr, routed, extra = {}) {
  return {
    operation: routed.operation,
    subject: `pr-${pr.number}`,
    key: routed.key + (extra.suffix ?? ''),
    ...(pr.slot ? { member: pr.slot } : {}),
    input: { pr: pr.number, head: pr.head, milestone: pr.milestone, ...(pr.ciState ? { ci: pr.ciState } : {}), qa: 'none', ...(routed.reason ? { reason: routed.reason } : {}), ...(extra.input ?? {}) },
  };
}

/**
 * The decision for one pull request: a request, a skip, or a held-claim request. `state` is the
 * runtime's; standalone it is empty and a claim always skips.
 */
export function decide(pr, state, { standalone = false, now = new Date().toISOString() } = {}) {
  const L = config.labels;
  if (!pr.role) return { skip: 'not in a pipeline milestone' };
  if (pr.labels.has(L.onhold)) return { skip: `${L.onhold} stands` };
  const subject = `pr-${pr.number}`;
  if (state.jobs.some((job) => job.subject === subject)) return { skip: 'a job covers it' };
  if (state.waits.some((wait) => wait.subject === subject)) return { skip: 'an open question waits for the owner' };
  let suffix = '';
  let input = {};
  if (pr.labels.has(L.processing)) {
    if (standalone) return { skip: `${L.processing} stands` };
    const record = state.claims.get(subject) ?? null;
    const stale = staleClaim({ claimed: true, record, labeledAt: pr.labeledAt, jobs: state.jobs });
    if (stale) {
      suffix = `:stale-${stale}`;
      input = { staleClaim: stale };
    } else {
      const minutes = config.heldClaimMinutes ?? HELD_CLAIM_MINUTES;
      const heldNote = pr.labeledAt ? heldCommentFor(pr.notes, pr.labeledAt) : undefined;
      const answer = heldNote ? ownerInput(pr.notes, config, heldNote).input[0] : undefined;
      const decision = heldDecision({
        subject, claimed: true, record, labeledAt: pr.labeledAt, jobs: state.jobs, now, minutes,
        held: heldNote ? { since: pr.labeledAt, at: heldNote.createdAt } : null, answeredAt: answer?.createdAt ?? null,
      });
      if (!decision || decision === 'wait') return { skip: `${L.processing} stands` };
      if (!pr.slot) return { skip: `${L.processing} stands with no run behind it, and the pull request names no slot` };
      const periods = Math.floor((Date.parse(now) - Date.parse(pr.labeledAt)) / (minutes * 60000));
      const held = { operation: 'held-claim', subject, member: pr.slot, key: `held:${pr.labeledAt}:${periods}`, input: { pr: pr.number, since: pr.labeledAt, minutes } };
      if (decision !== 'answered') return { held };
      held.key += `:a-${urlNumber(answer.url)}`;
      const routed = route(pr, { config, factors });
      if (routed.operation && routed.operation !== 'merge') {
        held.input.then = request(pr, routed, { suffix: `:held-${urlNumber(heldNote.url)}`, input: { heldClaim: heldNote.url, reply: answer.url } });
        held.input.heldCommentAt = heldNote.createdAt;
        held.input.reply = answer.url;
      }
      return { held };
    }
  }
  const routed = route(pr, { config, factors });
  if (routed.skip) return routed;
  return { request: request(pr, routed, { suffix, input }) };
}

/**
 * The restart step a pull request's stalled CI needs now, `{ raw, unscheduled, step }`, or null: a
 * deciding run the forge never gave a job, restarted one step per pass whatever the pull request waits
 * for, since a head waiting on CI is usually a skip (discovery-contract.md > Stalled CI).
 */
export function stalledCi(pr, forge = forgeLib) {
  if (!pr.role || pr.ciState !== 'pending' || pr.labels.has(config.labels.onhold)) return null;
  const stalled = forge.stalledRuns(pr.runs, config);
  const unscheduled = stalled.length ? forge.unscheduledRuns(stalled) : [];
  const raw = { number: pr.number, headRefOid: pr.head, comments: pr.notes.filter((note) => note.kind === 'comment') };
  const step = forge.ciRestartStep(raw, unscheduled);
  return step ? { raw, unscheduled, step } : null;
}

const STANDALONE_SKILL = {
  intake: 'operator-intake', plan: 'operator-plan', implement: 'operator-implement', verify: 'operator-verify', merge: 'operator-merge',
};

/** One discovery pass: every request, every skip, and the writes it made or would make. */
function pass({ standalone = false, slotHolds = [], readOnly = false } = {}) {
  const writes = !dryRun && !readOnly;
  const state = standalone ? NOTHING : runtimeState();
  const open = forgeLib.listPrs();
  const prs = open.map((pr) => readPr(pr));
  const next = [];
  const lines = [];
  const notesOf = new Map(prs.map((pr) => [pr.number, pr.notes]));
  const decisions = new Map();

  // Owner answers to the questions runs asked on their pull requests resume the operation that asked.
  if (!standalone) {
    for (const { wait, reply } of answers(state.waits, (n) => notesOf.get(n), config)) {
      const args = ['trigger', wait.workflow ?? workflow, wait.on ?? 'answer', '--subject', wait.subject, '--key', wait.key,
        '--input', JSON.stringify({ question: wait.key, reply: reply.url }), '--id', `answer:${wait.subject}:${wait.key}:${urlNumber(reply.url)}`];
      if (writes) operatorCli(args);
      lines.push(`${!writes ? 'would deliver' : 'delivered'} the owner's answer to ${wait.key} on ${wait.subject}`);
    }
  }

  for (const pr of prs) {
    if (!standalone) {
      const restart = stalledCi(pr);
      if (restart) {
        if (writes) forgeLib.restartCi(restart.raw, restart.unscheduled, restart.step, { config });
        lines.push(`${!writes ? 'would restart' : 'restarted'} CI of #${pr.number} (${restart.step})`);
      }
    }
    const decision = decide(pr, state, { standalone });
    decisions.set(pr.number, decision);
    if (decision.held) { next.push(decision.held); lines.push(`#${pr.number}: held-claim (${decision.held.key})`); continue; }
    if (decision.skip) { if (pr.role) lines.push(`#${pr.number} waits: ${decision.skip}`); continue; }
    next.push(decision.request);
    lines.push(standalone
      ? `pr-${pr.number}: ${decision.request.operation === 'product-review' ? `/${profile.product_review_skill}` : `/${STANDALONE_SKILL[decision.request.operation] ?? decision.request.operation}`} ${pr.number}`
      : `#${pr.number}: ${decision.request.operation} (${decision.request.key})`);
  }

  // The issue queue: the gate's judgements, then intake into a free slot.
  const pipeline = prs.filter((pr) => pr.role);
  const issues = forgeLib.listIssues(forgeLib.gh, config);
  for (const gate of issueGateRequests(issues, open, config)) {
    next.push(gate);
    lines.push(standalone ? `issue-${gate.input.issue}: ${gate.operation === 'assess' ? '/operator-judge-issue' : 'issue-gate.mjs screen'} ${gate.input.issue}` : `#${gate.input.issue}: ${gate.operation} (${gate.key})`);
  }
  const held = new Set(pipeline.map((pr) => pr.slot).filter(Boolean));
  const free = config.slots.filter((slot) => !held.has(slot));
  const candidates = issueCandidates(issues, open);
  const cleanup = issueCleanup(issues);
  if (candidates.length + cleanup.length > 0) {
    if (free.length === 0) lines.push(`waits: no free slot for ${candidates.length} queue issue(s)`);
    else if (state.jobs.some((job) => job.subject === 'queue')) lines.push('waits: an intake job runs');
    else {
      const key = `intake:${fingerprint({
        candidates: candidates.map((issue) => [issue.number, issue.revisedAt]),
        cleanup: cleanup.map((issue) => issue.number),
        prs: pipeline.map((pr) => [pr.number, pr.head]),
        quotas: config.quotas ?? {},
      })}`;
      next.push({ operation: 'intake', subject: 'queue', member: free[0], key, input: {} });
      lines.push(standalone ? 'queue: /operator-intake' : `queue: intake in ${free[0]} (${candidates.map((issue) => `#${issue.number}`).join(', ') || 'cleanup'})`);
    }
  }
  // Work the runtime still keeps for a pull request that is no longer open ends, so its tabs close and its
  // waits end (operator-contract > discovery-contract.md > Ended work). By hand nothing ends.
  const ended = endedWork(state, open, { standalone, slotHolds });
  if (ended.length) lines.push(`ended: ${ended.join(', ')}`);
  const list = standalone ? null : taskList({ prs, decisions, issues, candidates, cleanup, free, state });
  if (list) lines.push(`tasks: ${list.tasks.length}${list.tasksComplete ? '' : ' (partial)'}`);
  return { next: admitQueueRequests(next, config), lines, ended, ...(list ?? {}) };
}

/**
 * The task list of this pass, or null when it cannot be built: a fault in the list never changes the
 * requests, the ended work or the run's status, and publishing nothing keeps the runtime's last list.
 */
export function taskList({ prs, decisions, issues, candidates, cleanup, free, state }, recent = readRecent) {
  try {
    return buildTasks({
      prs, decisions, issues, candidates: candidates.map((issue) => issue.number), cleanup: cleanup.map((issue) => issue.number),
      freeSlots: free.length, waits: state.waits, jobs: state.jobs, recent: recent(), config, workflow,
    });
  } catch (error) {
    process.stderr.write(`tasks: not published: ${String(error?.message || error).split('\n')[0]}\n`);
    return null;
  }
}

/** The pull requests no longer open whose work the runtime still keeps; by hand, none. */
export function endedWork(state, open, { standalone = false, slotHolds = [] } = {}) {
  if (standalone || !Array.isArray(state.tabs)) return [];
  return endedSubjects({ slotHolds, waits: state.waits, tabs: state.tabs, claims: [...state.claims.keys()] }, open);
}

/** The runtime result of one pass: ended work is named in endSubjects and counts as done. */
export function passResult({ next, lines, ended = [], tasks, tasksComplete }) {
  const counts = [...new Set(next.map((r) => r.operation))].map((op) => `${next.filter((r) => r.operation === op).length} ${op}`);
  if (ended.length) counts.push(`${ended.length} ended`);
  return {
    status: next.length || ended.length ? 'done' : 'noop', message: counts.join(', ') || 'nothing to start', evidence: lines, next,
    ...(ended.length ? { endSubjects: ended } : {}),
    // The task list rides on every pass, whatever it requests (lib/tasks.mjs).
    ...(Array.isArray(tasks) ? { tasks, tasksComplete: tasksComplete === true } : {}),
  };
}

function argument(flag) {
  const at = process.argv.indexOf(flag);
  if (at < 0) return null;
  const value = process.argv[at + 1];
  if (!value || value.startsWith('--')) throw new Error(`${flag} needs a value`);
  return value;
}

function main() {
  const one = (flag) => { const value = argument(flag); return value === null ? null : Number(value.replace('#', '')); };
  if (process.argv.includes('--standalone')) {
    const { lines } = pass({ standalone: true });
    process.stdout.write(`${lines.length ? lines.join('\n') : 'nothing to do'}\n`);
    return;
  }
  if (process.argv.includes('--tasks')) {
    const { tasks, tasksComplete } = pass({ readOnly: true });
    process.stdout.write(`${JSON.stringify(tasks ? { tasks, tasksComplete } : { error: 'the task list could not be built' }, null, 2)}\n`);
    return;
  }
  const requestFor = one('--request');
  if (requestFor !== null) {
    const pr = readPr(forgeLib.viewPr(requestFor));
    const decision = decide(pr, NOTHING, { standalone: true });
    process.stdout.write(`${JSON.stringify(decision.request ? { next: [decision.request] } : { skip: decision.skip })}\n`);
    return;
  }
  const stepsFor = one('--steps-digest');
  if (stepsFor !== null) { process.stdout.write(`${digestsOf(stepsFor, forgeLib.prBody(stepsFor)).steps}\n`); return; }
  const bodyFor = one('--body-digest');
  if (bodyFor !== null) {
    const file = argument('--body');
    process.stdout.write(`${digestsOf(bodyFor, file ? readFileSync(file, 'utf8') : forgeLib.prBody(bodyFor)).body}\n`);
    return;
  }
  const inputFor = one('--owner-input');
  if (inputFor !== null) { process.stdout.write(`${JSON.stringify(ownerInput(forgeLib.notes(inputFor, forgeLib.gh, config), config))}\n`); return; }
  if (!process.env.OPERATOR_INPUT) throw new Error('usage: discover.mjs [--standalone | --tasks | --request <n> | --steps-digest <n> | --body-digest <n> [--body <path>] | --owner-input <n>], or under the runtime');

  const input = JSON.parse(readFileSync(process.env.OPERATOR_INPUT, 'utf8'));
  let result;
  try {
    result = passResult(pass({ slotHolds: Array.isArray(input.slotHolds) ? input.slotHolds : [] }));
  } catch (error) {
    result = { status: 'failed', failure: { reason: String(error?.stderr || error?.message || error).split('\n')[0].slice(0, 500), retryable: true } };
  }
  writeFileSync(process.env.OPERATOR_RESULT, `${JSON.stringify({ contract: 1, ...result }, null, 2)}\n`);
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  try {
    main();
  } catch (error) {
    process.stderr.write(`${String(error?.stderr || error?.message || error).trim()}\n`);
    process.exitCode = error instanceof forgeLib.UsageError ? 2 : 1;
  }
}
