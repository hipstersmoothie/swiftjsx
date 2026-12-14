// Enough of node:path (POSIX) for Babel and the React Compiler in JSC.
const normalizeParts = (parts, absolute) => {
  const out = [];
  for (const part of parts) {
    if (!part || part === ".") continue;
    if (part === "..") { if (out.length && out[out.length - 1] !== "..") out.pop(); else if (!absolute) out.push(".."); }
    else out.push(part);
  }
  return out;
};
export const sep = "/";
export const delimiter = ":";
export function isAbsolute(p) { return p.startsWith("/"); }
export function normalize(p) {
  const abs = isAbsolute(p);
  const joined = normalizeParts(p.split("/"), abs).join("/");
  return (abs ? "/" : "") + (joined || (abs ? "" : "."));
}
export function join(...parts) { return normalize(parts.filter(Boolean).join("/")); }
export function resolve(...parts) {
  let resolved = "";
  for (let i = parts.length - 1; i >= 0 && !isAbsolute(resolved); i--) resolved = parts[i] + (resolved ? "/" + resolved : "");
  return normalize(isAbsolute(resolved) ? resolved : "/" + resolved);
}
export function dirname(p) { const i = p.lastIndexOf("/"); return i <= 0 ? (i === 0 ? "/" : ".") : p.slice(0, i); }
export function basename(p, ext) { let b = p.slice(p.lastIndexOf("/") + 1); if (ext && b.endsWith(ext)) b = b.slice(0, -ext.length); return b; }
export function extname(p) { const b = basename(p); const i = b.lastIndexOf("."); return i <= 0 ? "" : b.slice(i); }
export function relative(from, to) {
  const a = resolve(from).split("/").filter(Boolean), b = resolve(to).split("/").filter(Boolean);
  let i = 0;
  while (i < a.length && i < b.length && a[i] === b[i]) i++;
  return [...a.slice(i).map(() => ".."), ...b.slice(i)].join("/");
}
export function parse(p) { const ext = extname(p); return { root: isAbsolute(p) ? "/" : "", dir: dirname(p), base: basename(p), ext, name: basename(p, ext) }; }
export const posix = { sep, delimiter, isAbsolute, normalize, join, resolve, dirname, basename, extname, relative, parse };
export default posix;
