// The `screen` operation: judges every issue's title and body with the decision models named
// in operator/screen-checks.json, through OpenRouter's Decisions API. The models have no tools and
// return only probabilities, so the issue's text can steer nothing on this machine. Over the daily
// limit an outside issue is rejected without a call; a maintainer's issue is always judged. The verdict is stored, labelled and commented; the
// comment carries check names and probabilities only.
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { apply } from './lib/github.mjs';
import { LABELS, MARKER, subjectOf } from './lib/plan.mjs';
import { ask, CALLS, callKey, request, verdict } from './lib/screen.mjs';
import { collection, put, SCREENS } from './lib/state.mjs';

if (process.argv.includes('--describe')) {
  process.stdout.write(JSON.stringify({ contract: 1 }));
  process.exit(0);
}

/** The comment for a stored screen record. */
export function commentOf(record, config, trusted = false) {
  const named = record.findings.map((item) => {
    const [key] = item.split(':');
    return record.scores?.[key] == null ? `\`${item}\`` : `\`${key}\` ${record.scores[key]}`;
  });
  const listed = named.length > 0 ? ` (${named.join(', ')})` : '';
  if (record.findings.includes('dailyLimit')) return `${MARKER}\nAutomated security screen: **reject** - the daily limit of ${config.dailyLimit} screens was reached, so this text was not judged. A maintainer can restate it in an issue of their own.`;
  if (record.verdict === 'pass') return `${MARKER}\nAutomated security screen: **pass**${listed}. A maintainer applies \`${LABELS.accepted}\` to hand this issue to an agent.`;
  if (record.verdict === 'flag' || (trusted && record.verdict === 'reject')) return `${MARKER}\nAutomated security screen: **${record.verdict}**${listed}. This issue is not handed to an agent until a maintainer has read it and applies \`${LABELS.accepted}\`.`;
  return `${MARKER}\nAutomated security screen: **reject**${listed}. This issue is not handed to an agent. A maintainer can restate it in an issue of their own.`;
}

/** Screens one issue: the record to store, the issue write, and whether the models were called. */
export async function screen(issue, { config, used, key, askImpl = ask, now = new Date() }) {
  const at = now.toISOString();
  if (used >= config.dailyLimit) {
    const record = { hash: issue.hash, verdict: 'reject', findings: ['dailyLimit'], scores: {}, models: [], at };
    return { record, called: false };
  }
  if (!key) throw new Error('OPENROUTER_API_KEY is not set: put it in the credentials file operator.yaml names');
  const responses = await Promise.all(config.models.map((model) => askImpl(request(model, issue, config), key)));
  return { record: { hash: issue.hash, ...verdict(responses, config), models: responses.map((r) => r.model ?? '?'), at }, called: true };
}

export function writeOf(record, config, trusted = false) {
  const labels = [LABELS.screened, LABELS.flagged, LABELS.rejected];
  const label = { pass: LABELS.screened, flag: LABELS.flagged }[record.verdict] ?? LABELS.rejected;
  return { issue: null, add: [label], remove: labels.filter((item) => item !== label), comment: commentOf(record, config, trusted) };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const result = (body) => writeFileSync(process.env.OPERATOR_RESULT, JSON.stringify({ contract: 1, ...body }));
  try {
    const { issue, trusted = false } = JSON.parse(readFileSync(process.env.OPERATOR_INPUT, 'utf8')).input ?? {};
    const config = JSON.parse(readFileSync(join(dirname(fileURLToPath(import.meta.url)), 'screen-checks.json'), 'utf8'));
    const today = new Date().toISOString().slice(0, 10);
    const subject = subjectOf(issue.number);
    const used = collection(CALLS, { prefix: `${today}/` }).size;
    const dryRun = Boolean(process.env.OPERATOR_DRY_RUN);
    if (dryRun) {
      result({ status: 'done', message: `#${issue.number}: would screen with ${config.models.join(', ')} (${used}/${config.dailyLimit} today)` });
    } else {
      // The daily limit guards against floods from outside; a maintainer's issue is always judged and not counted.
      const { record, called } = await screen(issue, { config, used: trusted ? 0 : used, key: process.env.OPENROUTER_API_KEY });
      if (called && !trusted) put(CALLS, callKey(today, subject, issue.hash), { at: record.at });
      put(SCREENS, subject, record);
      apply({ ...writeOf(record, config, trusted), issue: issue.number });
      result({ status: 'done', message: `#${issue.number}: screen ${record.verdict}`, evidence: [`findings: ${record.findings.join(', ') || 'none'}`] });
    }
  } catch (error) {
    result({ status: 'failed', failure: { reason: String(error.message).slice(0, 500), retryable: true } });
  }
}
