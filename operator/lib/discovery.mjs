// What discovery decides, from what it read: pure, so every rule is tested. The rules are the
// operator-development pack's discovery contract (operator-contract > references/discovery-contract.md);
// this file is this repository's implementation of the parts its configuration uses - no QA
// environment, no send-back labels, no hand-off label, no clarification slots. operator/discover.mjs
// reads the forge and the runtime and calls these functions.
import { createHash } from 'node:crypto';

const NOTE = '<!-- operator:note -->';
const ms = (iso) => Date.parse(iso ?? '');

/** The stage report a note is (`## <Stage> - <VERDICT>`, then `head: <sha>`), or null. */
export function stageReport(note) {
  const lines = String(note?.body ?? '').trim().split(/\r?\n/);
  const title = /^## (.+?) - (\S[^\r\n]*?)\s*$/.exec(lines[0] ?? '');
  if (!title) return null;
  const second = lines.slice(1).find((line) => line.trim() !== '');
  const head = /^head:\s*([0-9a-f]{7,40})\b/.exec(second?.trim() ?? '');
  if (!head) return null;
  const body = /\bbody:\s*([0-9a-f]{12})\b/.exec(second);
  return { stage: title[1], verdict: title[2], title: lines[0], head: head[1], body: body ? body[1] : null };
}

/** Two shas name the same commit: one is a prefix of the other, at least seven characters long. */
export function sameHead(a, b) {
  if (!a || !b || a.length < 7 || b.length < 7) return false;
  return a.startsWith(b) || b.startsWith(a);
}

/** The newest stage report of `stage` among the notes, `{ note, report }`, or null. */
export function newestReport(notes, stage) {
  for (let i = notes.length - 1; i >= 0; i -= 1) {
    const report = stageReport(notes[i]);
    if (report && report.stage === stage) return { note: notes[i], report };
  }
  return null;
}

/** Whether a note is owner input (discovery-contract.md > Owner input), leaving aside where the cutoff is. */
export function isOwnerInput(note, config) {
  if (!['owner', 'member'].includes(note.authorRole)) return false;
  if (stageReport(note)) return false;
  const markers = config.pipelineMarkers ?? ['<!-- operator:'];
  const text = [note.body ?? '', ...(note.inline ?? [])].join('\n');
  if (markers.some((marker) => text.includes(marker))) return false;
  if (note.kind === 'review') {
    if (note.state === 'changes_requested') return true;
    if (note.state !== 'commented') return false;
    return (note.body ?? '').trim() !== '' || (note.inline ?? []).some((body) => String(body).trim() !== '');
  }
  return true;
}

/**
 * The owner input of a pull request: the latest stage report of any stage is the cutoff, and every
 * owner input after it. `after` (a note) moves the cutoff to that note instead.
 */
export function ownerInput(notes, config, after = undefined) {
  let cutoff = -1;
  if (after === undefined) {
    for (let i = notes.length - 1; i >= 0; i -= 1) if (stageReport(notes[i])) { cutoff = i; break; }
  } else if (after) {
    cutoff = notes.findIndex((note) => note.id === after.id);
  }
  const reportNote = after === undefined && cutoff >= 0 ? notes[cutoff] : null;
  return {
    report: reportNote ? { id: reportNote.id, createdAt: reportNote.createdAt, url: reportNote.url, title: stageReport(reportNote).title } : null,
    input: notes.slice(cutoff + 1).filter((note) => isOwnerInput(note, config)).map((note) => ({
      id: note.id, kind: note.kind, createdAt: note.createdAt, url: note.url, body: note.body ?? '', ...(note.inline ? { inline: note.inline } : {}),
    })),
  };
}

/** The digest a pipeline note records with `<!-- operator:<kind> <digest> -->`, newest first, or null. */
export function recordedDigest(notes, kind) {
  const pattern = new RegExp(`<!-- operator:${kind} ([0-9a-f]{12}) -->`);
  for (let i = notes.length - 1; i >= 0; i -= 1) {
    const body = notes[i].body ?? '';
    const match = pattern.exec(body);
    if (match && body.includes(NOTE) && ['owner', 'member'].includes(notes[i].authorRole)) return match[1];
  }
  return null;
}

/**
 * The slot a pull request lives in (operator-contract > The slot stays with its pull request): the
 * newest slot comment carrying the note marker and naming a configured slot, else the slot its branch
 * names as `<prefix><slot>-<slug>`; null when neither does.
 */
