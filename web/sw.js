/* Keeps the app working offline. Pages load fresh when online and fall back to the saved copy when not. */
const CACHE = 'notes-v12';
const CORE = ['/', '/manifest.webmanifest', '/icon-180.png', '/icon-192.png', '/vendor/icons.css'];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(CACHE).then(c => c.addAll(CORE)).then(() => self.skipWaiting()));
});

self.addEventListener('activate', e => {
  e.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

const withTimeout = (p, ms) => Promise.race([p, new Promise((_, rej) => setTimeout(() => rej(new Error('timeout')), ms))]);

self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin !== location.origin) return;
  // Accounts, sync, photos and shared pages always go to the network
  if (url.pathname.startsWith('/api/') || url.pathname.startsWith('/s/')) return;

  // The app page: try the network first so updates show up, use the saved copy when offline
  if (url.pathname === '/' || url.pathname === '/index.html') {
    e.respondWith((async () => {
      try {
        const res = await withTimeout(fetch(req), 4000);
        if (res.ok) {
          const copy = res.clone();
          caches.open(CACHE).then(c => c.put('/', copy));
        }
        return res;
      } catch (_) {
        return (await caches.match('/')) || fetch(req);
      }
    })());
    return;
  }

  // Icons, fonts and other files: saved copy first, then the network
  e.respondWith(
    caches.match(req).then(hit => hit || fetch(req).then(res => {
      if (res.ok) {
        const copy = res.clone();
        caches.open(CACHE).then(c => c.put(req, copy));
      }
      return res;
    }))
  );
});
