// 3D: a RealityKit scene described in JSX (react-three-fiber in spirit).
//
//   <Scene3D camera={{ position: [0, 1.2, 3] }} controls="orbit" environment="studio" frame={{ height: 320 }}>
//     <Box size={0.5} position={[0, 0.25, 0]} material={{ color: "orange", roughness: 0.3 }} />
//     <Plane size={[4, 4]} material={{ color: "#ddd" }} physics="static" />
//   </Scene3D>
//
// Meters and degrees; +y is up and the camera looks toward -z. Entities move
// every frame without React renders when an `animatedStyle` worklet returns
// their `position` / `rotation` / `scale` (useAnimatedStyle + withRepeat…).

import type { FC, ReactNode, Ref } from "react";
import type { ColorValue, Fill, Modifiers } from "./components";
import type { HostInstance } from "./renderer";
import type { AnimatedStyle } from "./worklets";

const host = <P,>(tag: string) => tag as unknown as FC<P>;

export type Vec3 = [number, number, number];

/** Physically based: `color`, `metallic` 0–1, `roughness` 0–1, glow (`emissive`), see-through (`opacity`), an image (`texture` URL). */
export type Material3D = {
  color?: ColorValue;
  metallic?: number;
  roughness?: number;
  emissive?: ColorValue;
  emissiveIntensity?: number;
  opacity?: number;
  clearcoat?: number;
  /** An image URL wrapped onto it (its host must be in "network"). */
  texture?: string;
  /** Flat color, no lighting. */
  unlit?: boolean;
};

/** "dynamic" falls and bounces, "static" never moves (floors, walls), "kinematic" moves only when you move it. */
export type Physics3D =
  | "dynamic" | "static" | "kinematic"
  | { mode: "dynamic" | "static" | "kinematic"; mass?: number; friction?: number; restitution?: number; linearDamping?: number; angularDamping?: number;
      /** Reports contacts but blocks nothing. */
      sensor?: boolean };

/** Where an entity is, as `onTap` and `ref.current.getTransform()` report it. */
export type Transform3D = { position: Vec3; rotation: Vec3 };

/** What `onContact` reports: the other entity's `name`, how hard they hit (newton-seconds), where the other one is. */
export type Contact3D = { other?: string; impulse: number; position?: Vec3 };

type Entity3D = {
  /** A name the camera can `follow` and other entities' `onContact` reports. */
  name?: string;
  position?: Vec3;
  /** Degrees around x, y, z. */
  rotation?: Vec3;
  scale?: number | Vec3;
  /** Turns it to face this point. */
  lookAt?: Vec3;
  visible?: boolean;
  physics?: Physics3D;
  /**
   * Bumping into another entity (each collision, once, as it begins). It works
   * without `physics` too: entities you move yourself (`animatedStyle`, a runner's
   * obstacles and pickups) report touching each other. `physics={{ mode: "static",
   * sensor: true }}` lets falling bodies pass through while still reporting them.
   */
  onContact?: (contact: Contact3D) => void;
  /** A tap on it (with where it is now). */
  onTap?: (at: Transform3D) => void;
  /** Dragging on it: the finger's movement in points (`onDragEnd` adds velocityX/Y). */
  onDrag?: (drag: { x: number; y: number }) => void;
  onDragEnd?: (drag: { x: number; y: number; velocityX: number; velocityY: number }) => void;
  /** Per-frame position/rotation/scale/material from shared values (useAnimatedStyle). */
  animatedStyle?: AnimatedStyle;
  /** `applyImpulse([x, y, z])` (a push, for dynamic physics), `setVelocity([x, y, z])` and `getTransform()`. */
  ref?: Ref<HostInstance>;
};

type Mesh3D = Entity3D & { material?: Material3D };

/**
 * A 3D scene (RealityKit). Give it a size (`frame` or `aspectRatio`). Children:
 * Box, Sphere, Plane, Cylinder, Cone, Text3D, Model, Group, Light, Particles.
 */
