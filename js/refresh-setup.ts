// Must run before the renderer is created: the reconciler registers itself
// with this hook, which is how React Refresh finds the root to update.
import * as RefreshRuntime from "react-refresh/runtime";

RefreshRuntime.injectIntoGlobalHook(globalThis);

// The build plugin (scripts/build.mjs) rewrites each app module to call these.
(globalThis as any).__swiftjsx_refresh = {
  register: RefreshRuntime.register,
  signature: RefreshRuntime.createSignatureFunctionForTransform,
  // Bundles from the on-device compiler: does a module export only components
  // (so a hot update can stop at it)? In the runtime, not in its types.
  isLikelyComponentType: (RefreshRuntime as unknown as { isLikelyComponentType(value: unknown): boolean }).isLikelyComponentType,
};

// Swift calls this after re-running an updated app bundle.
(globalThis as any).__swiftjsx_hotUpdate = () => {
  RefreshRuntime.performReactRefresh();
};
