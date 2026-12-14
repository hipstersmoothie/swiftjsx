// node:assert, as Babel uses it (a function plus a few methods).
function assert(value, message) { if (!value) throw new Error(message || "Assertion failed"); }
assert.ok = assert;
assert.equal = (a, b, m) => assert(a == b, m);
assert.strictEqual = (a, b, m) => assert(a === b, m);
assert.notStrictEqual = (a, b, m) => assert(a !== b, m);
assert.fail = (m) => { throw new Error(m || "Failed"); };
module.exports = assert;
