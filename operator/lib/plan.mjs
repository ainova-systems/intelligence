// What the issue workflow asks for next, decided from what was read. Pure: no I/O, so every rule is
// tested. operator/root.md describes the phases; this file is their one implementation.
import { createHash } from 'node:crypto';

// operator:* is where an issue stands in this workflow; owner:* is the person's (operator-packs'
// operator-contract > Owner labels); ai:* is an agent's run and its judgement of one head (git-workflow).
export const LABELS = {
  screened: 'operator:screened',
  flagged: 'operator:flagged',
  rejected: 'operator:rejected',
  accepted: 'owner:accepted',
  question: 'owner:question',
  processing: 'ai:processing',
  completed: 'ai:completed',
  manual: 'ai:manual',
  failed: 'ai:failed',
};
/** The review factors the `review` operation writes, one per aspect; all fresh at head with `ai:completed` is merge-ready. */
export const REVIEW_LABELS = { architecture: 'ai:arch-approved', ux: 'ai:ux-approved', compatibility: 'ai:compat-approved' };
/** Roles whose issues are tasks as written and whose labels and comments count. */
export const TRUSTED_ROLES = new Set(['admin', 'maintain']);
/** Every comment the workflow writes carries this, so it is never read back as a requirement. */
export const MARKER = '<!-- operator:issues -->';
/** Rounds before a phase stops and waits for the owner. */
export const MAX_PLAN_ROUNDS = 2;
export const MAX_FIX_ROUNDS = 2;

export const subjectOf = (number) => `issue-${number}`;
export const prKey = (number, head) => `pr-${number}/${head}`;

/** The text an agent would act on: what a screen and an assessment judge and an acceptance approves. */
export function contentHash(issue) {
  return createHash('sha256').update(issue.title ?? '').update('\0').update(issue.body ?? '').digest('hex').slice(0, 16);
}

const names = (labels) => new Set((labels?.nodes ?? []).map((label) => label.name));
const time = (value) => (value ? Date.parse(value) : Number.NaN);

/** The latest application of `label` in a timeline, by whom and when. */
function lastApplied(timeline, label) {
  const index = timeline.findLastIndex((item) => item.__typename === 'LabeledEvent' && item.label?.name === label);
  return index < 0 ? null : { index, actor: timeline[index].actor?.login, at: time(timeline[index].createdAt) };
}

/**
 * Whether a trusted person's `label` on an issue or pull request approves what stands now: they
 * applied it last, after `since` (the judgement it approves), and for an issue neither body nor title
 * changed at or after it.
 */
export function approval(item, label, since, roleOf) {
  const timeline = item.timelineItems?.nodes ?? [];
  const applied = lastApplied(timeline, label);
  if (!applied) return { ok: false, reason: `no ${label} event found` };
  if (!applied.actor || !TRUSTED_ROLES.has(roleOf(applied.actor))) return { ok: false, reason: `${label} applied by ${applied.actor ?? 'an unknown account'}, who is not an admin or maintainer` };
  if (!(time(since) <= applied.at)) return { ok: false, reason: `${label} was applied before the judgement it approves` };
  const renamed = timeline.some((entry, position) => entry.__typename === 'RenamedTitleEvent' && (position > applied.index || time(entry.createdAt) >= applied.at));
  if (time(item.lastEditedAt) >= applied.at || renamed) return { ok: false, reason: `the text was edited after ${applied.actor} applied ${label}` };
  return { ok: true, actor: applied.actor };
}

/** The comments an agent may read as requirements: trusted authors only, the workflow's own excluded. */
export function trustedComments(issue, roleOf) {
  return (issue.comments?.nodes ?? [])
    .filter((comment) => TRUSTED_ROLES.has(roleOf(comment.author?.login)) && !String(comment.body ?? '').includes(MARKER))
    .map((comment) => ({ author: comment.author.login, body: comment.body }));
}

const latest = (...values) => values.filter(Boolean).sort((a, b) => time(b) - time(a))[0];
const roundsOf = (records, number) => [...records.keys()].filter((key) => key.startsWith(`pr-${number}/`)).length;

/**
 * Decides, for every open issue, at most one request, the labels and comments to write, and a note
 * saying why. `records` holds the state collections: screens and assessments by subject, plan
 * reviews and PR reviews by `pr-<n>/<head>`.
 */
