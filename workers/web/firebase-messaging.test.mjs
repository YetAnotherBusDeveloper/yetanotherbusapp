import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';

const worker = readFileSync(new URL('../../web/firebase-messaging-sw.js', import.meta.url), 'utf8');
const origin = 'https://busapp.avianjay.sbs';

async function setup() {
  let background, click;
  const shown = [];
  const opened = [];
  const ready = runInNewContext(worker, {
    importScripts() {},
    URL,
    fetch: async () => ({ ok: true, json: async () => ({ web_enabled: true, app_base_url: origin }) }),
    firebase: {
      apps: [{}],
      messaging: () => ({ onBackgroundMessage(fn) { background = fn; } }),
    },
    self: {
      location: new URL(origin),
      registration: { showNotification: (title, args) => shown.push({ title, ...args }) },
      addEventListener(type, fn) { if (type === 'notificationclick') click = fn; },
    },
    clients: { matchAll: async () => [], openWindow: url => opened.push(url) },
  });
  await ready;
  async function tap(data) {
    let task;
    click({ notification: { data, close() {} }, waitUntil(promise) { task = promise; } });
    await task;
  }
  return { background, tap, shown, opened };
}

test('FCM SDK handles notification payloads; data-only fallback shows one unexpired reminder', async () => {
  const { background, shown, tap, opened } = await setup();
  const data = { title: '307', body: 'Arriving', link: '/route/tpe/307?stopId=1' };
  await background({ notification: { title: '307' }, data });
  await background({ data: { ...data, expires_at: '1' } });
  assert.equal(shown.length, 0);
  await background({ data });
  assert.equal(shown.length, 1);
  assert.equal(shown[0].body, 'Arriving');
  await tap(shown[0].data);
  assert.deepEqual(opened, [origin + data.link]);
});

test('data-only clicks cannot navigate off origin, to settings or stale routes', async () => {
  const { background, shown, tap, opened } = await setup();
  for (const link of ['https://invalid.example/route/a', '//invalid.example/route/a', '/settings']) {
    await tap({ link });
  }
  await tap({ link: '/route/tpe/1', expiresAt: '1' });
  await background({ data: { announcement_id: 'news/test', content: 'Read this' } });
  await tap(shown[0].data);
  assert.deepEqual(opened, [origin + '/announcement/news%2Ftest']);
});
