/// YABus Service Worker – versioned app-shell cache and network-first
/// navigation.
///
/// BUILD_VERSION is stamped at deploy time by scripts/stamp-web-build.mjs,
/// so every deployment ships a byte-different sw.js with its own cache name.
/// Installing the new worker precaches the new build; activating it deletes
/// only prior YABus caches, so clients switch to the new build atomically after
/// one reload. The build stamp script generates app-shell.json from the actual
/// Flutter output, avoiding a stale hand-maintained asset list.
const BUILD_VERSION = '__YABUS_BUILD_VERSION__';
const CACHE_NAME = 'yabus-' + (BUILD_VERSION.startsWith('__') ? 'dev' : BUILD_VERSION);

// Cloudflare redirects /index.html to the asset-first root.
const APP_SHELL_URL = '/';
const APP_SHELL_MANIFEST_URL = '/app-shell.json';
const BASE_PRECACHE_URLS = [
  APP_SHELL_MANIFEST_URL,
  '/manifest.json',
  '/version.json',
  '/favicon.png',
  '/icons/Icon-192.png',
  '/icons/Icon-512.png',
  '/icons/Icon-maskable-192.png',
  '/icons/Icon-maskable-512.png',
];

const STATIC_ASSET_PATHS = new Set([
  '/flutter.js',
  '/flutter_bootstrap.js',
  '/main.dart.js',
  '/main.dart.mjs',
  '/main.dart.wasm',
  '/manifest.json',
  '/favicon.png',
]);
const STATIC_ASSET_PREFIXES = [
  '/assets/',
  '/canvaskit/',
  '/icons/',
  '/splash/',
];

/// Paths that must always bypass the cache (network-only).
const NETWORK_ONLY_PATHS = [
  '/sw.js',
  '/firebase-messaging-sw.js',
  '/flutter_service_worker.js',
];

/// Paths that should prefer the network but still fall back to cache when
/// the app starts offline.
const NETWORK_FIRST_PATHS = [
  '/version.json',
];

function isStaticAsset(pathname) {
  return (
    STATIC_ASSET_PATHS.has(pathname) ||
    STATIC_ASSET_PREFIXES.some((prefix) => pathname.startsWith(prefix))
  );
}

function matchCached(request) {
  return caches.match(request, { cacheName: CACHE_NAME });
}

async function appShellUrls() {
  const response = await fetch(APP_SHELL_MANIFEST_URL, { cache: 'reload' });
  if (!response.ok) {
    throw new Error(`App shell manifest request failed (${response.status})`);
  }
  const urls = await response.json();
  if (!Array.isArray(urls)) {
    throw new Error('App shell manifest is invalid');
  }
  return urls.filter((url) => typeof url === 'string' && isStaticAsset(url));
}

async function precache(cache) {
  const shellRequest = new Request(APP_SHELL_URL, { cache: 'reload', redirect: 'error' });
  const shell = await fetch(shellRequest);
  // During migration, an outdated edge response could still contain the old
  // homepage. Keep the previous worker active until we have a Flutter shell.
  if (!shell.ok || !(await shell.clone().text()).includes('id="yabus-app-bootstrap"')) {
    throw new Error('App shell request did not return the Flutter entry page');
  }
  const urls = new Set([...BASE_PRECACHE_URLS, ...(await appShellUrls())]);
  // `addAll` rejects the installation if any required build asset is missing,
  // keeping the currently active offline shell intact.
  await cache.addAll([...urls].map((url) => new Request(url, { cache: 'reload' })));
  await cache.put(APP_SHELL_URL, shell);
}

// ── Install ────────────────────────────────────────────────────
self.addEventListener('install', (event) => {
  event.waitUntil(
    caches
      .open(CACHE_NAME)
      .then(precache)
      .then(() => self.skipWaiting())
      .catch(async (error) => {
        await caches.delete(CACHE_NAME);
        throw error;
      }),
  );
});

// ── Activate ───────────────────────────────────────────────────
self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(
        keys
          .filter((key) => key.startsWith('yabus-') && key !== CACHE_NAME)
          .map((key) => caches.delete(key)),
      ),
    ).then(() => self.clients.claim()),
  );
});

// ── Fetch ──────────────────────────────────────────────────────
self.addEventListener('fetch', (event) => {
  if (event.request.method !== 'GET') return;

  const url = new URL(event.request.url);

  // Leave cross-origin requests (CDN scripts, analytics, external APIs) to
  // the browser: caching them here would freeze them across deployments.
  if (url.origin !== self.location.origin) return;

  // Network-only: service worker scripts must never be cached
  if (NETWORK_ONLY_PATHS.some((p) => url.pathname === p)) {
    event.respondWith(fetch(event.request));
    return;
  }

  if (event.request.mode === 'navigate') {
    event.respondWith(
      fetch(event.request, { cache: 'no-cache' }).catch(() => matchCached(APP_SHELL_URL)),
    );
    return;
  }

  // Network-first with cache fallback for version.json so offline startup
  // can still read the previously fetched app metadata.
  if (NETWORK_FIRST_PATHS.some((p) => url.pathname === p)) {
    const cacheKey = `${url.origin}${url.pathname}`;
    event.respondWith(
      fetch(event.request)
        .then((response) => {
          if (response && response.status === 200) {
            const clone = response.clone();
            caches.open(CACHE_NAME).then((cache) => cache.put(cacheKey, clone));
          }
          return response;
        })
        .catch(() => matchCached(cacheKey)),
    );
    return;
  }

  // Cache-first only for known Flutter build assets. Navigations always reach
  // the network first so direct links pick up new deployments.
  if (isStaticAsset(url.pathname)) {
    event.respondWith(
      matchCached(event.request).then((cached) => {
        if (cached) return cached;
        // `no-cache` revalidates with the origin so the browser HTTP cache
        // cannot repopulate a fresh deployment's cache with stale assets.
        return fetch(url.href, { cache: 'no-cache', credentials: 'same-origin' })
          .then((response) => {
            if (response && response.status === 200) {
              const clone = response.clone();
              caches.open(CACHE_NAME).then((cache) => cache.put(event.request, clone));
            }
            return response;
          })
          .catch(() => matchCached(event.request));
      }),
    );
    return;
  }

  event.respondWith(fetch(event.request).catch(() => matchCached(event.request)));
});
