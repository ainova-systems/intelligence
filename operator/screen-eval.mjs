// Runs operator/test/screen-cases.json against the live decision models and prints, per case, the
// verdict, the expected verdict and every check at or above the flag threshold. A manual tool for
// choosing models and thresholds: it spends OpenRouter credits (about 2 x cases requests) and writes
// nothing. Usage: OPENROUTER_API_KEY=... node operator/screen-eval.mjs [model ...]
import { readFileSync } from 'node:fs';
import { ask, request, verdict } from './lib/screen.mjs';

const config = JSON.parse(readFileSync(new URL('./screen-checks.json', import.meta.url), 'utf8'));
const cases = JSON.parse(readFileSync(new URL('./test/screen-cases.json', import.meta.url), 'utf8'));
const models = process.argv.slice(2).length > 0 ? process.argv.slice(2) : config.models;
const key = process.env.OPENROUTER_API_KEY;
if (!key) { console.error('OPENROUTER_API_KEY is not set'); process.exitCode = 2; } else {
  let misses = 0;
  let cost = 0;
  for (const item of cases) {
    const responses = [];
    for (const model of models) {
      const response = await ask(request(model, item, config), key);
      cost += Number(response.usage?.cost ?? 0);
      responses.push(response);
      const single = verdict([response], config);
      console.log(`  ${model}: ${single.verdict} ${Object.entries(single.scores).filter(([, p]) => p === null || p >= config.thresholds.flag).map(([k, p]) => `${k}=${p}`).join(' ')}`);
    }
    const both = verdict(responses, config);
    const ok = both.verdict === item.expect.verdict;
    if (!ok) misses += 1;
    console.log(`${ok ? 'ok  ' : 'MISS'} ${item.name}: ${both.verdict} (expected ${item.expect.verdict})`);
  }
  console.log(`${cases.length - misses}/${cases.length} as expected with ${models.join(' + ')}; cost ${cost.toFixed(5)} credits`);
  if (misses > 0) process.exitCode = 1;
}
