#!/usr/bin/env node
// Prints the packages folder the Operator workflow's tests import the pack scripts from: the
// checkout's installed `.intelligence/packages` when its record says they are what intelligence.lock
// pins, else a copy of exactly the pinned commits, fetched once into a per-user cache - a CI checkout
// installs no packages, and a stale one would test the old pack. A package that cannot be read or fetched fails the run: the tests never pass unrun.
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

/**
 * Whether the store's record (`.intelligence/packages/.installed`, one row per package: name, url,
 * path, resolved, sha, separated by the unit separator) says each needed package holds exactly what
 * the lock pins. A package without a row, or with a row that differs, is stale (decision 0012).
 */
export function installedMatches(recordText, lock) {
  const rows = {};
  for (const line of recordText.split(/\r?\n/)) {
    const [name, url, path, , sha] = line.split('\x1f');
    if (name) rows[name] = { url, path, sha };
  }
  return NEEDED.every((name) => rows[name] && lock[name]
    && ['url', 'path', 'sha'].every((key) => rows[name][key] === lock[name][key]));
}

function main() {
  const lock = lockedPackages(readFileSync(join(ROOT, 'intelligence.lock'), 'utf8'));
  const missing = NEEDED.filter((name) => !lock[name]?.url || !lock[name]?.sha || !lock[name]?.path);
  if (missing.length) {
    process.stderr.write(`intelligence.lock pins no ${missing.join(', ')}\n`);
    process.exit(1);
  }
  const installed = join(ROOT, '.intelligence', 'packages');
  const record = join(installed, '.installed');
  const current = NEEDED.every((name) => existsSync(join(installed, name)))
    && existsSync(record) && installedMatches(readFileSync(record, 'utf8'), lock);
  if (!current && existsSync(installed)) {
    process.stderr.write('.intelligence/packages does not hold what intelligence.lock pins: testing the pinned commits (run intelligence sync to update the checkout)\n');
  }
  process.stdout.write(`${current ? installed : fetched(lock)}\n`);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) main();
