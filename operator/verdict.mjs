// Records what a Codex judgement concluded - `assess`, `plan-review` or `review`, the kind given as
// the first argument - and says so where the owner looks: the issue for an assessment, the pull
// request for the reviews. Discovery reads the records and decides what follows.
import { readFileSync, writeFileSync } from 'node:fs';
import { apply } from './lib/github.mjs';
import { LABELS, MARKER, prKey, REVIEW_LABELS, subjectOf } from './lib/plan.mjs';
import { COLLECTIONS, put } from './lib/state.mjs';

if (process.argv.includes('--describe')) {
  process.stdout.write(JSON.stringify({ contract: 1 }));
  process.exit(0);
}

const ASPECTS = Object.keys(REVIEW_LABELS);
const bullets = (findings) => findings.map((f) => `- **${f.severity}**${f.aspect ? ` (${f.aspect})` : ''}${f.file ? ` \`${f.file}\`` : ''}: ${f.text}`).join('\n');
const oneOf = (value, allowed, what) => {
  if (!allowed.includes(value)) throw new Error(`${what} ${JSON.stringify(value)} is not one of ${allowed.join(', ')}`);
  return value;
};

/** The record to store and the write to make for one Codex output. */
export function verdictOf(kind, input, output, at = new Date().toISOString()) {
  if (kind === 'assess') {
    const verdict = oneOf(output.verdict, ['fit', 'concerns', 'decline'], 'assessment');
    const record = { hash: input.issue.hash, verdict, concerns: output.concerns ?? [], summary: String(output.summary ?? ''), at };
    // A community issue's text could steer the summary, so only its verdict and concern names are published.
    const detail = input.trusted ? `\n\n${record.summary}` : '';
    const next = verdict === 'fit'
      ? (input.trusted ? 'Planning starts.' : `A maintainer applies \`${LABELS.accepted}\` to hand it on.`)
      : `It waits for an admin or maintainer to apply \`${LABELS.accepted}\`.`;
    const concerns = record.concerns.length > 0 ? ` (${record.concerns.map((c) => `\`${c}\``).join(', ')})` : '';
    return {
      collection: COLLECTIONS.assessments, key: subjectOf(input.issue.number), record,
      write: { issue: input.issue.number, kind: 'issue', add: verdict === 'fit' ? [] : [LABELS.needsAcceptance], remove: [], comment: `${MARKER}\nArchitecture assessment: **${verdict}**${concerns}. ${next}${detail}` },
    };
  }
  if (kind === 'plan-review') {
    const verdict = oneOf(output.verdict, ['approve', 'revise', 'owner'], 'plan review');
    const record = { verdict, findings: output.findings ?? [], summary: String(output.summary ?? ''), head: input.pr.head, at };
    const body = [`${MARKER}\nPlan review at \`${input.pr.head.slice(0, 7)}\`: **${verdict}**.`, record.summary, bullets(record.findings)].filter(Boolean).join('\n\n');
    return { collection: COLLECTIONS.planReviews, key: prKey(input.pr.number, input.pr.head), record, write: { issue: input.pr.number, kind: 'pr', add: [], remove: [], comment: body } };
  }
  if (kind === 'review') {
    const record = { head: input.pr.head, at };
    for (const aspect of ASPECTS) {
      const part = output[aspect] ?? {};
      record[aspect] = { verdict: oneOf(part.verdict, ['pass', 'changes'], `${aspect} review`), findings: part.findings ?? [] };
    }
    const passed = ASPECTS.filter((aspect) => record[aspect].verdict === 'pass');
    const findings = ASPECTS.flatMap((aspect) => record[aspect].findings.map((f) => ({ aspect, ...f })));
    const all = passed.length === ASPECTS.length;
    const body = [`${MARKER}\nReview at \`${input.pr.head.slice(0, 7)}\`: ${ASPECTS.map((a) => `${a} **${record[a].verdict}**`).join(', ')}.`, bullets(findings)].filter(Boolean).join('\n\n');
    return {
      collection: COLLECTIONS.prReviews, key: prKey(input.pr.number, input.pr.head), record,
      write: { issue: input.pr.number, kind: 'pr', add: [...passed.map((a) => REVIEW_LABELS[a]), ...(all ? [LABELS.ready] : [])], remove: [], comment: body },
    };
  }
  throw new Error(`unknown verdict kind ${kind}`);
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const result = (body) => writeFileSync(process.env.OPERATOR_RESULT, JSON.stringify({ contract: 1, ...body }));
  try {
    const kind = process.argv[2];
    const input = JSON.parse(readFileSync(process.env.OPERATOR_INPUT, 'utf8')).input ?? {};
    const { collection, key, record, write } = verdictOf(kind, input, JSON.parse(readFileSync(input.output, 'utf8')));
    put(collection, key, record);
    if (!process.env.OPERATOR_DRY_RUN) apply(write);
    result({ status: 'done', message: `${kind} ${key}: ${record.verdict ?? ASPECTS.map((a) => record[a].verdict).join('/')}` });
  } catch (error) {
    result({ status: 'failed', failure: { reason: String(error.stderr || error.message).slice(0, 500), retryable: false } });
  }
}
