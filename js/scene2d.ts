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
import type { ColorValue, Modifiers } from "./components";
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
export const Sprite = host<Sprite2DBase & { emoji?: string; systemImage?: string; image?: string; color?: ColorValue; size?: number | Vec2 }>("Sprite");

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
export const Label2D = host<Sprite2DBase & { text: string; fontSize?: number; color?: ColorValue; fontWeight?: "regular" | "bold" | "heavy" }>("Label2D");

/**
 * Particles: `preset` "sparkles", "confetti", "fire", "smoke", "snow",
 * "rain", "explosion", "trail", "bubbles"; `color` or `colors`;
 * `birthRate`, `size`, `speed`, `lifeSpan`, `spread` [w, h];
 * `emitting={false}` pauses; `burst={n}` fires n at once each time it changes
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
  }
>("Particles2D");

/** Moves, turns and scales its children together. */
export const Group2D = host<Sprite2DBase & { children?: ReactNode }>("Group2D");