export function plan({ issues, roleOf, records = {}, directives = new Map() }) {
  const screens = records.screens ?? new Map();
  const assessments = records.assessments ?? new Map();
  const planReviews = records.planReviews ?? new Map();
  const prReviews = records.prReviews ?? new Map();
  const requests = [];
  const writes = [];
  const notes = [];

  for (const issue of issues) {
    const subject = subjectOf(issue.number);
    const directive = directives.get(subject) ?? {};
    const say = (text) => notes.push(`#${issue.number}: ${text}`);
    if (directive.hold) { say(`on hold${directive.reason ? ` (${directive.reason})` : ''}`); continue; }

    const hash = contentHash(issue);
    const author = issue.author?.login ?? null;
    const trusted = TRUSTED_ROLES.has(roleOf(author));
    const base = { number: issue.number, url: issue.url, title: issue.title, body: issue.body ?? '', author, hash };
    const screen = screens.get(subject);
    const assessment = assessments.get(subject);
    const assessed = assessment?.hash === hash ? assessment : null;
    const fit = assessed?.verdict === 'fit';
    const ask = (operation, key, input = {}) => requests.push({
      operation, subject, key, class: trusted ? 1 : 0, priority: Number(directive.priority ?? 0),
      input: { issue: base, comments: trustedComments(issue, roleOf), trusted, autoPlan: trusted && fit, ...input },
    });
    const labelWrites = (target, kind, labels) => {
      const write = { issue: target, kind, add: [], remove: [] };
      const want = (label, on) => {
        if (on && !labels.has(label)) write.add.push(label);
        if (!on && labels.has(label)) write.remove.push(label);
      };
      const flush = () => { if (write.add.length > 0 || write.remove.length > 0 || write.comment) writes.push(write); };
      return { write, want, flush };
    };

    // The issue's current text must stand judged and admitted before any agent works from it, with
    // or without a pull request: an edit after the pull request opened is screened and assessed again.
    const admitted = (() => {
      const labels = names(issue.labels);
      const { write, want, flush } = labelWrites(issue.number, 'issue', labels);
      const withdraw = (reason) => {
        want(LABELS.accepted, false);
        write.comment = `${MARKER}\n\`${LABELS.accepted}\` was removed: ${reason}. An admin or maintainer can apply it again.`;
      };

      // Every issue is screened: a maintainer's issue can carry pasted text or come from a stolen account.
      {
        const screened = screen?.hash === hash ? screen : null;
        if (!screened) {
          for (const label of [LABELS.screened, LABELS.flagged, LABELS.rejected, LABELS.question]) want(label, false);
          if (labels.has(LABELS.accepted)) withdraw('the text changed since it was screened');
          flush();
          ask('screen', `screen-${hash}`); say(screen ? 'screen again: the text changed' : `screen: ${trusted ? 'opened by a maintainer' : 'opened outside the maintainer team'}`);
          return null;
        }
        const findings = screened.findings.join(', ') || 'no finding named';
        const verdictLabel = { pass: LABELS.screened, flag: LABELS.flagged, reject: LABELS.rejected }[screened.verdict] ?? LABELS.rejected;
        for (const label of [LABELS.screened, LABELS.flagged, LABELS.rejected]) want(label, label === verdictLabel);
        if (verdictLabel === LABELS.rejected && !trusted) {
          // A rejected text is never handed to an agent; a maintainer restates it in an issue of their own.
          if (labels.has(LABELS.accepted)) withdraw(`the screen rejected this issue (${findings}), so it is not handed to an agent`);
          want(LABELS.question, false); flush();
          say(`screen ${screened.verdict}: ${findings}`);
          return null;
        }
        if (verdictLabel !== LABELS.screened) {
          // A flag, or any finding on a maintainer's issue, is a warning: a maintainer's acceptance after
          // the screen lets the assessment read it.
          const read = labels.has(LABELS.accepted) ? approval(issue, LABELS.accepted, screened.at, roleOf) : null;
          if (!read?.ok) {
            if (read) withdraw(read.reason);
            want(LABELS.question, true); flush();
            say(`screen flag: ${findings}; waits for ${LABELS.accepted}`);
            return null;
          }
        }
      }

      if (!assessed) {
        want(LABELS.question, false);
        if (labels.has(LABELS.accepted) && assessment) withdraw('the text changed since it was assessed');
        flush();
        ask('assess', `assess-${hash}`); say(assessment ? 'assess again: the text changed' : 'architecture assessment');
        return null;
      }
      if (trusted && fit) {
        want(LABELS.question, false); flush();
        return `opened by ${author}, assessed fit`;
      }
      const since = latest(assessed.at, screen.at);
      const accepted = labels.has(LABELS.accepted) ? approval(issue, LABELS.accepted, since, roleOf) : null;
      if (accepted?.ok) {
        want(LABELS.question, false); flush();
        return `accepted by ${accepted.actor} (assessment ${assessed.verdict})`;
      }
      if (accepted) withdraw(accepted.reason);
      want(LABELS.question, true); flush();
      say(`waits for ${LABELS.accepted} (assessment ${assessed.verdict}${trusted ? '' : ', screened'})`);
      return null;
    })();
    if (!admitted) continue;

    // Only a pull request from this repository by an admin or maintainer carries the issue's work:
    // anyone can open one that says it closes the issue.
    const pr = (issue.closedByPullRequestsReferences?.nodes ?? []).find((item) => item.state === 'OPEN'
      && !item.isCrossRepository && TRUSTED_ROLES.has(roleOf(item.author?.login)));
    if (!pr) { ask('plan', `plan-${hash}`); say(`plan: ${admitted}`); continue; }
    {
      const labels = names(pr.labels);
      const head = pr.headRefOid;
      const ref = { number: pr.number, url: pr.url, branch: pr.headRefName, head };
      const { write, want, flush } = labelWrites(pr.number, 'pr', labels);
      if (labels.has(LABELS.processing)) { say(`pull request #${pr.number} is being worked on`); continue; }
      if (pr.isDraft) {
        const review = planReviews.get(prKey(pr.number, head));
        if (!review) { ask('plan-review', `plan-review-${head}`, { pr: ref }); say(`plan review of #${pr.number}`); continue; }
        if (review.verdict === 'revise' && roundsOf(planReviews, pr.number) < MAX_PLAN_ROUNDS + 1) {
          ask('plan', `plan-${head}`, { pr: ref, findings: review.findings }); say(`plan revised after review of #${pr.number}`); continue;
        }
        if (review.verdict === 'approve' && trusted && fit) {
          want(LABELS.question, false); flush();
          ask('implement', `implement-${head}`, { pr: ref }); say(`implement #${pr.number}: plan approved by review`); continue;
        }
        const committed = pr.commits?.nodes?.[0]?.commit?.committedDate;
        const approved = labels.has(LABELS.accepted) ? approval(pr, LABELS.accepted, latest(committed, review.at), roleOf) : null;
        if (approved?.ok) {
          want(LABELS.question, false); flush();
          ask('implement', `implement-${head}`, { pr: ref }); say(`implement #${pr.number}: plan approved by ${approved.actor}`); continue;
        }
        want(LABELS.question, true);
        if (approved && !approved.ok) {
          want(LABELS.accepted, false);
          write.comment = `${MARKER}\n\`${LABELS.accepted}\` was removed: ${approved.reason}. An admin or maintainer can apply it again.`;
        }
        flush();
        say(`#${pr.number} waits for ${LABELS.accepted} (plan review: ${review.verdict})`);
        continue;
      }
      if (labels.has(LABELS.manual) || labels.has(LABELS.failed)) { say(`#${pr.number} needs the owner (${labels.has(LABELS.manual) ? LABELS.manual : LABELS.failed})`); continue; }
      if (!labels.has(LABELS.completed)) { say(`#${pr.number} is ready for review but has no outcome yet`); continue; }
      const review = prReviews.get(prKey(pr.number, head));
      const passed = review ? Object.fromEntries(Object.keys(REVIEW_LABELS).map((aspect) => [aspect, review[aspect]?.verdict === 'pass'])) : {};
      for (const [aspect, label] of Object.entries(REVIEW_LABELS)) want(label, Boolean(passed[aspect]));
      const all = review && Object.values(passed).every(Boolean);
      // Findings left after the last fix round wait for the person like any other question.
      const spent = Boolean(review) && !all && roundsOf(prReviews, pr.number) > MAX_FIX_ROUNDS;
      want(LABELS.question, spent);
      flush();
      if (!review) { ask('review', `review-${head}`, { pr: ref }); say(`review #${pr.number}`); continue; }
      if (all) { say(`#${pr.number} is ready to merge`); continue; }
      if (roundsOf(prReviews, pr.number) <= MAX_FIX_ROUNDS) {
        const findings = Object.keys(REVIEW_LABELS).flatMap((aspect) => (review[aspect]?.findings ?? []).map((finding) => ({ aspect, ...finding })));
        ask('fix', `fix-${head}`, { pr: ref, findings }); say(`fix review findings on #${pr.number}`); continue;
      }
      say(`#${pr.number} needs the owner: review findings remain after ${MAX_FIX_ROUNDS} fix rounds`);
    }
  }
  // Maintainers' issues first, then the root's priority, then the oldest issue.
  requests.sort((a, b) => b.class - a.class || b.priority - a.priority || a.input.issue.number - b.input.issue.number);
  return { next: requests.map(({ class: _class, priority: _priority, ...request }) => request), writes, notes };
}
