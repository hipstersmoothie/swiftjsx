# 2D games: Scene2D

`<Scene2D>` is a game world (SpriteKit) with sprites, physics, collisions, a camera and particles. Use it for arcade games, platformers, pinball, falling-block and catch games, and physics toys. Emoji make quick art with no files; pixel art (`art`, below and docs "pixel") gives a game its own look. (`<Canvas>` with an `update` loop suits shooters and vector games where you own every pixel, docs "canvas"; `<Scene3D>` is for 3D.)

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
- **Pixel art**: `<Sprite art={{ palette: "arcade", frames: [[…rows], […]] }} fps={8} />` draws sharp pixel sprites (each character a palette color, "." clear) at the scene's `pixelScale` (3 points per pixel by default), animating through `frames` (`frame` picks one, `frameOrder` sets the order, `flipX` mirrors). `<Label2D font="pixel" shadow>` uses the built-in pixel font; `<Particles2D pixel>` makes square sparks. Docs "pixel" has palettes and drawing tips.
- **Levels**: `<TileMap2D tiles={["....", "#..#", "####"]} legend={{ "#": { art: brick, solid: true }, "^": { color: "red", sensor: true, name: "spikes" } }} position={[0, 200]} />` draws a tile level as one texture and makes solid runs into walls and floors (a sprite's `onContact` gets `name` "spikes"). Its `position` is its top-left. With `camera={{ follow: "hero" }}` a level wider than the screen scrolls.
- **Characters you steer**: `control="platformer"` on a sprite runs left/right and jumps from the game input (the on-screen `<VirtualPad>`, arrow keys/WASD + space, game controllers), with coyote time, a jump buffer and short hops; `control="topdown"` moves in 8 directions. Options: `{ mode, speed, jump, acceleration, airControl, jumpSound, animations: { idle, run, jump, fall } }` (frame lists of its `art`). It needs no React renders. Put `<VirtualPad layout="dpad" buttons={["a"]} look="pixel" />` under or over the scene.
- **Game input**: `const pad = useGamepad({ onPress: (button) => … })` is a shared value read every frame: `pad.value.x`/`y` (-1…1), `a`, `b`, `start`, and `aimX`/`aimY`/`aiming` from a twin-stick's right stick. It merges `<VirtualPad layout="dpad" | "joystick" | "twinstick" | "buttons" buttons={["a", "b"]} labels={{ a: "JUMP" }} look="glass" | "pixel" | "neon" />` (put it over the bottom of the game), the keyboard (arrows/WASD, space/Z = A, X = B, return = start) and game controllers. `onPress` is for menus.
- **Juice**: `shake={hits}` shakes the camera whenever the value changes (`{ trigger, amount, duration }` for more), `hitStop={kills}` freezes physics for a beat so a hit lands, `post="crt" | "scanlines" | "pixelate" | "dither"` puts a shader over the whole scene. Particles on every hit, a sound on every action (docs "audio": 8-bit effects and songs), `haptic()` on impacts.
- **Full screen**: a game that should fill the whole phone sets `full_screen` with set_manifest; one that goes full screen only while playing calls `setFullScreen(true)` from `useFullScreen()` when a round starts (docs "layout").
- **Game loop**: let physics and `control` do the motion. For logic every frame without React (enemy AI, timers), use `useFrameCallback((f) => { … f.dt … })` writing shared values that sprites read through `animatedStyle`. Spawning into React state is fine for a few things a second (cap the array: `all.slice(-20)`); stop with `paused`. Never re-render 60 times a second.

## Making a game feel good

Players judge a game in seconds. Every game should have:
- A title screen with the name drawn in style, "Play", the best score (`usePersistentState("best", 0)`), and ideally an attract mode: the game playing itself behind it.
- An art direction: one palette (4–16 colors), one font style, a background that isn't flat (a gradient, a grid, parallax layers).
- Feedback on every action: a sound, particles, a flash or squash, a pop-up for points (`Label2D` that floats up), screen shake on big hits, haptics.
- Ramping difficulty, a run that lasts a minute or three, and a game over that shows the score, the best, and a quick retry.
- Controls that suit a phone: one-thumb taps or a `<VirtualPad>` (it also wires the keyboard and controllers), never tiny targets.
