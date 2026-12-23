# Effects, tilt and haptics (2.5D)

Ordinary views can look 3D: tilt them in perspective, follow the phone's motion, add Metal shader effects, use mesh gradients, and play haptic patterns.

```tsx
import { useState } from "react";
import { ZStack, VStack, Text, MeshGradient, useDeviceMotion, useAnimatedStyle, playHaptics } from "swiftjsx";

export default function App() {
  const motion = useDeviceMotion();
  const [taps, setTaps] = useState(0);
  const card = useAnimatedStyle(() => ({
    rotateY: motion.value.tilt.x * 20,
    rotateX: -motion.value.tilt.y * 20,
    effect: [{ type: "holographic", tilt: motion.value.tilt }, { type: "ripple", trigger: taps }],
  }));
  return (
    <ZStack>
      <MeshGradient columns={3} rows={3} animated colors={["#1e1b4b", "#2a2566", "#373080"]} ignoresSafeArea />
      <VStack animatedStyle={card} perspective={1.3} frame={{ width: 250, height: 350 }} cornerRadius={22}
        background={{ gradient: ["#c7d2fe", "#f5d0fe"], start: "topLeading", end: "bottomTrailing" }}
        shadow={{ radius: 20, y: 10, color: "black/40" }}
        onTapGesture={() => { setTaps(taps + 1); void playHaptics("sparkle"); }}>
        <Text font="title" fontWeight="bold">Holo card</Text>
      </VStack>
    </ZStack>
  );
}
```

- `rotateX` / `rotateY` tilt a view in degrees, with `perspective` (0 flat, 1 default, 2 strong). The older `rotation3D={{ degrees, axis }}` still works.
- `useDeviceMotion()` returns a shared value: `tilt: { x, y }` (-1…1 from how the phone was first held), `roll`, `pitch`, `yaw` (radians), `gravity` and `acceleration`.
  - Read it in `useAnimatedStyle`, `useDerivedValue` or a canvas, so it updates every frame without React renders.
  - It needs no permission. In the simulator it stays at rest, so add a gentle `withRepeat` sway if the card should move there too.
- `effect`: one or a list of these, each type once:
  - `{ type: "holographic", tilt, intensity }`: rainbow foil with glints.
  - `{ type: "ripple", trigger, origin }`: a ripple each time `trigger` changes; without a trigger it repeats.
  - `{ type: "wave", amplitude, wavelength, speed }`
  - `{ type: "noise", amount }`: film grain.
  - `{ type: "pixelate", size }`
  - `{ type: "chromatic", offset, animated }`: glitch.
  - `{ type: "shine", duration }`: a highlight sweeping across.
  - `{ type: "glow", color, radius, pulse }`
  - Looks for a whole game or screen:
    - `{ type: "crt", curvature, scanlines, vignette, aberration }`: an old curved TV.
    - `{ type: "scanlines", intensity, spacing }`.
    - `{ type: "dither", levels, size, colors }`: ordered-dither pixels (`colors` maps them onto your palette).
    - `{ type: "bloom", threshold, intensity, radius }`: bright parts glow, for neon.
    - `{ type: "paper", amount, tint }`: paper grain and fibers.
    - `{ type: "sketch", amount, fps }`: pencil edges that boil a few times a second. It wobbles everything in the view, so put it on a background shape rather than on text.
    - `{ type: "posterize", levels }`.
    - `{ type: "ink", thickness, strength, color }`: inked outlines.
  - They work on any view, including a `Canvas`. A `Scene2D` takes `post="crt"` instead (docs "games").
  - In a Home Screen widget they're a still picture of one moment (docs "widgets").
  - To turn an effect off, set its intensity or amount to 0 rather than removing it; removing a type rebuilds the view.
- You can't write your own shader code; use the built-in effects above, which run on the GPU.
- `<MeshGradient columns rows colors points animated speed>` blends colors between grid points. Keep to close shades of one color: different hues mix to mud. `animated` makes it drift. It fills the space it's offered.
- `playHaptics(preset | events)` plays a pattern:
  - Presets: "heartbeat", "drumroll", "rumble", "dice", "levelUp", "sparkle".
  - Your own: `[{ time, type: "tap" | "buzz", duration, intensity, sharpness }]`, in seconds and 0–1.
  - `haptic("light")` is still the one-tap version.
- Real 3D objects: docs "3d".
