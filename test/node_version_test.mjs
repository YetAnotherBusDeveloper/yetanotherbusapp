import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { isSafeNode, requireSafeNode } from '../scripts/node-version.mjs';

test('accepts the patched releases and later patches in each supported line', () => {
  for (const version of ['22.23.4', '22.24.0', '24.22.1', '24.22.2', '26.12.1']) {
    assert.doesNotThrow(() => requireSafeNode(version));
  }
});

test('blocks vulnerable, EOL, unsupported and prerelease runtimes', () => {
  for (const version of [
    '20.20.0', '22.23.3', '24.2.0', '24.22.0', '25.9.0', '26.12.0',
    '24.22.1-rc.1', 'invalid',
  ]) {
    assert.throws(() => requireSafeNode(version), /CVE-2026-111497/);
  }
});

test('the checked-in default runtime passes the guard', () => {
  const version = readFileSync(new URL('../.node-version', import.meta.url), 'utf8').trim();
  assert.doesNotThrow(() => requireSafeNode(version));
});

test('the predicate uses the floors declared in engines.node', () => {
  const { engines } = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
  for (const entry of engines.node.split('||')) {
    const floor = entry.trim().slice(1);
    const [major, minor, patch] = floor.split('.').map(Number);
    assert.equal(isSafeNode(floor), true, floor);
    const below = patch ? `${major}.${minor}.${patch - 1}` : `${major}.${minor - 1}.999`;
    assert.equal(isSafeNode(below), false, below);
  }
});

function importWithUnsupportedNode(module) {
  const url = new URL(`../scripts/${module}`, import.meta.url);
  return spawnSync(process.execPath, ['--input-type=module', '--eval', `
    Object.defineProperty(process.versions, 'node', { value: '20.20.0' });
    await import(${JSON.stringify(url.href)});
  `], { encoding: 'utf8' });
}

test('the predicate is importable on unsupported Node versions', () => {
  const result = importWithUnsupportedNode('node-version.mjs');
  assert.equal(result.status, 0, result.stderr);
});

test('the CLI and stamp entry points still reject unsupported Node versions', () => {
  for (const module of ['check-node-version.mjs', 'stamp-web-build.mjs']) {
    const result = importWithUnsupportedNode(module);
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, /Node.js 20\.20\.0 is unsupported for CVE-2026-111497/);
  }
});
