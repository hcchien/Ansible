// Same Web Crypto implementation for the browser probe and stats process.
const subtle = crypto.subtle;
const bytes = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const encode = (data) => btoa(String.fromCharCode(...new Uint8Array(data)));
const context = (scope) => new TextEncoder().encode('elix:consensus:v1:' + scope);
export async function keypair() {
  const pair = await subtle.generateKey('X25519', false, ['deriveBits']);
  return {
    privateKey: pair.privateKey,
    publicKey: encode(await subtle.exportKey('raw', pair.publicKey)),
  };
}
async function derive(privateKey, peer, scope) {
  const publicKey = await subtle.importKey('raw', bytes(peer), 'X25519', false, []);
  const secret = await subtle.deriveBits({ name: 'X25519', public: publicKey }, privateKey, 256);
  const input = await subtle.importKey('raw', secret, 'HKDF', false, ['deriveKey']);
  return subtle.deriveKey(
    { name: 'HKDF', hash: 'SHA-256', salt: new Uint8Array(32), info: context(scope) },
    input,
    { name: 'AES-GCM', length: 256 },
    false,
    ['encrypt', 'decrypt'],
  );
}
export async function seal(peer, scope, choice) {
  if (![0, 1, 2].includes(choice)) throw Error('invalid_choice');
  const ephemeral = await keypair();
  const key = await derive(ephemeral.privateKey, peer, scope);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ciphertext = await subtle.encrypt(
    { name: 'AES-GCM', iv, additionalData: context(scope) },
    key,
    Uint8Array.of(choice),
  );
  return { epk: ephemeral.publicKey, iv: encode(iv), ciphertext: encode(ciphertext) };
}
export async function open(privateKey, scope, box) {
  const key = await derive(privateKey, box.epk, scope);
  const plain = new Uint8Array(
    await subtle.decrypt(
      { name: 'AES-GCM', iv: bytes(box.iv), additionalData: context(scope) },
      key,
      bytes(box.ciphertext),
    ),
  );
  if (plain.length !== 1 || plain[0] > 2) throw Error('invalid_choice');
  return plain[0];
}