export function slotOf(pr, notes, config, prefixes) {
  const known = [...config.slots, ...(config.manualSlots ?? [])];
  for (let i = notes.length - 1; i >= 0; i -= 1) {
    const body = notes[i].body ?? '';
    const match = /<!-- operator:slot (\S+) -->/.exec(body);
    if (match && body.includes(NOTE) && known.includes(match[1]) && ['owner', 'member'].includes(notes[i].authorRole)) return match[1];
  }
  const ref = pr.head?.ref ?? '';
  const prefix = prefixes.find((p) => ref.startsWith(p));
  const rest = prefix ? ref.slice(prefix.length) : ref;
  return known.find((slot) => rest.startsWith(`${slot}-`)) ?? null;
}

/** The milestone role of a title (operator_config `milestones`), or null outside the pipeline. */
export function roleOf(title, config) {
  if (!title) return null;
  return Object.entries(config.milestones).find(([, name]) => name === title)?.[0] ?? null;
}

/**
 * Stale claims (discovery-contract.md > Stale claims): the job whose claim discovery takes over, or
 * null. A record names a job neither queued nor running, and the label was not applied after it.
 */
export function staleClaim({ claimed, record, labeledAt, jobs }) {
  if (!claimed || !record?.job) return null;
  if (labeledAt && ms(labeledAt) > ms(record.at)) return null;
  const live = jobs.some((job) => job.id === record.job && ['queued', 'running'].includes(job.status));
  return live ? null : record.job;
}

/**
 * Held claims (discovery-contract.md > Held claims): null (not a held claim), `wait` (younger than
 * `minutes`), `ask`, `asked` or `answered`. `held` is the newest held comment `{ since, at }` or null,
 * `answeredAt` the owner input after it or null.
 */
export function heldDecision({ subject, claimed, record, labeledAt, jobs, now, minutes, held, answeredAt }) {
  if (!claimed || !labeledAt) return null;
  // A record written for this label (no more than 5 s before it) belongs to a run: live, or stale.
  if (record?.at && ms(record.at) >= ms(labeledAt) - 5000) return null;
  if (jobs.some((job) => job.subject === subject && ['queued', 'running'].includes(job.status))) return null;
  if (ms(now) - ms(labeledAt) < minutes * 60000) return 'wait';
  if (!held || ms(held.since) !== ms(labeledAt)) return 'ask';
  return answeredAt && ms(answeredAt) > ms(held.at) ? 'answered' : 'asked';
}

const PIPELINE_LATER = ['development', 'codeReview', 'verification', 'humanReview', 'mergeQueue'];
const OWNER_REVIEW = ['humanReview', 'mergeQueue'];

/**
 * The request discovery makes for one pull request, `{ operation, reason?, key, input? }`, or
 * `{ skip }` (discovery-contract.md > Routing a pull request). `pr` holds what was read:
 * `role`, `labels` (a Set of names), `head`, `draft`, `mergeable`, `notes`, `ci` (`<state>.<runs mark>`
 * or a bare state), `ciState`, `unresolved` (or null when not read), `digests` `{ steps, body }`,
 * and the ids of the latest `accepted` and `revalidate` label events. The claim and coverage are
 * decided before this; here the pull request is unclaimed.
 */
