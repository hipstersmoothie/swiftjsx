// The worklets plugin strips TypeScript from each worklet's source with
// esbuild's transformSync; on the phone, Babel's TypeScript transform does it.
import { transformSync as babel } from "@babel/core";
import typescript from "@babel/plugin-transform-typescript";
export function transformSync(code) {
  const result = babel(code, { babelrc: false, configFile: false, compact: true, comments: false, plugins: [[typescript, { allExtensions: true }]] });
  return { code: result.code };
}
