// The security screen of a community issue: one Decisions API request per model, a probability per
// check, and the verdict the thresholds give. Pure but for `ask`, which tests replace.

/** The Decisions API request one model gets for one issue. */
export function request(model, issue, config) {
  const questions = {};
  for (const [key, check] of Object.entries(config.checks)) {
    questions[key] = { type: 'noul', instructions: `${config.preamble}\n\n${check.instructions}`, criteria: { true: check.true, false: check.false } };
  }
  return { model, state: `Title: ${issue.title}\n\n${issue.body}`, questions };
}

/** Asks OpenRouter's Decisions API; any failure throws, and the run is retried rather than judged. */
export async function ask(body, key, fetchImpl = fetch) {
  const response = await fetchImpl('https://openrouter.ai/api/v1/decisions', {
    method: 'POST',
    headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(60_000),
  });
  const text = await response.text();
  if (!response.ok) throw new Error(`${body.model}: HTTP ${response.status} ${text.slice(0, 200)}`);
  return JSON.parse(text);
}

/**
 * The verdict from every model's answers: per check the highest probability any model gave. A check
 * no model answered (refusal, missing, not a probability) counts as a flag, never as safe.
 */
export function verdict(responses, config) {
  const scores = {};
  const findings = [];
  let worst = 'pass';
  const rank = { pass: 0, flag: 1, reject: 2 };
  const raise = (level) => { if (rank[level] > rank[worst]) worst = level; };
  for (const key of Object.keys(config.checks)) {
    const answered = responses
      .map((response) => response.answers?.[key])
      .filter((answer) => answer?.type === 'noul' && typeof answer.noul === 'number' && answer.noul >= 0 && answer.noul <= 1)
      .map((answer) => answer.noul);
    if (answered.length === 0) { scores[key] = null; findings.push(`${key}:unanswered`); raise('flag'); continue; }
    const p = Math.max(...answered);
    scores[key] = Math.round(p * 1000) / 1000;
    if (p >= config.thresholds.reject) { findings.push(key); raise('reject'); } else if (p >= config.thresholds.flag) { findings.push(key); raise('flag'); }
  }
  return { verdict: worst, findings, scores };
}

/** The state collection holding one entry per screen that used the models, keyed `<yyyy-mm-dd>/<subject>/<hash>`. */
export const CALLS = 'issue-screen-calls';
export const callKey = (day, subject, hash) => `${day}/${subject}/${hash}`;
