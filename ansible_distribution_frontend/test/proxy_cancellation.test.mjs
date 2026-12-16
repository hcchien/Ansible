import assert from 'node:assert/strict';
import {createServer,request} from 'node:http';
import {once} from 'node:events';
import {createFrontendServer} from '../server.mjs';
let received;
const reached=new Promise(resolve=>{received=resolve;});
let disconnected;
const closed=new Promise(resolve=>{disconnected=resolve;});
const upstream=createServer((req,res)=>{
  res.on('close',disconnected);
  received();
});
upstream.listen(0,'127.0.0.1'); await once(upstream,'listening');
const frontend=createFrontendServer({relayBaseUrl:`http://127.0.0.1:${upstream.address().port}`,logger:null});
frontend.listen(0,'127.0.0.1'); await once(frontend,'listening');
try {
  const client=request(`http://127.0.0.1:${frontend.address().port}/api/v3/notifications`);
  client.on('error',()=>{}); client.end();
  await reached;
  client.destroy();
  const timeout=setTimeout(()=>disconnected('timeout'),2000);
  try { assert.notEqual(await closed,'timeout','abandoning the browser request closes the upstream socket'); }
  finally { clearTimeout(timeout); }
} finally {
  frontend.closeAllConnections(); upstream.closeAllConnections();
  await Promise.all([new Promise(r=>frontend.close(r)),new Promise(r=>upstream.close(r))]);
}
console.log('ok - abandoned API requests release upstream sockets');
