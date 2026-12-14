// node built-ins Babel only touches for config files and terminal colors.
const handler = { get: (_, key) => (key === "__esModule" ? false : () => undefined) };
const stub = new Proxy({}, handler);
module.exports = stub;
