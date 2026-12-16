// Service worker : rend le site installable et utilisable hors ligne (coque seulement).
// Réseau d'abord (toujours la dernière version), cache en secours. Supabase n'est jamais mis en cache.
const CACHE = 'squadingo-v8';
const SHELL = ['./', './index.html', './manifest.webmanifest', './vendor/supabase.js',
  './fonts/space-grotesk-latin.woff2', './fonts/archivo-900-latin.woff2', './icons/icon-192.png', './icons/icon-512.png'];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(CACHE).then(c => c.addAll(SHELL)).then(() => self.skipWaiting()));
});

self.addEventListener('activate', e => {
  e.waitUntil(caches.keys()
    .then(keys => Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k))))
    .then(() => self.clients.claim()));
});

self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin !== location.origin) return;
  e.respondWith(
    fetch(req).then(res => {
      if (res.ok || res.type === 'opaque') {
        const copy = res.clone();
        caches.open(CACHE).then(c => c.put(req, copy));
      }
      return res;
    }).catch(() => caches.match(req, { ignoreSearch: true })
      .then(r => r || (req.mode === 'navigate' ? caches.match('./index.html') : undefined))
      .then(r => r || Response.error()))
  );
});

// Notifications : « Paul a validé « Courir 10 km » · +3 pts ».
// Plusieurs validations sur le même bingo sont regroupées dans une seule notification.
self.addEventListener('push', e => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (_) { d = { body: e.data && e.data.text() }; }
  const tag = d.tag || 'squadingo';
  e.waitUntil((async () => {
    // Bingo déjà ouvert et visible : le classement se met à jour tout seul, pas besoin de notifier
    const wins = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    if (d.bingo && wins.some(w => w.visibilityState === 'visible' && w.focused && w.url.includes('b=' + d.bingo))) return;
    const prev = (await self.registration.getNotifications({ tag }))[0];
    const lines = [d.body || '', ...((prev && prev.data && prev.data.lines) || [])].filter(Boolean).slice(0, 5);
    await self.registration.showNotification(d.title || 'Squadingo', {
      body: lines.join('\n'), tag, renotify: true,
      icon: 'icons/icon-192.png', badge: 'icons/badge-96.png',
      data: { url: d.url || './', lines }
    });
  })());
});

self.addEventListener('notificationclick', e => {
  e.notification.close();
  const url = new URL((e.notification.data && e.notification.data.url) || './', self.registration.scope).href;
  e.waitUntil((async () => {
    const wins = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    const w = wins.find(c => c.url.startsWith(self.registration.scope));
    if (w) { await w.focus(); return w.navigate ? w.navigate(url).catch(() => {}) : undefined; }
    return self.clients.openWindow(url);
  })());
});
