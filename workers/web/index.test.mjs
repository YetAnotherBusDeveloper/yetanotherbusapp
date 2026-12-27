import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';

import worker from './index.mjs';

const origin = 'https://busapp.avianjay.sbs';

function mockEnv() {
  const requests = [];
  return {
    requests,
    env: {
      ASSETS: {
        async fetch(request) {
          requests.push(request);
          return new Response(request.method === 'HEAD' ? null : 'flutter', {
            headers: { 'content-type': 'text/html' },
          });
        },
      },
    },
  };
}

test('web root, installed entry paths and deep links are passed to the asset router', async () => {
  const { env, requests } = mockEnv();
  for (const path of ['/', '/?utm_source=share', '/app', '/app/', '/route/tpe/123?routeId=TPE123', `/ui-packs?release=${'a'.repeat(64)}`]) {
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
  assert.deepEqual(payload.applinks.details[0].appIDs, [
    'J4ZJ9YAM8U.tw.avianjay.taiwanbus.flutter',
    '2V25DVST23.tw.avianjay.taiwanbus.flutter',
  ]);
  assert.deepEqual(payload.webcredentials.apps, ['J4ZJ9YAM8U.tw.avianjay.taiwanbus.flutter']);
  assert.ok(payload.applinks.details[0].components.some((entry) => entry['/'] === '/route/*'));
  assert.ok(payload.applinks.details[0].components.some((entry) => entry['/'] === '/ui-packs'));
  const clip = await worker.fetch(new Request(`${origin}/.well-known/appclip`), env);
  const clipPayload = await clip.json();
  assert.equal(clipPayload.invocationURL, `${origin}/route/`);
  assert.ok(payload.appclips.apps.includes(clipPayload.appID));
  assert.deepEqual(requests, []);
});

test('legacy Apple team overrides still serve Store links without widening custom apps', async () => {
  const { env } = mockEnv();
  const get = async (overrides) => (await worker.fetch(
    new Request(`${origin}/.well-known/apple-app-site-association`),
    { ...env, ...overrides },
  )).json();
  const legacy = await get({ APPLE_TEAM_ID: '2V25DVST23' });
  assert.ok(legacy.applinks.details[0].appIDs.includes('J4ZJ9YAM8U.tw.avianjay.taiwanbus.flutter'));
  assert.deepEqual(legacy.webcredentials.apps, ['2V25DVST23.tw.avianjay.taiwanbus.flutter']);
  const custom = await get({ APPLE_TEAM_ID: 'CUSTOM', IOS_APP_BUNDLE_ID: 'com.example.app' });
  assert.deepEqual(custom.applinks.details[0].appIDs, ['CUSTOM.com.example.app']);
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
