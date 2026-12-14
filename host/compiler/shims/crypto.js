// The React Compiler hashes a component's source to reset its memo cache when
// the source changes (enableResetCacheOnSourceFileChanges). Change detection
// only: a fast 64-bit FNV-1a, not a real HMAC.
function fnv(text) {
  let h1 = 0x811c9dc5, h2 = 0x01000193;
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i);
    h1 = Math.imul(h1 ^ c, 0x01000193) >>> 0;
    h2 = Math.imul(h2 ^ c, 0x5bd1e995) >>> 0;
  }
  return h1.toString(16).padStart(8, "0") + h2.toString(16).padStart(8, "0");
}
export function createHmac(_algorithm, key) {
  let data = String(key) + "\u0000";
  const hmac = { update(text) { data += String(text); return hmac; }, digest() { return fnv(data); } };
  return hmac;
}
export function createHash() { return createHmac("", ""); }
export default { createHmac, createHash };
