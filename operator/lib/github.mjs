// GitHub reads and writes for the issue workflow, through the `gh` CLI. Every function takes a runner
// so tests inject one; nothing here decides anything (that is plan.mjs).
import { execFileSync } from 'node:child_process';

const TRANSIENT = /(timeout|timed out|ECONNRESET|ETIMEDOUT|EAI_AGAIN|502|503|504|connection reset|TLS handshake)/i;
const sleep = (ms) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);

/**
 * Runs `gh`. A read that meets a network fault is asked again up to three times; a write never is,
 * because it may have landed.
 */
export function gh(args, { write = false, exec = execFileSync, wait = sleep } = {}) {
  for (let attempt = 1; ; attempt += 1) {
    try {
      return exec('gh', args, { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, ...(write ? {} : { timeout: 30_000 }) });
    } catch (error) {
      const transient = error.code === 'ETIMEDOUT' || TRANSIENT.test(String(error.stderr ?? ''));
      if (write || !transient || attempt >= 3) throw error;
      wait(2000 * attempt);
    }
  }
}

const ISSUE_FIELDS = 'number url title body createdAt lastEditedAt author{login} labels(first:100){nodes{name}} '
  + 'closedByPullRequestsReferences(first:25,includeClosedPrs:false){nodes{number url state isDraft isCrossRepository author{login} headRefName headRefOid labels(first:100){nodes{name}} '
  + 'commits(last:1){nodes{commit{committedDate}}} timelineItems(last:100,itemTypes:[LABELED_EVENT]){nodes{__typename ... on LabeledEvent{createdAt label{name} actor{login}}}}}} '
  + 'timelineItems(last:100,itemTypes:[LABELED_EVENT,RENAMED_TITLE_EVENT]){nodes{__typename ... on LabeledEvent{createdAt label{name} actor{login}} ... on RenamedTitleEvent{createdAt}}} '
  + 'comments(last:100){nodes{author{login} body createdAt}}';
const QUERY = `query($owner:String!,$name:String!,$endCursor:String){repository(owner:$owner,name:$name){issues(first:50,after:$endCursor,states:OPEN,orderBy:{field:CREATED_AT,direction:ASC}){nodes{${ISSUE_FIELDS}} pageInfo{hasNextPage endCursor}}}}`;

/** Every open issue of the repository `gh` resolves from the working directory, oldest first. */
export function openIssues(run = gh) {
  return run(['api', 'graphql', '--paginate', '-F', 'owner={owner}', '-F', 'name={repo}', '-f', `query=${QUERY}`, '--jq', '.data.repository.issues.nodes[] | @json'])
    .split('\n').filter(Boolean).map((line) => JSON.parse(line));
}

/** An account's role on the repository: admin, maintain, write, triage, read or none. */
export function readRole(login, run = gh) {
  try {
    return run(['api', `repos/{owner}/{repo}/collaborators/${login}/permission`, '--jq', '.role_name']).trim() || 'none';
  } catch (error) {
    if (/HTTP 404/.test(String(error.stderr ?? error.message))) return 'none';
    throw error;
  }
}

/** One role lookup per account per process. */
export function roles(run = gh) {
  const known = new Map();
  return (login) => {
    if (!login) return 'none';
    if (!known.has(login)) known.set(login, readRole(login, run));
    return known.get(login);
  };
}

/** Applies one planned write: { issue, kind: 'issue' | 'pr', add?: [labels], remove?: [labels], comment?: text }. */
export function apply(write, run = gh) {
  const noun = write.kind === 'pr' ? 'pr' : 'issue';
  const edits = [...(write.add ?? []).flatMap((label) => ['--add-label', label]), ...(write.remove ?? []).flatMap((label) => ['--remove-label', label])];
  if (edits.length > 0) run([noun, 'edit', String(write.issue), ...edits], { write: true });
  if (write.comment) run([noun, 'comment', String(write.issue), '--body', write.comment], { write: true });
}