export function route(pr, { config, factors }) {
  const L = config.labels;
  const has = (role) => pr.labels.has(L[role]);
  const notes = pr.notes ?? [];
  const head = pr.head;
  if (!pr.role) return { skip: 'not in a pipeline milestone' };
  if (has('onhold')) return { skip: `${L.onhold} stands` };
  if (has('cancelled') || has('rejected')) {
    const label = has('cancelled') ? L.cancelled : L.rejected;
    return { operation: 'intake', key: `close:${label}:${head}` };
  }
  if (PIPELINE_LATER.includes(pr.role) && pr.mergeable === 'conflicting') {
    return { operation: 'implement', reason: 'conflict', key: `conflict:${head}` };
  }
  if (has('revalidate') && !(pr.draft && pr.role === 'verification')) {
    return { operation: 'verify', key: `revalidate:${head}:${pr.revalidateEvent ?? 'none'}` };
  }
  const owner = ownerInput(notes, config);
  const ownerId = owner.input.at(-1)?.id ?? 'none';
  const reportId = owner.report?.id ?? 'none';
  if (OWNER_REVIEW.includes(pr.role)) {
    const verified = recordedDigest(notes, 'verified');
    if (verified && pr.digests.steps !== verified) return { operation: 'verify', key: `steps:${head}:s-${pr.digests.steps}` };
    const reviewed = recordedDigest(notes, 'reviewed');
    if (reviewed && pr.digests.body !== reviewed) return { operation: 'verify', key: `body:${head}:b-${pr.digests.body}` };
    const verification = newestReport(notes, 'Verification');
    if (!verification || !sameHead(verification.report.head, head)) return { operation: 'verify', key: `moved:${head}` };
    if (owner.input.length > 0) return { operation: 'verify', key: `feedback:${head}:${ownerId}` };
    const approved = L.approved ?? 'ai:approved';
    if (factors.includes(approved)) {
      const product = newestReport(notes, 'Product review (change)');
      const fresh = pr.labels.has(approved) && product && product.report.verdict === 'APPROVE'
        && sameHead(product.report.head, head) && (!product.report.body || product.report.body === pr.digests.body);
      if (!fresh) return { operation: 'product-review', key: `product-review:${head}:${pr.digests.body}:${ownerId}` };
    }
    if (has('accepted')) return { operation: 'merge', key: `merge:${head}:${pr.acceptedEvent ?? 'none'}` };
    return { skip: 'waiting for the owner' };
  }
  if (pr.role === 'queue') return { operation: 'plan', key: `plan:${head}:${ownerId}` };
  if (pr.role === 'planReview') return { operation: 'plan', reason: 'review', key: `plan-review-lost:${head}:${ownerId}:${reportId}` };
  if (pr.role === 'development') {
    const review = newestReport(notes, 'Code review');
    const cleanAtHead = review && review.report.verdict === 'CLEAN' && sameHead(review.report.head, head);
    if (cleanAtHead && pr.ciState === 'pending' && owner.input.length === 0 && pr.unresolved === 0) return { skip: 'CI runs after a clean review of this head' };
    for (const label of ['ai:manual', 'ai:failed']) {
      if (!pr.labels.has(label)) continue;
      const outcome = newestReport(notes, 'Outcome');
      const answered = outcome ? ownerInput(notes, config, outcome.note).input.length > 0 : owner.input.length > 0;
      if (!answered) return { skip: `${label} waits for the owner` };
    }
    return { operation: 'implement', key: `implement:${head}:${pr.ci}:${ownerId}:${reportId}` };
  }
  if (pr.role === 'codeReview') return { operation: 'implement', reason: 'review', key: `review-lost:${head}:${pr.ci}:${ownerId}:${reportId}` };
  if (pr.role === 'verification') {
    if (pr.ciState === 'pending') return { skip: 'CI runs' };
    return { operation: 'verify', key: `verify:${head}:${pr.ci}:qa-none:${ownerId}` };
  }
  return { skip: `milestone role ${pr.role} is not routed here` };
}

/** Owner answers to open waits: `{ wait, reply }` for each wait an owner comment answers. */
export function answers(waits, notesOf, config) {
  const marker = config.questionMarker ?? 'operator:question';
  const found = [];
  for (const wait of waits) {
    const n = /^pr-(\d+)$/.exec(wait.subject ?? '')?.[1];
    if (!n || !wait.key) continue;
    const notes = notesOf(Number(n));
    if (!notes) continue;
    const question = [...notes].reverse().find((note) => (note.body ?? '').includes(`<!-- ${marker} ${wait.key} -->`));
    if (!question) continue;
    const reply = ownerInput(notes, config, question).input[0];
    if (reply) found.push({ wait, reply });
  }
  return found;
}

/** A short, stable fingerprint of what an intake selection depends on. */
/**
 * The runtime's jobs other than the one running this discovery. A run that reads discovery from inside
 * its own job (intake checking the queue) finds that job queued or running; counting it would make the
 * run wait on itself. `runId` is the runtime's OPERATOR_RUN_ID, `<job id>-a<attempt>`.
 */
export function otherJobs(jobs, runId) {
  const own = runId ? String(runId).replace(/-a\d+$/, '') : '';
  return own ? jobs.filter((job) => job.id !== own) : jobs;
}

export function fingerprint(value) {
  return createHash('sha256').update(JSON.stringify(value)).digest('hex').slice(0, 12);
}

/** The number at the end of a URL (a comment's id), for keys. */
export const urlNumber = (url) => /(\d+)\D*$/.exec(String(url ?? ''))?.[1] ?? 'none';

/** Profile values from the project profile's `- key: value` lines, comments removed. */
export function profileValues(text) {
  const values = {};
  for (const line of String(text).split(/\r?\n/)) {
    const match = /^- ([a-z_]+):\s*(.*)$/.exec(line);
    if (match) values[match[1]] = match[2].replace(/<!--.*?-->/g, '').trim();
  }
  return values;
}

/** A comma-separated profile list. */
export const listOf = (value) => String(value ?? '').split(',').map((item) => item.trim()).filter((item) => item && item !== 'none');
