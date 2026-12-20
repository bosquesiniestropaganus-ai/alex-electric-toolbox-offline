const CACHE='olimpo-dhi-v5-20261219-1';
self.addEventListener('install',event=>event.waitUntil(caches.open(CACHE).then(c=>c.addAll(['/','/manifest.webmanifest'])).then(()=>self.skipWaiting())));
self.addEventListener('activate',event=>event.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k.startsWith('olimpo-dhi-')&&k!==CACHE).map(k=>caches.delete(k)))).then(()=>self.clients.claim())));
self.addEventListener('fetch',event=>{
 const u=new URL(event.request.url);
 if(u.origin!==self.location.origin||event.request.method!=='GET'||u.pathname.startsWith('/api/')||u.pathname==='/healthz')return;
 if(event.request.mode==='navigate'||u.pathname==='/manifest.webmanifest'){
  event.respondWith(fetch(event.request).then(response=>{if(response.ok){const copy=response.clone();event.waitUntil(caches.open(CACHE).then(c=>c.put(event.request.mode==='navigate'?'/':u.pathname,copy)));}return response;}).catch(()=>caches.match(event.request.mode==='navigate'?'/':u.pathname)));
 }
});
