// 2D games and toys: a SpriteKit scene described in JSX.
//
//   <Scene2D bounds="walls" gravity={[0, 9.8]} frame={{ height: 500 }} background="#0f172a">
//     <Sprite emoji="🐸" size={48} position={[100, 80]} physics="dynamic" draggable />
//     <Shape2D shape="rect" size={[300, 20]} position={[160, 400]} color="#22c55e" physics="static" />
//   </Scene2D>
//
// Points from the scene's top-left, y going down (like the rest of the UI);
// rotation in degrees clockwise. Physics moves bodies between renders: a
// body's `position` places it (again whenever the prop changes).

import type { FC, ReactNode, Ref } from "react";
import type { ColorValue, Modifiers, PixelArt } from "./components";
import type { HostInstance } from "./renderer";
import type { AnimatedStyle } from "./worklets";

const host = <P,>(tag: string) => tag as unknown as FC<P>;

export type Vec2 = [number, number];

/**
 * "dynamic" falls, bounces and gets pushed; "static" never moves (ground,
 * walls); "kinematic" moves only when you move it. Options: `bounce` 0…1,
 * `friction`, `mass`, `rotates` (false keeps it upright: a player),
 * `gravity` (false floats), `sensor` (reports `onContact` but nothing
 * collides with it: coins, goals), `shape` "circle" | "rect" | "polygon".
 */
export type Physics2D =
  | "dynamic" | "static" | "kinematic"
  | {
      mode?: "dynamic" | "static" | "kinematic";
      bounce?: number;
      friction?: number;
      mass?: number;
      rotates?: boolean;
      gravity?: boolean;
      sensor?: boolean;
      shape?: "circle" | "rect" | "polygon";
      linearDamping?: number;
      angularDamping?: number;
    };

/** What `onContact` gets: the other body's `name` and where they touched. */
export type Contact2D = { name: string | null; x: number; y: number; impulse: number };

type Sprite2DBase = {
  /** Find it again: `camera={{ follow: "player" }}`, and `onContact`'s `other.name`. */
  name?: string;
  position?: Vec2;
  /** Degrees, clockwise. */
  rotation?: number;
  scale?: number;
  opacity?: number;
  /** Higher draws on top. */
  zIndex?: number;
  visible?: boolean;
  physics?: Physics2D;
  /** Sets its velocity (points/second, y down) whenever this changes. */
  velocity?: Vec2;
  /** The finger can drag it, and throws it on release (with dynamic physics). */
  draggable?: boolean;
  onTap?: (at: { x: number; y: number }) => void;
  onDragEnd?: (at: { x: number; y: number }) => void;
  /** It touched another body (both need `physics`). */
  onContact?: (other: Contact2D) => void;
  /** Per-frame position/rotation/scale/opacity from shared values. */
  animatedStyle?: AnimatedStyle;
  /** `push([vx, vy])`, `setVelocity([vx, vy])`, `getState()`. */
  ref?: Ref<HostInstance>;
};

/**
 * A 2D scene (SpriteKit) for games. Give it a size (`frame`). Children:
 * Sprite, Shape2D, Label2D, Particles2D, Group2D.
 */
export const Scene2D = host<
  Modifiers & {
    children?: ReactNode;
    /** [x, y] with y down; default [0, 9.8] (normal gravity). [0, 0] floats. */
    gravity?: Vec2;
    /** Edges bodies can't pass: "walls" (all four sides), "box" (floor and sides), "floor", "none" (default). */
    bounds?: "walls" | "box" | "floor" | "none";
    /** `follow` a sprite by name (side-scrollers), or a fixed `position` (the center); `zoom` 2 is closer. */
    camera?: { follow?: string; position?: Vec2; zoom?: number };
    /** Freezes everything (a pause menu). */
    paused?: boolean;
    /** Physics speed (0.5 is slow motion). */
    speed?: number;
    /** Points per art pixel for `art` sprites and tilemaps without a `size` (default 3). */
    pixelScale?: number;
    /**
     * Screen shake: a new value shakes the camera (`shake={hits}`), or
     * `{ trigger, amount: 8, duration: 0.3 }` (points, seconds).
     */
    shake?: number | string | { trigger: number | string; amount?: number; duration?: number };
    /** Hit-stop: a new value freezes physics for a beat (`{ trigger, duration: 0.07 }`), so a big hit lands. */
    hitStop?: number | string | { trigger: number | string; duration?: number };
    /**
     * A shader over the whole scene: "crt" (curved glass, scanlines, color
     * fringes), "scanlines", "pixelate" (`size` points per pixel), "dither"
     * (`levels`, `size`), or `{ type, …numbers }` with the same options as the `effect` of that name.
     */
    post?: "crt" | "scanlines" | "pixelate" | "dither" | {
      type: "crt" | "scanlines" | "pixelate" | "dither";
      curvature?: number; scanlines?: number; spacing?: number; vignette?: number; aberration?: number; intensity?: number; size?: number; levels?: number;
    };
    /** A tap on empty space (sprites with their own onTap get theirs). */
    onTap?: (at: { x: number; y: number }) => void;
    /** Every touch: "began", "moved", "ended" at a point in the scene (aiming, steering, drawing). */
    onTouch?: (touch: { phase: "began" | "moved" | "ended"; x: number; y: number }) => void;
  }