export const Scene3D = host<
  Omit<Modifiers, "background"> & {
    children?: ReactNode;
    /**
     * Where the camera is and what it looks at (default from [0, 1, 3] at the
     * origin); `fov` in degrees. A new value moves it. `follow` an entity's
     * `name` to chase it from `offset` (default [0, 2, 5]) looking at it plus
     * `lookAhead`, with `lag` seconds of smoothing (default 0.12; 0 is rigid).
     */
    camera?: { position?: Vec3; target?: Vec3; fov?: number; follow?: string; offset?: Vec3; lookAhead?: Vec3; lag?: number };
    /** Camera shake: a new value shakes it (`shake={hits}`), or `{ trigger, amount: 0.08, duration: 0.3 }` (meters, seconds). */
    shake?: number | string | { trigger: number | string; amount?: number; duration?: number };
    /** "orbit" (drag to circle, pinch to zoom; the default), "turntable" (drag spins the scene), "none". */
    controls?: "orbit" | "turntable" | "none";
    /** Spins the scene this many degrees per second (a product turntable). */
    autoRotate?: number;
    /** The light and reflections: "studio" (default), "day", "sunset", "dawn", "night", "none". */
    environment?: "studio" | "day" | "sunset" | "dawn" | "night" | "none";
    /** "environment" shows the environment's light as the sky; a color or gradient fills behind the scene. */
    background?: Fill | "environment";
    /** Meters per second²; default [0, -9.8, 0]. */
    gravity?: Vec3;
    /** Augmented reality: the camera feed, with the scene on the first flat surface found ("camera" permission; a real phone). */
    ar?: boolean;
  }
>("Scene3D");

/** A box: `size` (one number for a cube, or [width, height, depth]), `cornerRadius`. */
export const Box = host<Mesh3D & { size?: number | Vec3; cornerRadius?: number }>("Box");
/** A ball: `radius`. */
export const Sphere = host<Mesh3D & { radius?: number }>("Sphere");
/** A flat, horizontal rectangle (a floor, a table): `size` [width, depth] or one number. */
export const Plane = host<Mesh3D & { size?: number | [number, number]; cornerRadius?: number }>("Plane");
export const Cylinder = host<Mesh3D & { height?: number; radius?: number }>("Cylinder");
export const Cone = host<Mesh3D & { height?: number; radius?: number }>("Cone");
/** Extruded 3D text, centered on its position: `size` (letter height, meters), `depth`, `weight`. */
export const Text3D = host<Mesh3D & { text: string; size?: number; depth?: number; weight?: "light" | "regular" | "medium" | "semibold" | "bold" | "heavy" }>("Text3D");
/**
 * A USDZ model from a URL (its host must be in "network"). `fit`: scale it so
 * its largest side is this many meters, centered. `onError` if it can't load.
 */
export const Model = host<Entity3D & { src: string; fit?: number; onError?: (message: string) => void }>("Model");
/** Moves, turns and scales its children together. */
export const Group = host<Entity3D & { children?: ReactNode }>("Group");
/**
 * A light. "directional" (sunlight; aims at the origin from `position` unless
 * rotated), "point" (a bulb, `range` m), "spot" (`angle`°). `intensity` in lux / lumens.
 */
export const Light = host<Entity3D & { type?: "directional" | "point" | "spot"; color?: ColorValue; intensity?: number; castsShadow?: boolean; range?: number; angle?: number }>("Light");
/**
 * Particles: `preset` "confetti", "sparkles", "fire", "fireworks", "snow",
 * "rain", "sparks", "impact"; `color` or two `colors` to pick between;
 * `birthRate`, `size`, `speed`, `lifeSpan`, `spread` (emitter size [x, y, z]);
 * `emitting={false}` pauses; `burst={n}` fires n at once each time it changes, or
 * `count` each time when given (`burst={hits} count={40}`: bump a counter).
 */
export const Particles = host<
  Entity3D & {
    preset?: "confetti" | "sparkles" | "fire" | "fireworks" | "snow" | "rain" | "sparks" | "impact";
    color?: ColorValue;
    colors?: [ColorValue, ColorValue];
    birthRate?: number;
    size?: number;
    speed?: number;
    lifeSpan?: number;
    spread?: Vec3;
    emitting?: boolean;
    burst?: number;
    /** Particles per burst; `burst` is then just a counter. */
    count?: number;
  }
>("Particles");
