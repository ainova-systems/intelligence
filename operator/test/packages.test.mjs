import assert from 'node:assert/strict';
import test from 'node:test';
import { installedMatches, lockedPackages } from './packages.mjs';

const lock = lockedPackages(`packages:
  "@ainova-systems/core":
    url: "https://example.test/dev-packs.git"
    path: "packs/core"
    sha: "aaa"
  "@ainova-systems/operator-development":
    url: "https://example.test/operator-packs.git"
    path: "packs/development"
    sha: "bbb"
`);
const row = (name, url, path, sha) => [name, url, path, 'v1', sha].join('\x1f');
const current = [
  row('@ainova-systems/core', 'https://example.test/dev-packs.git', 'packs/core', 'aaa'),
  row('@ainova-systems/operator-development', 'https://example.test/operator-packs.git', 'packs/development', 'bbb'),
].join('\n');

test('an installed store is used only while its record matches what the lock pins', () => {
  assert.equal(installedMatches(current, lock), true);
  assert.equal(installedMatches(current.replace('bbb', 'old'), lock), false, 'another commit is stale');
  assert.equal(installedMatches(current.split('\n')[0], lock), false, 'a package without a row is stale');
  assert.equal(installedMatches('', lock), false, 'no record at all is stale');
});
