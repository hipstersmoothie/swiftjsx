// What React Compiler should know about swiftjsx's hooks (its
// `moduleTypeProvider`). A shared value is a mutable box with a stable
// identity, like Reanimated's: games keep their whole state in one and change
// it in place from worklets and handlers (`game.value.score += 10`). Left to
// its defaults, the compiler treats a hook's result as frozen and skips any
// component that does that, as Reanimated's hooks were before the compiler
// learned about them.
const SHARED_VALUE_HOOKS = ["useSharedValue", "useDerivedValue", "useGamepad", "useDeviceMotion", "useMicrophone"];

const mutableHook = { kind: "hook", returnType: { kind: "type", name: "Ref" }, returnValueKind: "mutable", noAlias: true };

export function moduleTypeProvider(moduleName) {
  if (moduleName !== "swiftjsx") return null;
  return { kind: "object", properties: Object.fromEntries(SHARED_VALUE_HOOKS.map((name) => [name, mutableHook])) };
}
