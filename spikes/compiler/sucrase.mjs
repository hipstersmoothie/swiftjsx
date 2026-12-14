// Sucrase for comparison: TypeScript, JSX and imports only (no React
// Compiler, no React Refresh, no worklets).
import { transform } from "sucrase";

export function compileFile(source, filename) {
  return { code: transform(source, { transforms: ["typescript", "jsx", "imports"], jsxRuntime: "automatic", production: false, filePath: filename }).code };
}
