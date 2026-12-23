/* Opens the app from this device, so it starts at once on a weak connection and still starts with none.
   The trips themselves are kept by the page (localStorage). This keeps the page, what it's made of, and
   the map tiles someone has already looked at. */
const CACHE = 'wtn-v10';
const TILES = 'wtn-tiles', TILE_MAX = 700, WEEK = 6048e5; // a tile is good for a week, as OpenStreetMap asks
const PAGE = '/';
const PARTS = [
  '/supabase.js',
  '/vendor/fonts/inter.woff2', '/vendor/fonts/inter-ext.woff2', '/vendor/fonts/inter-vn.woff2',
  '/vendor/fonts/cormorant.woff2', '/vendor/fonts/cormorant-ext.woff2', '/vendor/fonts/cormorant-vn.woff2',
  '/vendor/fonts/logo.woff2',
  '/vendor/leaflet/leaflet.js', '/vendor/leaflet/leaflet.css',
  '/v4-manifest.json', '/icons/icon.svg', '/icons/v2-180.png',
];
const wait = ms => new Promise(r => setTimeout(r, ms));
const get = (url, ms = 20000) => fetch(url, {cache: 'no-cache', signal: AbortSignal.timeout?.(ms)});
const buildOf = html => /<meta name="build" content="(\w+)">/.exec(html)?.[1];
// Two copies of the page are the same if the server says so. The rules it's sent with count too: they're kept with it.
const stamp = r => r && r.headers.get('etag') + '|' + r.headers.get('content-security-policy');

self.addEventListener('install', e => {
  e.waitUntil((async () => {
    const c = await caches.open(CACHE);
    await Promise.all(PARTS.map(p => get(p).then(r => r.ok && c.put(p, r)).catch(() => {}))); // a missing icon is no reason to go without the rest
    await renew().catch(() => {});
    await self.skipWaiting();
  })());
});

self.addEventListener('activate', e => {
  e.waitUntil((async () => {
    await Promise.all((await caches.keys()).filter(k => k !== CACHE && k !== TILES).map(k => caches.delete(k)));
    await self.registration.navigationPreload?.disable().catch(() => {}); // the page no longer comes from the network
    await self.clients.claim();
  })());
});

// Look for a newer version and put it away for next time. Returns the page if there was one.
async function renew() {
  const c = await caches.open(CACHE), old = await c.match(PAGE), r = await get(PAGE);
  if (!r.ok || r.redirected) return null;
  if (old && r.headers.get('etag') && stamp(r) === stamp(old)) return null;
  const html = await r.clone().text(), build = buildOf(html);
  if (!build) return null; // not our page
  // Its parts first, so a new page never starts with an old library
  if (old) await Promise.all(PARTS.map(p => get(p).then(x => x.ok && c.put(p, x)).catch(() => {})));
  await c.put(PAGE, r.clone());
  return r;
}
// Tell the open pages which version is on the device now. One that's older puts itself up to date when nobody is busy in it.
async function announce() {
  const p = await (await caches.open(CACHE)).match(PAGE), build = p && buildOf(await p.text());
  if (build) for (const w of await self.clients.matchAll({type: 'window'})) w.postMessage({build});
}
const lookForNew = () => renew().catch(() => null).then(announce);
self.addEventListener('message', e => { if (e.data === 'check') e.waitUntil(lookForNew()); });

async function openApp(e) {
  const old = await (await caches.open(CACHE)).match(PAGE);
  if (!old) {
    const r = await fetch(e.request);
    if (r.ok) e.waitUntil(renew().catch(() => {}));
    return r;
  }
  e.waitUntil(lookForNew());
  return old;
}
// The handbook and the public share page: from the network, or the last copy when that takes too long
async function openOther(e, key) {
  const c = await caches.open(CACHE), net = fetch(e.request).then(r => { if (r.ok) c.put(key, r.clone()); return r; });
  const old = await c.match(key);
  if (!old) return net;
  net.catch(() => {});
  return Promise.race([net.catch(() => old), wait(3000).then(() => old)]);
}
// Only tiles that were looked at are kept, never fetched ahead: OpenStreetMap's servers are a favour, not a download
async function tile(e) {
  const c = await caches.open(TILES), old = await c.match(e.request.url);
  if (old && Date.now() - old.headers.get('x-at') < WEEK) return old;
  try {
    const r = await fetch(e.request);
    if (r.type === 'opaque') return r; // can't be looked into, so it can't be kept
    if (!r.ok) return old || r;
    const kept = new Response(await r.clone().blob(), {headers: {'content-type': 'image/png', 'x-at': Date.now()}});
    e.waitUntil(c.put(e.request.url, kept).then(async () => {
      if (Math.random() > .05) return; // tidy up now and then, oldest first
      const all = await c.keys();
      await Promise.all(all.slice(0, Math.max(0, all.length - TILE_MAX)).map(k => c.delete(k)));
    }).catch(() => {}));
    return r;
  } catch { return old || Response.error(); }
}

self.addEventListener('fetch', e => {
  const {request} = e, url = new URL(request.url);
  if (request.method !== 'GET') return;
  if (url.hostname === 'tile.openstreetmap.org') return e.respondWith(tile(e));
  if (url.origin !== self.location.origin) return; // trips, weather, places and photos are always live

  if (request.mode === 'navigate') {
    if (url.searchParams.has('share') || /^\/(v1(\.html)?|guide)\/?$/.test(url.pathname)) return e.respondWith(openOther(e, '/v1'));
    if (/^\/(index\.html|v4(\.html)?)?$/.test(url.pathname)) return e.respondWith(openApp(e));
    return e.respondWith(fetch(request).catch(async err => (await caches.match(PAGE)) || Promise.reject(err)));
  }

  // The page's parts, fonts and icons: this device first
  e.respondWith((async () => {
    const c = await caches.open(CACHE), old = await c.match(request);
    if (old) return old;
    const r = await fetch(request);
    if (r.ok) c.put(request, r.clone());
    return r;
  })());
});
