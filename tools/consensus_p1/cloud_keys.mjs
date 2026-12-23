// Persist only KMS ciphertext. Bind each encrypted object to its topic.
const { CONSENSUS_BUCKET: bucket, CONSENSUS_KMS: key } = process.env;
async function access() {
  const meta = await fetch('http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token', {
    headers: { 'Metadata-Flavor':'Google' }, signal: AbortSignal.timeout(3000)
  });
  if (!meta.ok) throw Error('metadata');
  return (await meta.json()).access_token;
}
async function call(token, url, method, data) {
  const res = await fetch(url, { method, redirect:'error', signal:AbortSignal.timeout(6500),
    headers:{authorization:'Bearer '+token,'content-type':'application/json'},
    body:data && JSON.stringify(data) });
  if (method==='DELETE' && (res.ok || res.status===404)) return;
  if (!res.ok) throw Error('storage');
  return res.json();
}
export async function topicKey(topic,op,keys) {
  if (!/^[a-f0-9-]{36}$/.test(topic)) throw Error('topic');
  const token=await access();
  const kms='https://cloudkms.googleapis.com/v1/'+key+':';
  const object='https://storage.googleapis.com/storage/v1/b/'+bucket+'/o/'+topic;
  const additionalAuthenticatedData=Buffer.from(topic).toString('base64');
  if (op==='destroy') return call(token,object,'DELETE');
  if (op==='create') {
    const plaintext=Buffer.from(JSON.stringify(keys)).toString('base64');
    const {ciphertext}=await call(token,kms+'encrypt','POST',{plaintext,additionalAuthenticatedData});
    if (!ciphertext) throw Error('encryption');
    await call(token,'https://storage.googleapis.com/upload/storage/v1/b/'+bucket+'/o?uploadType=media&ifGenerationMatch=0&name='+topic,'POST',{ciphertext});
    return;
  }
  const {ciphertext}=await call(token,object+'?alt=media','GET');
  const {plaintext}=await call(token,kms+'decrypt','POST',{ciphertext,additionalAuthenticatedData});
  return JSON.parse(Buffer.from(plaintext,'base64').toString());
}
