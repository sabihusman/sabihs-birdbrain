// Replaces the retired web app's service worker, which would otherwise keep showing the old app from its cache
// (DECISIONS.md #247). It empties that cache, removes itself and loads the page again. Saved birds are not touched.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => {
  event.waitUntil(
    (async () => {
      for (const key of await caches.keys()) await caches.delete(key);
      await self.registration.unregister();
      for (const client of await self.clients.matchAll({ type: 'window' })) await client.navigate(client.url);
    })(),
  );
});
