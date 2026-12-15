# 2D games: Scene2D

`<Scene2D>` is a game world (SpriteKit) with sprites, physics, collisions, a camera and particles. Use it for arcade games, platformers, pinball, falling-block and catch games, and physics toys. Emoji make great art with no files. (`<Canvas>` suits drawing; `<Scene3D>` is for 3D.)

```tsx
import { useRef, useState } from "react";
import { VStack, Text, Scene2D, Sprite, Shape2D, Label2D, Particles2D, playSound, type HostInstance } from "swiftjsx";

export default function App() {
  const frog = useRef<HostInstance>(null);
  const [score, setScore] = useState(0);
  return (
    <VStack>
      <Scene2D frame={{ width: 360, height: 600 }} bounds="walls" gravity={[0, 9.8]} background="#0f172a"
        onTap={() => { frog.current?.push([0, -650]); playSound("jump"); }}>
        <Sprite ref={frog} name="frog" emoji="🐸" size={48} position={[180, 500]}
          physics={{ mode: "dynamic", rotates: false, bounce: 0.1 }}
          onContact={(other) => { if (other.name === "fly") { setScore(score + 1); playSound("coin"); } }} />
        <Shape2D shape="rect" size={[120, 16]} cornerRadius={8} position={[100, 380]} color="#22c55e" physics="static" />
        <Sprite name="fly" emoji="🪰" size={28} position={[260, 200]} physics={{ mode: "static", sensor: true }} />
        <Label2D text={`${score}`} fontSize={36} color="white" position={[180, 60]} zIndex={5} />
        <Particles2D preset="snow" position={[180, 0]} />
      </Scene2D>
    </VStack>
  );
}
```

- **Coordinates**: points from the scene's top-left, with y going down. `position` is the sprite's center. `rotation` is in degrees clockwise. Give the scene a `frame`.
- **Sprites**: `<Sprite emoji="🚀">`, `<Sprite systemImage="star.fill" color="yellow">` or `<Sprite image="https://…png">` (the host goes in `network`). Set `size` as one number or `[w, h]`. `<Shape2D shape="rect" | "circle" | "capsule" | "polygon">` takes `color`, `stroke`, `cornerRadius`, and `points` for polygons. `<Label2D text>` puts text in the world. `<Group2D>` moves its children together.
- **Physics**: `physics="dynamic"` falls and collides, `"static"` is ground and walls, `"kinematic"` moves only when you move it. The options object takes `{ mode, bounce, friction, mass, rotates: false (stays upright), gravity: false (floats), sensor: true (pickups: reports contact, nothing bumps into it), shape: "circle" }`. Emoji sprites get round bodies.
- **Scene**: `gravity={[0, 9.8]}` (the default; `[0, 0]` floats), `bounds="walls" | "box" | "floor"` (edges nothing passes), `paused`, `speed`. `camera={{ follow: "player", zoom: 1.5 }}` keeps a sprite centered as it moves.
- **Moving things**: physics moves bodies by itself, and `position` only places a sprite (again when the prop changes). Use refs to push: `ref.current.push([vx, vy])` adds velocity (`[0, -600]` jumps), `setVelocity([vx, vy])` steers, and `await getState()` returns `{ position, velocity, rotation }`. The `velocity` prop sets it on render. For smooth scripted motion (enemies patrolling), use `animatedStyle` with `withRepeat(withTiming…)` on `position` and kinematic physics.
- **Input**: `draggable` lets the finger drag a sprite and throw it on release. A sprite's `onTap` fires for that sprite. The scene's `onTap` fires on empty space, and `onTouch({ phase, x, y })` reports every touch (aim, steer, slingshot).
- **Collisions**: `onContact={(other) => …}` on a sprite gives the other body's `name` and the point `x`, `y`. Both need `physics`. Remove a collected item from state and it disappears.
- **Particles**: `<Particles2D preset="sparkles" | "confetti" | "fire" | "smoke" | "snow" | "rain" | "explosion" | "trail" | "bubbles" />`. For a hit effect, render `<Particles2D key={hitCount} preset="explosion" position={…} />` (a new key fires it again).
- **Game loop**: spawn with `setInterval` into state (cap the array: `all.slice(-20)`), score in state, and stop with `paused`. Don't re-render 60 times a second: let physics do the motion. Add sound (`playSound("coin")`, docs "audio") and `haptic()`.
