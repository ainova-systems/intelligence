// Discovery for the issue workflow: reads the open issues, their pull requests, the workflow's
// records and the root's directives, and asks for each issue's next operation (lib/plan.mjs). It keeps
// the workflow's labels in step; under `operator run --dry-run` it only lists those writes.
import { readFileSync, writeFileSync } from 'node:fs';
import { apply, openIssues, roles } from './lib/github.mjs';
import { plan } from './lib/plan.mjs';
import { collection, records } from './lib/state.mjs';

if (process.argv.includes('--describe')) {
  process.stdout.write(JSON.stringify({ contract: 1 }));
  process.exit(0);
}

JSON.parse(readFileSync(process.env.OPERATOR_INPUT, 'utf8'));
const dryRun = Boolean(process.env.OPERATOR_DRY_RUN);
const result = (body) => writeFileSync(process.env.OPERATOR_RESULT, JSON.stringify({ contract: 1, ...body }));

try {
  const { next, writes, notes } = plan({
    issues: openIssues(),
    roleOf: roles(),
    records: records(),
    directives: collection('directives'),
  });
  const written = [];
  for (const write of writes) {
    if (!dryRun) apply(write);
    written.push(`${dryRun ? 'would write' : 'wrote'} #${write.issue}: ${[...write.add.map((l) => `+${l}`), ...write.remove.map((l) => `-${l}`), ...(write.comment ? ['comment'] : [])].join(' ')}`);
  }
  result({
    status: next.length > 0 || writes.length > 0 ? 'done' : 'noop',
    message: [...new Set(next.map((r) => r.operation))].map((operation) => `${next.filter((r) => r.operation === operation).length} ${operation}`).join(', ') || 'nothing to start',
    evidence: [...notes, ...written],
    next,
  });
} catch (error) {
  result({ status: 'failed', failure: { reason: String(error.stderr || error.message).slice(0, 500), retryable: true } });
}
