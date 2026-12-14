// Fast Refresh re-runs your whole app bundle: React Refresh keeps component
// state, but module-level things are created again (stores reset; timers,
// sockets and native objects from the old run keep going). `hot` handles
// both, like `import.meta.hot`:
//
//   export const useStore = (hot.data.store ??= create(...));   // survives updates
//   const player = native.AVPlayer.new();
//   hot.dispose(() => player.pause());                          // before the next update
//
// In production bundles there are no updates: `data` is a plain object and
// `dispose` callbacks never run.
//
// Bundles from the on-device compiler (host/compiler) re-run only the modules
// that changed, so a module's dispose callbacks run right before *it* re-runs
// (the linker says which module is running in `__swiftjsx_hotModule`).

const g = globalThis as any;
const state: { data: Record<string, any>; dispose: (() => void)[]; byModule: Record<string, (() => void)[]> } =
  (g.__swiftjsx_hot ??= { data: {}, dispose: [], byModule: {} });

function run(callbacks: (() => void)[]) {
  for (const callback of callbacks) {
    try {
      callback();
    } catch (error) {
      console.error(error instanceof Error ? `${error.message}\n${error.stack}` : String(error));
    }
  }
}

g.__swiftjsx_beforeHotUpdate = () => run(state.dispose.splice(0));
g.__swiftjsx_hotDisposeModule = (module: string) => run((state.byModule[module] ?? []).splice(0));

export const hot = {
  /** Kept across hot updates (the same object every run). */
  data: state.data,
  /** Runs once, right before the next hot update re-runs the bundle. */
  dispose(callback: () => void) {
    const module: string | undefined = g.__swiftjsx_hotModule;
    if (module) (state.byModule[module] ??= []).push(callback);
    else state.dispose.push(callback);
  },
};
