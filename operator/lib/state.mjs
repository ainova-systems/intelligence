// The project state the workflow keeps, through the `operator` CLI.
import { execFileSync } from 'node:child_process';

const operator = (args, input) => execFileSync('operator', args, { encoding: 'utf8', input, stdio: [input === undefined ? 'ignore' : 'pipe', 'pipe', 'pipe'], timeout: 30_000 });

/** A collection as a Map of key to value. */
export function collection(name, { prefix } = {}, run = operator) {
  return new Map(JSON.parse(run(['state', 'list', name, ...(prefix ? ['--prefix', prefix] : [])])).map((item) => [item.key, item.value ?? {}]));
}

export function put(name, key, value, run = operator) {
  run(['state', 'put', name, key], JSON.stringify(value));
}

/** The workflow's collections: screens and assessments by subject, reviews by `pr-<n>/<head>`. */
export const COLLECTIONS = {
  screens: 'issue-screens',
  assessments: 'issue-assessments',
  planReviews: 'plan-reviews',
  prReviews: 'pr-reviews',
};
export const SCREENS = COLLECTIONS.screens;

export function records(run = operator) {
  return Object.fromEntries(Object.entries(COLLECTIONS).map(([name, collectionName]) => [name, collection(collectionName, {}, run)]));
}
