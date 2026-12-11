import { readFileSync } from 'node:fs';

const { engines } = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
const floors = engines.node.split('||').map((entry) => {
  const match = /^\^([1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.exec(entry.trim());
  if (!match) {
    throw new Error('engines.node must list caret ranges (^major.minor.patch) joined by ||.');
  }
  return match.slice(1).map(Number);
});

export function isSafeNode(version) {
  const match = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.exec(version);
  if (!match) return false;
  const [major, minor, patch] = match.slice(1).map(Number);
  return floors.some(([line, minMinor, minPatch]) =>
    major === line && (minor > minMinor || (minor === minMinor && patch >= minPatch)));
}

export function requireSafeNode(version = process.versions.node) {
  if (isSafeNode(version)) return;
  const supported = floors.map((floor) => `${floor.join('.')}+`).join(', ');
  throw new Error(
    `Node.js ${version} is unsupported for CVE-2026-111497 (HTTP2Shell). ` +
      `Use Node.js ${supported} within those release lines; ` +
      '.node-version selects the project default.',
  );
}
