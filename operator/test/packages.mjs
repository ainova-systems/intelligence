#!/usr/bin/env node
// Prints the packages folder the Operator workflow's tests import the pack scripts from: the
// checkout's installed `.intelligence/packages` when it holds them, else a copy of exactly the commits
// intelligence.lock pins, fetched once into the system's temporary folder - a CI checkout installs no
// packages. A package that cannot be read or fetched fails the run: the tests never pass unrun.
import { execFileSync } from 'node:child_process';
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
export const NEEDED = ['@ainova-systems/operator-development', '@ainova-systems/core'];

/** `{ url, path, sha }` of each package intelligence.lock pins. */
export function lockedPackages(text) {
  const found = {};
  let current = null;
  for (const line of text.split(/\r?\n/)) {
    const name = /^ {2}"([^"]+)":\s*$/.exec(line);
    if (name) { current = found[name[1]] = {}; continue; }
    const field = /^ {4}(url|path|sha):\s*"([^"]*)"\s*$/.exec(line);
    if (field && current) current[field[1]] = field[2];
    else if (/^\S/.test(line)) current = null;
  }
  return found;
}

function fetched(lock) {
  // A per-user cache: code the tests import never comes from a folder another user can write.
  const cache = join(process.env.XDG_CACHE_HOME || join(homedir(), '.cache'), 'intelligence-operator-packages');
  mkdirSync(cache, { recursive: true, mode: 0o700 });
  const out = join(cache, NEEDED.map((name) => lock[name].sha.slice(0, 12)).join('-'));
  if (NEEDED.every((name) => existsSync(join(out, name)))) return out;
  const work = mkdtempSync(join(cache, 'fetch-'));
  try {
    for (const name of NEEDED) {
      const { url, path, sha } = lock[name];
      const clone = join(work, sha);
      if (!existsSync(clone)) {
        const git = (...args) => execFileSync('git', args, { cwd: clone, stdio: ['ignore', 'ignore', 'inherit'] });
        mkdirSync(clone, { recursive: true });
        git('init', '-q');
        git('fetch', '-q', '--depth', '1', url, sha);
        git('checkout', '-q', 'FETCH_HEAD');
      }
      mkdirSync(dirname(join(work, 'out', name)), { recursive: true });
      cpSync(join(clone, path), join(work, 'out', name), { recursive: true });
    }
    mkdirSync(dirname(out), { recursive: true });
    rmSync(out, { recursive: true, force: true });
    renameSync(join(work, 'out'), out);
    return out;
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
}

const installed = join(ROOT, '.intelligence', 'packages');
if (NEEDED.every((name) => existsSync(join(installed, name)))) {
  process.stdout.write(`${installed}\n`);
} else {
  const lock = lockedPackages(readFileSync(join(ROOT, 'intelligence.lock'), 'utf8'));
  const missing = NEEDED.filter((name) => !lock[name]?.url || !lock[name]?.sha || !lock[name]?.path);
  if (missing.length) {
    process.stderr.write(`intelligence.lock pins no ${missing.join(', ')}\n`);
    process.exit(1);
  }
  process.stdout.write(`${fetched(lock)}\n`);
}
