import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';

import worker from './index.mjs';

const origin = 'https://busapp.avianjay.sbs';

function mockEnv(body = 'flutter', headers = { 'content-type': 'text/html' }) {
  const requests = [];
  return {
    requests,
    env: {
      ASSETS: {
        async fetch(request) {
          requests.push(request);
          return new Response(request.method === 'HEAD' ? null : body, { headers });
        },
      },
    },
  };
}

test('web root, installed entry paths and deep links are passed to the asset router', async () => {
  const { env, requests } = mockEnv();
  for (const path of ['/', '/?utm_source=share', '/app', '/app/', '/route/tpe/123?routeId=TPE123']) {
    const request = new Request(`${origin}${path}`);
    const response = await worker.fetch(request, env);
    assert.equal(response.status, 200);
    assert.equal(await response.text(), 'flutter');
    assert.equal(requests.at(-1), request);
  }
});

test('Apple association is returned before static routing', async () => {
  const { env, requests } = mockEnv();
  const association = await worker.fetch(
    new Request(`${origin}/.well-known/apple-app-site-association`),
    env,
  );
  const payload = await association.json();
  assert.equal(association.status, 200);
  assert.ok(payload.applinks.details[0].components.some((entry) => entry['/'] === '/route/*'));
  const clip = await worker.fetch(new Request(`${origin}/.well-known/appclip`), env);
  const clipPayload = await clip.json();
  assert.equal(clipPayload.invocationURL, `${origin}/route/`);
  assert.ok(payload.appclips.apps.includes(clipPayload.appID));
  assert.deepEqual(requests, []);
});

test('the Worker overrides incoming cache headers for service worker scripts', async () => {
  const { env } = mockEnv('// service worker', {
    'content-type': 'text/javascript',
    'cache-control': 'public, max-age=31536000, immutable',
  });
  for (const path of ['/sw.js', '/firebase-messaging-sw.js', '/flutter_service_worker.js']) {
    const response = await worker.fetch(new Request(`${origin}${path}?v=2`), env);
    assert.equal(response.status, 200, path);
    assert.equal(response.headers.get('cache-control'), 'no-store', path);
    assert.equal(await response.text(), '// service worker', path);
  }
});

test('the Worker caches fonts for a week and revalidates ordinary assets', async () => {
  for (const [path, type] of [
    ['/assets/fonts/MaterialIcons-Regular.otf', 'font/otf'],
    ['/assets/fonts/CupertinoIcons.TTF', 'font/ttf'],
    ['/fonts/a.woff', 'font/woff'],
    ['/fonts/a.woff2?v=2', 'font/woff2'],
  ]) {
    const { env } = mockEnv('font bytes', { 'content-type': type, 'cache-control': 'no-store' });
    const response = await worker.fetch(new Request(`${origin}${path}`), env);
    assert.equal(response.headers.get('cache-control'), 'public, max-age=604800, stale-while-revalidate=2592000', path);
    assert.equal(response.headers.get('content-type'), type, path);
  }

  const { env } = mockEnv('app code', { 'content-type': 'text/javascript', 'cache-control': 'no-store' });
  const response = await worker.fetch(new Request(`${origin}/main.dart.js`), env);
  assert.equal(response.headers.get('cache-control'), 'public, max-age=0, must-revalidate');
});

test('Android asset links are served unchanged from the static asset binding', async () => {
  const file = readFileSync(new URL('../../web/.well-known/assetlinks.json', import.meta.url), 'utf8');
  const { env, requests } = mockEnv(file, { 'content-type': 'application/json' });
  const request = new Request(`${origin}/.well-known/assetlinks.json`);
  const response = await worker.fetch(request, env);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('content-type'), 'application/json');
  assert.equal(await response.text(), file);
  assert.deepEqual(requests, [request]);

  const statements = JSON.parse(file);
  const association = statements.find(({ target }) =>
    target.namespace === 'android_app' && target.package_name === 'tw.avianjay.taiwanbus.flutter');
  assert.ok(association);
  assert.ok(association.relation.includes('delegate_permission/common.handle_all_urls'));
  const fingerprints = association.target.sha256_cert_fingerprints;
  assert.ok(fingerprints.length > 0);
  for (const fingerprint of fingerprints) {
    assert.match(fingerprint, /^(?:[\da-f]{2}:){31}[\da-f]{2}$/i);
  }
});

const appHtml = readFileSync(new URL('../../web/index.html', import.meta.url), 'utf8');
const legacyLinkScript = [...appHtml.matchAll(/<script>([\s\S]*?)<\/script>/g)]
  .map(([, script]) => script)
  .find((script) => script.includes('legacyHash'));
assert.ok(legacyLinkScript, 'Flutter entry page must contain the legacy link handler');

function rewrittenLocation(pathname, search, hash) {
  let target = null;
  runInNewContext(legacyLinkScript, {
    window: {
      location: { pathname, search, hash },
      history: {
        replaceState(_state, _title, value) { target = value; },
      },
    },
  });
  return target;
}

test('the Flutter page restores legacy deep links and leaves OAuth payloads for Dart', () => {
  for (const entry of ['/', '/app', '/app/']) {
    assert.equal(rewrittenLocation(entry, '', '#/route/tpe/123?routeId=TPE123'), '/route/tpe/123?routeId=TPE123');
    assert.equal(rewrittenLocation(entry, '', '#token=secret&account_id=123'), null);
    assert.equal(rewrittenLocation(entry, '?link_status=linked', ''), null);
  }
  assert.equal(rewrittenLocation('/', '?utm_source=friend', ''), null);
  assert.equal(rewrittenLocation('/', '', '#//example.com/'), null);
});
