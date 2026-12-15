// Device motion for worklets, and Core Haptics patterns.
//
//   const motion = useDeviceMotion();
//   const card = useAnimatedStyle(() => ({
//     rotateY: motion.value.tilt.x * 15,
//     rotateX: -motion.value.tilt.y * 15,
//   }));
//   <VStack animatedStyle={card}>…</VStack>

import { useEffect } from "react";
import { nativeCall } from "./renderer";
import { useSharedValue, type SharedValue } from "./worklets";

export type Vector3 = { x: number; y: number; z: number };

export type DeviceMotion = {
  /** -1…1 from how the phone was held when motion started (a quarter turn is 1): x tilts right, y tilts the top away. For parallax. */
  tilt: { x: number; y: number };
  /** Attitude in radians (absolute). */
  roll: number;
  pitch: number;
  yaw: number;
  /** Gravity in g, in the phone's frame: { 0, -1, 0 } held upright. */
  gravity: Vector3;
  /** Acceleration the user gives the phone, without gravity, in g (shakes). */
  acceleration: Vector3;
};

const rest: DeviceMotion = {
  tilt: { x: 0, y: 0 }, roll: 0, pitch: 0, yaw: 0,
  gravity: { x: 0, y: -1, z: 0 }, acceleration: { x: 0, y: 0, z: 0 },
};

/**
 * The phone's motion as a shared value, written on the main thread every
 * frame (worklets and animated styles read `motion.value` in the same frame;
 * the JS thread sees it about 10 times a second). No permission needed.
 * Without a motion sensor (the simulator) it stays at rest.
 * `interval`: seconds between readings (default 1/60).
 */
export function useDeviceMotion(options: { interval?: number } = {}): SharedValue<DeviceMotion> {
  const motion = useSharedValue<DeviceMotion>(rest);
  const interval = options.interval ?? 1 / 60;
  useEffect(() => {
    void nativeCall("motionStart", { id: motion.__shared, interval });
    return () => void nativeCall("motionStop", { id: motion.__shared });
  }, [motion, interval]);
  return motion;
}

export type HapticEvent = {
  /** Seconds from the start. */
  time: number;
  /** "tap" (default): a short click. "buzz": held for `duration`. */
  type?: "tap" | "buzz";
  /** Seconds, for a buzz (default 0.3). */
  duration?: number;
  /** 0…1 (default 0.7). */
  intensity?: number;
  /** 0…1: soft thud to crisp click (default 0.5). */
  sharpness?: number;
};

export type HapticPreset = "heartbeat" | "drumroll" | "rumble" | "dice" | "levelUp" | "sparkle";

/**
 * Plays a Core Haptics pattern (iOS; a no-op without a haptic engine): a
 * preset, or up to 200 events within 30 seconds. For one-off taps use `haptic()`.
 */
export function playHaptics(pattern: HapticPreset | HapticEvent[]): Promise<void> {
  return nativeCall("playHaptics", { pattern }) as Promise<void>;
}
