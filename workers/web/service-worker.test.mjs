import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';

const worker = readFileSync(new URL('../../web/sw.js', import.meta.url), 'utf8');
const origin = 'https://busapp.avianjay.sbs';
const appShell = '<script id="yabus-app-bootstrap" src="flutter_bootstrap.js"></script>';
const oldHome = '<h1 id="hero-title">YaBus</h1>';
const newCache = 'yabus-dev';

function testWorker(oldEntries, { serverShell = appShell, missingAsset } = {}) {
  const listeners = new Map();
  const stored = new Map([
    ['yabus-previous', new Map(Object.entries(oldEntries))],
    ['other-storage', new Map()],
  ]);
  const requests = [];
  let online = true;
  let skippedWaiting = false;
  let claimedClients = false;

  class WorkerRequest extends Request {
    constructor(input, init) {
      super(new URL(input, origin), init);
    }
  }

  async function fetch(input) {
    if (!online) throw new TypeError('Offline');
    const path = new URL(input.url ?? input, origin).pathname;
    requests.push(path);
    if (path === '/') return new Response(serverShell);
    if (path === '/app-shell.json') {
      return Response.json([
        '/index.html', '/landing.css', '/flutter_bootstrap.js', '/main.dart.js',
        '/assets/assets/ui_packs/platform.json', '/assets/docs/ui-packs/author-brief.md',
      ]);
    }
    if (path === missingAsset) return new Response(null, { status: 404 });
    return new Response(path);
  }

  function cacheKey(input) {
    const url = new URL(input.url ?? input, origin);
    return url.pathname + url.search;
  }

  runInNewContext(worker, {
    Request: WorkerRequest,
    URL,
    fetch,
    caches: {
      async open(name) {
        if (!stored.has(name)) stored.set(name, new Map());
        const entries = stored.get(name);
        return {
          async addAll(requests) {
            for (const request of requests) {
              const response = await fetch(request);
              if (!response.ok) throw new Error('Missing precache asset');
              entries.set(cacheKey(request), await response.text());
            }
          },
          async put(input, response) {
            entries.set(cacheKey(input), await response.text());
          },
        };
      },
      async keys() { return [...stored.keys()]; },
      async delete(name) { return stored.delete(name); },
      async match(input, { cacheName } = {}) {
        const entries = cacheName ? [stored.get(cacheName)] : [...stored.values()];
        for (const cache of entries) {
          if (cache?.has(cacheKey(input))) return new Response(cache.get(cacheKey(input)));
        }
        return undefined;
      },
    },
    self: {
      location: { origin },
      addEventListener(type, listener) { listeners.set(type, listener); },
      async skipWaiting() { skippedWaiting = true; },
      clients: {
        async claim() { claimedClients = true; },
      },
    },
  });

  return {
    stored,
    requests,
    get skippedWaiting() { return skippedWaiting; },
    get claimedClients() { return claimedClients; },
    goOffline() { online = false; },
    lifecycle(type) {
      let result;
      listeners.get(type)({ waitUntil(promise) { result = promise; } });
      return result;
    },
    navigate(path) {
      let result;
      listeners.get('fetch')({
        request: { url: origin + path, method: 'GET', mode: 'navigate' },
        respondWith(promise) { result = promise; },
      });
      return result;
    },
  };
}

for (const [startUrl, oldEntries] of [
  ['/', { '/': 'old Flutter app', '/index.html': 'old Flutter app' }],
  ['/app/', { '/': oldHome, '/index.html': oldHome, '/landing.css': 'old styles' }],
]) {
  test(`the ${startUrl} install gets the same new Flutter shell offline after updating`, async () => {
    const sw = testWorker(oldEntries);
    await sw.lifecycle('install');
    assert.equal(sw.skippedWaiting, true);
    assert.ok(sw.stored.has('yabus-previous'));
    assert.equal(sw.stored.get(newCache).get('/'), appShell);
    assert.ok(sw.stored.get(newCache).has('/version.json'));
    assert.equal(sw.requests.filter((path) => path === '/').length, 1);
    assert.equal(sw.requests.includes('/index.html'), false);
    assert.equal(sw.requests.includes('/landing.css'), false);

    await sw.lifecycle('activate');
    assert.equal(sw.claimedClients, true);
    assert.deepEqual([...sw.stored.keys()].sort(), ['other-storage', newCache]);

    sw.goOffline();
    for (const path of [startUrl, '/', '/app', '/app/', '/route/tpe/123?routeId=TPE123']) {
      assert.equal(await (await sw.navigate(path)).text(), appShell);
    }
  });
}

test('offline marketplace links fall back to the app with its own catalog and author brief', async () => {
  const sw = testWorker({});
  await sw.lifecycle('install');
  await sw.lifecycle('activate');
  sw.goOffline();
  const cache = sw.stored.get(newCache);
  assert.ok(cache.has('/assets/assets/ui_packs/platform.json'));
  assert.ok(cache.has('/assets/docs/ui-packs/author-brief.md'));
  for (const path of ['/marketplace/', '/marketplace/en', '/ui-packs', `/ui-packs?release=${'a'.repeat(64)}`]) {
    assert.equal(await (await sw.navigate(path)).text(), appShell);
  }
});

test('a stale root or a missing build asset leaves the previous install intact', async () => {
  for (const options of [{ serverShell: oldHome }, { missingAsset: '/main.dart.js' }]) {
    const sw = testWorker({ '/': oldHome }, options);
    await assert.rejects(sw.lifecycle('install'), /Flutter entry page|Missing precache asset/);
    assert.equal(sw.skippedWaiting, false);
    assert.equal(sw.stored.has(newCache), false);
    assert.equal(sw.stored.get('yabus-previous').get('/'), oldHome);
  }
});
