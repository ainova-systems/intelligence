// The task list this repository's discovery publishes for `operator tasks` (the runtime's tasks
// contract): one card per logical task. An issue and the pull request that delivers it are one task,
// keyed `issue-<n>` from the issue's first appearance to its merge, so the card never changes id when
// intake opens the pull request; a pull request that closes no issue is `pr-<n>`. Every card is built
// from what discovery already read - the open pull requests and its decision for each, the queue issues
// and the runtime's waits - plus one read of recently closed items, so a finished task stays visible for
// RECENT_DAYS. Nothing here writes, routes or decides a next operation; cards carry no issue or pull
// request text beyond its title, no command, no session and no runtime id.

import { newestReport } from './discovery.mjs';

export const RECENT_DAYS = 14;
export const RECENT_LIMIT = 100;
export const LIMITS = {
  tasks: 1000, bytes: 1024 * 1024, id: 200, title: 300, stage: 60, outcome: 60, why: 500, next: 300,
  description: 2000, links: 10, linkName: 60, linkRef: 500, subjects: 20,
};

/** Milestone role -> where the card stands (operator_config `milestones`). */
const STAGES = {
  queue: { phase: 'ready', stage: 'waiting for planning' },
  planReview: { phase: 'in_progress', stage: 'plan review' },
  development: { phase: 'in_progress', stage: 'development' },
  codeReview: { phase: 'review', stage: 'code review' },
  verification: { phase: 'review', stage: 'verification' },
  humanReview: { phase: 'review', stage: 'owner review' },
  mergeQueue: { phase: 'review', stage: 'merge queue' },
};

const NEXT_OPERATION = {
  plan: 'the runtime plans it',
  'plan-review': 'the runtime reviews the plan',
  implement: 'the runtime implements the next round',
  review: 'the runtime reviews the code',
  'product-review': 'the runtime reviews it as product',
  verify: 'the runtime verifies it',
  merge: 'the runtime merges it',
  'held-claim': 'the runtime checks the claim in its slot',
};

/** One line of plain text within `max` characters: control characters become spaces. */
export function clip(text, max) {
  const line = String(text ?? '').replace(/[\u0000-\u001f\u007f-\u009f]+/g, ' ').replace(/\s+/g, ' ').trim();
  return line.length > max ? `${line.slice(0, max - 3).trimEnd()}...` : line;
}

