// Keeps /homescreen (homescreen.html) on the phone, so a gadget added to the Home Screen opens
// without the network after its first launch. Only that page: the scope is its path.
// Cache first (the launch is instant), refreshed in the background.
var CACHE = 'gadgat-homescreen-v1';
var page = new URL(self.registration.scope).pathname;

self.addEventListener('install', function (event) {
  self.skipWaiting();
  event.waitUntil(caches.open(CACHE).then(function (cache) { return cache.add(page); }));
});

self.addEventListener('activate', function (event) {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('fetch', function (event) {
  var url = new URL(event.request.url);
  if (event.request.mode !== 'navigate' || url.origin !== location.origin || url.pathname !== page) return;
  event.respondWith(caches.open(CACHE).then(function (cache) {
    return cache.match(page).then(function (cached) {
      var fresh = fetch(page).then(function (response) {
        if (response.ok) cache.put(page, response.clone());
        return response;
      });
      if (cached) {
        event.waitUntil(fresh.catch(function () {}));
        return cached;
      }
      return fresh;
    });
  }));
});