>("Scene2D");

/**
 * A picture: an `emoji` ("🐸", the easiest art), an SF Symbol
 * (`systemImage` + `color`) or an `image` URL (its host in "network").
 * `size` is one number or [width, height] (default 40).
 */
export const Sprite = host<Sprite2DBase & {
  emoji?: string; systemImage?: string; image?: string; color?: ColorValue; size?: number | Vec2;
  /**
   * Pixel art (rows of characters and a palette, see `PixelArt`), drawn
   * sharp at the scene's `pixelScale` unless `size` is set. With `frames`,
   * `frame` shows one, or `fps` loops them (in `frameOrder`, e.g. [0, 1, 2, 1]).
   */
  art?: PixelArt;
  frame?: number;
  fps?: number;
  /** The order frames play in with `fps` (default all of them). */
  frameOrder?: number[];
  /** Mirrored left-right (facing the other way). */
  flipX?: boolean;
  /**
   * A character moved by the game input (`<VirtualPad>`, arrow keys / WASD,
   * game controllers) every frame, with no React renders:
   * - "platformer": runs left/right, A jumps (with coyote time, a jump buffer and short hops when A is let go early).
   * - "topdown": moves in 8 directions, no gravity.
   * Options: `speed` (points/s), `jump` (points/s up), `acceleration`, `airControl` 0…1,
   * `jumpSound` (a sound name, null for none), `flip` (faces where it moves; default true),
   * `enabled`, and `animations` ({ idle, run, jump, fall }: frame lists of its `art`).
   * It gets an upright dynamic body unless `physics` says otherwise.
   */
  control?: "platformer" | "topdown" | {
    mode?: "platformer" | "topdown"; speed?: number; jump?: number; acceleration?: number; airControl?: number; maxFall?: number;
    coyoteTime?: number; jumpBuffer?: number; jumpSound?: string | null; flip?: boolean; enabled?: boolean; fps?: number;
    animations?: Partial<Record<"idle" | "run" | "jump" | "fall", number[]>>;
  };
}>("Sprite");

/**
 * A shape: "rect" (`size` [w, h], `cornerRadius`), "circle" (`size` or
 * `radius`), "capsule", or "polygon" (`points` around its center). `color`
 * fills, `stroke` + `strokeWidth` outline. Its physics body matches it.
 */
export const Shape2D = host<
  Sprite2DBase & {
    shape?: "rect" | "circle" | "capsule" | "polygon";
    size?: number | Vec2;
    radius?: number;
    cornerRadius?: number;
    points?: Vec2[];
    color?: ColorValue;
    stroke?: ColorValue;
    strokeWidth?: number;
  }
>("Shape2D");

/** Text in the scene (a score over the action), centered on its position. */
export const Label2D = host<Sprite2DBase & {
  text: string; fontSize?: number; color?: ColorValue; fontWeight?: "regular" | "bold" | "heavy";
  /** "pixel": the built-in pixel font (`fontSize` 8, 16, 24… stay sharp), with an optional `shadow` color. */
  font?: "system" | "pixel"; shadow?: ColorValue | boolean;
}>("Label2D");

/**
 * Particles: `preset` "sparkles", "confetti", "fire", "smoke", "snow",
 * "rain", "explosion", "trail", "bubbles"; `color` or `colors`;
 * `birthRate`, `size`, `speed`, `lifeSpan`, `spread` [w, h];
 * `emitting={false}` pauses; `burst={n}` fires n at once each time it changes, or `count`
 * each time when given (`burst={hits} count={30}`: bump a counter)
 * (put it where the hit was). "explosion" fires once when it appears: render it with a
 * new `key` per hit. Particles stay in the world as it moves (trails).
 */
export const Particles2D = host<
  Sprite2DBase & {
    preset?: "sparkles" | "confetti" | "fire" | "smoke" | "snow" | "rain" | "explosion" | "trail" | "bubbles";
    color?: ColorValue;
    colors?: ColorValue[];
    birthRate?: number;
    size?: number;
    speed?: number;
    lifeSpan?: number;
    spread?: Vec2;
    emitting?: boolean;
    burst?: number;
    /** Particles per burst; `burst` is then just a counter. */
    count?: number;
    /** Hard square particles (8-bit sparks and debris) instead of soft dots. */
    pixel?: boolean;
  }
>("Particles2D");

/**
 * A level made of tiles: `tiles` rows of characters, `legend` mapping each to
 * a color or `{ art, color, solid, sensor, name, bounce, friction }`. Solid
 * tiles are walls and floors for physics (and controllers); sensor tiles
 * (spikes, water, a goal) report `onContact` with their `name`. Its
 * `position` is its top-left corner. `tileSize` in points (default: the art's
 * width × the scene's `pixelScale`).
 */
export const TileMap2D = host<{
  tiles: string[];
  legend: Record<string, ColorValue | { art?: PixelArt; color?: ColorValue; solid?: boolean; sensor?: boolean; name?: string; bounce?: number; friction?: number }>;
  tileSize?: number;
  position?: Vec2;
  zIndex?: number;
  opacity?: number;
  visible?: boolean;
  name?: string;
}>("TileMap2D");

/** Moves, turns and scales its children together. */
export const Group2D = host<Sprite2DBase & { children?: ReactNode }>("Group2D");
