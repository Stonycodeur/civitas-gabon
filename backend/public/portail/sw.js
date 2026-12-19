// Service worker : met en cache UNIQUEMENT la coquille statique. Aucune page ni donnée personnelle n'est jamais mise en cache.
var CACHE = 'civitas-shell-v1', SHELL = ['/portail/portail.css', '/portail/portail.js', '/portail/offline.html'];
self.addEventListener('install', function (e) { e.waitUntil(caches.open(CACHE).then(function (c) { return c.addAll(SHELL); })); self.skipWaiting(); });
self.addEventListener('activate', function (e) { e.waitUntil(caches.keys().then(function (k) { return Promise.all(k.filter(function (x) { return x !== CACHE; }).map(function (x) { return caches.delete(x); })); })); });
self.addEventListener('fetch', function (e) {
  var u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.origin !== location.origin) return;
  if (SHELL.indexOf(u.pathname) !== -1) { e.respondWith(caches.match(e.request).then(function (r) { return r || fetch(e.request); })); return; }
  if (e.request.mode === 'navigate') e.respondWith(fetch(e.request).catch(function () { return caches.match('/portail/offline.html'); }));   // réseau d'abord ; jamais de page en cache
});
