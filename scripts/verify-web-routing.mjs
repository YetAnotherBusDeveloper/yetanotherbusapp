#!/usr/bin/env node
// Run after flutter build web; exercise Wrangler's asset router, not just the
// Worker handler (which cannot simulate asset-first routing on its own).
import { spawn, execFileSync } from 'node:child_process';
import { setTimeout as delay } from 'node:timers/promises';

const port = 8793;
const base = `http://127.0.0.1:${port}`;
const server = spawn(
  process.execPath,
  ['node_modules/wrangler/bin/wrangler.js', 'dev', '--local', '--port', `${port}`, '--ip', '127.0.0.1'],
  { stdio: ['ignore', 'pipe', 'pipe'] },
);
let output = '';
server.stdout.on('data', (chunk) => { output += chunk; });
server.stderr.on('data', (chunk) => { output += chunk; });

try {
  let started = false;
  for (let attempt = 0; attempt < 80; attempt++) {
    if (server.exitCode !== null) break;
    try {
      const response = await fetch(`${base}/`);
      if (response.ok) {
        started = true;
        break;
      }
    } catch {
      // Wrangler is still starting.
    }
    await delay(300);
  }
  if (!started) throw new Error(`Wrangler did not start:\n${output}`);

  for (const path of [
    '/', '/?utm_source=share', '/app', '/app/', '/app/?error=access_denied',
    '/route/tpe/123?routeId=TPE123', '/station/tpe/test', '/search', '/map',
    '/ui-packs', `/ui-packs?release=${'a'.repeat(64)}`,
  ]) {
    const response = await fetch(`${base}${path}`, { redirect: 'manual' });
    if (response.status !== 200 || !(await response.text()).includes('id="yabus-app-bootstrap"')) {
      throw new Error(`Unexpected response for ${path}: ${response.status}`);
    }
    console.log(`${response.status} ${path}`);
  }

  for (const [path, check] of [
    ['/manifest.json', (manifest) => manifest.start_url === '/app/' && manifest.scope === '/' && !('id' in manifest)],
    ['/app-shell.json', (assets) => assets.includes('/flutter_bootstrap.js') && !assets.includes('/index.html')],
    ['/.well-known/assetlinks.json', (links) => links.some((link) => link.target.package_name === 'tw.avianjay.taiwanbus.flutter')],
    ['/apple-app-site-association', (association) => Boolean(association.applinks && association.appclips)],
    ['/.well-known/apple-app-site-association', (association) => Boolean(association.applinks && association.appclips)],
    ['/.well-known/appclip', (clip) => clip.invocationURL === 'https://busapp.avianjay.sbs/route/'],
  ]) {
    const response = await fetch(`${base}${path}`, { redirect: 'manual' });
    if (response.status !== 200 || !check(await response.json())) {
      throw new Error(`Unexpected response for ${path}: ${response.status}`);
    }
    console.log(`${response.status} ${path}`);
  }
} finally {
  if (process.platform === 'win32') {
    try {
      execFileSync('taskkill', ['/pid', `${server.pid}`, '/t', '/f'], { stdio: 'ignore' });
    } catch {
      // The server may have already exited.
    }
  } else {
    server.kill('SIGTERM');
  }
}