/** A link the person may open: HTTPS only, within the limits, else nothing. */
export function safeLink(name, ref) {
  const url = String(ref ?? '');
  if (url.length > LIMITS.linkRef || !/^https:\/\/[^\s/?#]+[^\s]*$/.test(url)) return null;
  return { name: clip(name, LIMITS.linkName), ref: url };
}

const latest = (times) => times.filter((time) => time && !Number.isNaN(Date.parse(time)))
  .reduce((newest, time) => (!newest || Date.parse(time) > Date.parse(newest) ? time : newest), null);
const iso = (time) => (time && !Number.isNaN(Date.parse(time)) ? new Date(Date.parse(time)).toISOString() : null);

/** A card in the contract's shape: limits applied, absent optional fields left out. */
function card({ id, title, phase, stage, outcome, needsOwner, why, next, updatedAt, description, links = [], subjects = [] }) {
  const task = { id: clip(id, LIMITS.id), title: clip(title, LIMITS.title) || id, phase };
  if (stage) task.stage = clip(stage, LIMITS.stage);
  if (outcome !== undefined) task.outcome = outcome === null ? null : clip(outcome, LIMITS.outcome);
  if (needsOwner !== undefined) task.needsOwner = Boolean(needsOwner);
  if (why) task.why = clip(why, LIMITS.why);
  if (next) task.next = clip(next, LIMITS.next);
  if (iso(updatedAt)) task.updatedAt = iso(updatedAt);
  if (description) task.description = clip(description, LIMITS.description);
  const kept = links.filter(Boolean).slice(0, LIMITS.links);
  if (kept.length) task.links = kept;
  const seen = new Set();
  const unique = subjects.filter((s) => !seen.has(`${s.workflow}\u0000${s.subject}`) && seen.add(`${s.workflow}\u0000${s.subject}`)).slice(0, LIMITS.subjects);
  if (unique.length) task.subjects = unique;
  return task;
}

const issueLink = (issue) => safeLink(`issue #${issue.number}`, issue.url);
const prLink = (pr) => safeLink(`pull request #${pr.number}`, pr.url);
const delivered = (issues, pr) => (issues.length
  ? `${issues.map((n) => `Issue #${n}`).join(', ')}, delivered by pull request #${pr.number}.`
  : `Pull request #${pr.number}.`);

/** The issues each open pull request delivers: those its body closes, and those the platform links to it. */
function deliveredIssues(prs, issues) {
  const byPr = new Map(prs.map((pr) => [pr.number, new Set(pr.closes ?? [])]));
  for (const issue of issues) {
    for (const closing of issue.closingPrs ?? []) {
      if (closing.state === 'open' && byPr.has(closing.number)) byPr.get(closing.number).add(issue.number);
    }
  }
  return new Map([...byPr].map(([number, set]) => [number, [...set].sort((a, b) => a - b)]));
}

/** The card of an open pull request, from discovery's decision for it. */
function openPrCard(pr, decision, { issueNumbers, issuesByNumber, config, workflow, waits, jobs }) {
  const L = config.labels;
  const labels = pr.labels instanceof Set ? pr.labels : new Set(pr.labels ?? []);
  const subjects = [...issueNumbers.map((n) => ({ workflow, subject: `issue-${n}` })), { workflow, subject: `pr-${pr.number}` }];
  const names = new Set(subjects.map((s) => s.subject));
  const asked = waits.some((wait) => names.has(wait.subject)) || labels.has(L.question);
  const running = jobs.some((job) => names.has(job.subject));
  let { phase, stage } = STAGES[pr.role] ?? {};
  let needsOwner = asked;
  let why;
  let next;
  if (!pr.role) {
    const completed = labels.has('ai:completed');
    phase = completed ? 'review' : 'in_progress';
    stage = completed ? 'waiting for the owner\'s accept' : 'worked by hand';
    needsOwner = needsOwner || completed;
    why = 'outside the pipeline milestones';
    next = completed ? 'the owner accepts or returns it' : 'its author finishes it';
  } else {
    // In Queue holds planning and the plan review loop: a plan review report or a run there means work started.
    if (pr.role === 'queue') {
      if (newestReport(pr.notes ?? [], 'Plan review')) { phase = 'in_progress'; stage = 'plan review'; }
      else if (running) { phase = 'in_progress'; stage = 'planning'; }
    }
    // Discovery's own decision says when the pull request waits for the owner: the accept in owner
    // review, or an answer to an ai:manual or ai:failed outcome that nobody has given yet.
    const owed = decision?.skip === 'waiting for the owner' || /\bwaits for the owner$/.test(decision?.skip ?? '');
    if (owed && !asked) {
      needsOwner = true;
      next = pr.role === 'humanReview' ? 'the owner accepts or returns it' : 'the owner answers the run\'s outcome';
    }
    if (decision?.request) {
      next = next ?? NEXT_OPERATION[decision.request.operation] ?? `the runtime runs ${decision.request.operation}`;
      if (decision.request.input?.reason) why = `next round: ${decision.request.input.reason}`;
    } else if (decision?.held) {
      why = 'a claim stands with no run behind it';
      next = NEXT_OPERATION['held-claim'];
    } else if (decision?.skip) {
      why = decision.skip;
    }
    if (labels.has(L.onhold)) { why = 'held by the owner'; next = 'the owner lifts the hold'; }
  }
  if (asked) { why = 'a question waits for the owner'; next = 'the owner answers the question'; }
  const linkedIssues = issueNumbers.map((n) => issuesByNumber.get(n)).filter(Boolean);
  return card({
    id: issueNumbers.length ? `issue-${issueNumbers[0]}` : `pr-${pr.number}`,
    // The issue's title keeps the card the same from intake to merge.
    title: linkedIssues[0]?.title ?? pr.title,
    phase,
    stage,
    needsOwner,
    why,
    next,
    updatedAt: latest([pr.createdAt, pr.labeledAt, ...(pr.notes ?? []).map((note) => note.createdAt)]),
    description: delivered(issueNumbers, pr),
    links: [prLink(pr), ...linkedIssues.map(issueLink)],
    subjects,
  });
}

/** The card of an open queue issue no open pull request delivers yet. */
function openIssueCard(issue, { candidate, cleanup, freeSlots, config, workflow, waits }) {
  const subject = `issue-${issue.number}`;
  const asked = waits.some((wait) => wait.subject === subject);
  const base = { id: subject, title: issue.title, updatedAt: issue.revisedAt ?? issue.createdAt, links: [issueLink(issue)], subjects: [{ workflow, subject }], description: `Issue #${issue.number}.` };
  if (cleanup) {
    return card({ ...base, phase: 'done', outcome: 'merged', stage: 'closing the issue', why: 'a merged pull request delivers it', next: 'intake closes the issue' });
  }
  if (candidate) {
    const paused = (config.queueAdmission ?? 'open') === 'paused';
    return card({
      ...base, phase: 'ready', stage: 'queued', needsOwner: asked,
      why: 'admitted to the queue',
      next: paused ? 'the owner reopens queue admission' : freeSlots > 0 ? 'intake takes it into a free slot' : 'intake takes it when a slot frees',
    });
  }
  const step = issue.gate?.step;
  if (step === 'screen' || step === 'assess') {
    return card({ ...base, phase: 'backlog', stage: step === 'screen' ? 'screening' : 'assessment', needsOwner: asked, why: issue.gate.reason, next: `the issue gate ${step === 'screen' ? 'screens' : 'assesses'} it` });
  }
  if (step === 'wait') {
    return card({ ...base, phase: 'backlog', stage: 'waiting for admission', needsOwner: true, why: issue.gate.reason, next: 'the owner admits it to the queue or closes it' });
  }
  if (step === 'rejected') {
    return card({ ...base, phase: 'backlog', stage: 'screen rejected', needsOwner: asked, why: issue.gate.reason, next: 'its author revises the text' });
  }
  return card({ ...base, phase: 'backlog', stage: 'not admitted', needsOwner: asked, why: 'nobody who speaks for the project admitted it', next: 'the owner admits it to the queue or closes it' });
}

/** The card of a pull request closed within the window. */
function closedPrCard(pr, { config, workflow, issuesByNumber }) {
  const L = config.labels;
  const labels = new Set(pr.labels ?? []);
  const merged = pr.state === 'merged';
  const issueNumbers = [...(pr.closes ?? [])].sort((a, b) => a - b);
  const first = issueNumbers.map((n) => issuesByNumber.get(n)).find(Boolean);
  const outcome = merged ? 'merged' : labels.has(L.rejected) ? 'rejected' : labels.has(L.cancelled) ? 'cancelled' : 'closed';
  return card({
    id: issueNumbers.length ? `issue-${issueNumbers[0]}` : `pr-${pr.number}`,
    title: first?.title ?? pr.title,
    phase: merged ? 'done' : 'cancelled',
    outcome,
    updatedAt: pr.closedAt,
    description: delivered(issueNumbers, pr),
    links: [prLink(pr), ...issueNumbers.map((n) => issuesByNumber.get(n) ?? null).filter(Boolean).map(issueLink)],
    subjects: [...issueNumbers.map((n) => ({ workflow, subject: `issue-${n}` })), { workflow, subject: `pr-${pr.number}` }],
  });
}

/** The card of an issue closed within the window that no closed pull request card already shows. */
function closedIssueCard(issue, { workflow }) {
  const done = (issue.stateReason ?? 'completed') === 'completed';
  return card({
    id: `issue-${issue.number}`, title: issue.title, phase: done ? 'done' : 'cancelled',
    outcome: done ? 'completed' : (issue.stateReason === 'duplicate' ? 'duplicate' : 'not planned'),
    updatedAt: issue.closedAt, description: `Issue #${issue.number}.`, links: [issueLink(issue)], subjects: [{ workflow, subject: `issue-${issue.number}` }],
  });
}

/**
 * The task list `{ tasks, tasksComplete }` of one discovery pass. `prs` are the open pull requests as
 * discovery read them, `decisions` its decision per pull request number, `issues` the open queue issues,
 * `candidates` and `cleanup` the issue numbers intake may take or close, `waits` and `jobs` the runtime's,
 * `recent` the items closed within the window `{ prs, issues }` or null when that read failed. An open
 * item outranks a closed one with the same id; a failed recent read, or a list past the limits, makes the
 * list partial rather than dropping cards the runtime keeps.
 */
export function buildTasks({ prs, decisions = new Map(), issues = [], candidates = [], cleanup = [], freeSlots = 0, waits = [], jobs = [], recent = null, config, workflow }) {
  const issuesByNumber = new Map(issues.map((issue) => [issue.number, issue]));
  for (const issue of recent?.issues ?? []) if (!issuesByNumber.has(issue.number)) issuesByNumber.set(issue.number, issue);
  const deliveredBy = deliveredIssues(prs, issues);
  const cards = new Map();
  const add = (task, fallbackId) => {
    if (!cards.has(task.id)) cards.set(task.id, task);
    else if (fallbackId && !cards.has(fallbackId)) {
      // A second pull request for an issue another card already shows carries only its own subject and link.
      const own = { ...task, id: fallbackId, subjects: (task.subjects ?? []).filter((s) => s.subject === fallbackId) };
      own.links = (task.links ?? []).filter((link) => link.name.startsWith('pull request'));
      if (!own.links.length) delete own.links;
      if (!own.subjects.length) delete own.subjects;
      cards.set(fallbackId, own);
    }
  };
  for (const pr of prs) {
    const task = openPrCard(pr, decisions.get(pr.number), { issueNumbers: deliveredBy.get(pr.number) ?? [], issuesByNumber, config, workflow, waits, jobs });
    add(task, `pr-${pr.number}`);
  }
  const taken = new Set([...deliveredBy.values()].flat());
  const candidateSet = new Set(candidates);
  const cleanupSet = new Set(cleanup);
  for (const issue of issues) {
    if (taken.has(issue.number)) continue;
    add(openIssueCard(issue, { candidate: candidateSet.has(issue.number), cleanup: cleanupSet.has(issue.number), freeSlots, config, workflow, waits }));
  }
  const closedPrs = [...(recent?.prs ?? [])].sort((a, b) => Date.parse(b.closedAt ?? 0) - Date.parse(a.closedAt ?? 0));
  // A closed attempt whose issue is still open is history of that issue's card, not a task of its own.
  for (const pr of closedPrs) add(closedPrCard(pr, { config, workflow, issuesByNumber }));
  for (const issue of recent?.issues ?? []) add(closedIssueCard(issue, { workflow }));

  let tasks = [...cards.values()];
  let complete = recent !== null;
  if (tasks.length > LIMITS.tasks) { tasks = tasks.slice(0, LIMITS.tasks); complete = false; }
  while (tasks.length && Buffer.byteLength(JSON.stringify(tasks)) > LIMITS.bytes) { tasks = tasks.slice(0, Math.floor(tasks.length * 0.9)); complete = false; }
  return { tasks, tasksComplete: complete };
}
