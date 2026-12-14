export function inspect(value) { try { return JSON.stringify(value); } catch { return String(value); } }
export function inherits(ctor, superCtor) { Object.setPrototypeOf(ctor.prototype, superCtor.prototype); Object.setPrototypeOf(ctor, superCtor); }
export function deprecate(fn) { return fn; }
export function debuglog() { return () => {}; }
export function format(...args) { return args.map(String).join(" "); }
export function isDeepStrictEqual(a, b) { return JSON.stringify(a) === JSON.stringify(b); }
export const promisify = (fn) => (...args) => new Promise((ok, fail) => fn(...args, (e, v) => (e ? fail(e) : ok(v))));
export default { inspect, inherits, deprecate, debuglog, format, isDeepStrictEqual, promisify };
