// The phone's own things: photos, the camera, contacts, the calendar and
// Health. The system pickers need no permission (the person picks exactly
// what the app gets): pickPhotos, pickContact, addEvent. Reading everything
// or writing needs a permission in manifest.json ("permissions"), which the
// person grants when installing: "camera", "photos" (saving), "contacts"
// (all of them), "calendar" (reading events), "health".
//
// Pictures come back as JPEG `data:` URLs, which <Image src> shows. They're
// big strings: keep a few in state, not hundreds in storage.

import { nativeCall } from "./renderer";

/** A picture: a JPEG `data:` URL and its size in pixels. */
export type Photo = { uri: string; width: number; height: number };

/** Lets the person pick photos from their library (no permission needed). Empty when they cancel. */
export function pickPhotos(options: { limit?: number; maxSize?: number } = {}): Promise<Photo[]> {
  return nativeCall("pickPhotos", { limit: options.limit ?? 1, maxSize: options.maxSize ?? 1600 }) as Promise<Photo[]>;
}

/** One photo from the library, or null if the person cancelled. */
export async function pickPhoto(options: { maxSize?: number } = {}): Promise<Photo | null> {
  return (await pickPhotos({ ...options, limit: 1 }))[0] ?? null;
}

/** Opens the camera to take one photo ("camera" permission); null if cancelled. Fails where there's no camera (the simulator). */
export function takePhoto(options: { maxSize?: number; facing?: "back" | "front" } = {}): Promise<Photo | null> {
  return nativeCall("takePhoto", options) as Promise<Photo | null>;
}

/** Saves an image (a `data:` URL, or a URL from a host in "network") to the photo library ("photos" permission). */
export async function savePhoto(uri: string): Promise<boolean> {
  return (await nativeCall("savePhoto", { uri })) === true;
}

export type Contact = {
  id: string;
  name: string;
  givenName: string;
  familyName: string;
  organization?: string;
  phones: { label: string; number: string }[];
  emails: { label: string; address: string }[];
  birthday?: { month: number; day: number; year: number | null };
};

/** Lets the person pick one contact (no permission needed); null if they cancel. */
export function pickContact(): Promise<Contact | null> {
  return nativeCall("pickContact", {}) as Promise<Contact | null>;
}

/** Reads contacts, optionally matching a name ("contacts" permission). */
export function getContacts(options: { name?: string; limit?: number } = {}): Promise<Contact[]> {
  return nativeCall("getContacts", options) as Promise<Contact[]>;
}

export type CalendarEvent = {
  id: string;
  title: string;
  start: string;
  end: string;
  allDay: boolean;
  calendar: string;
  color?: string;
  location?: string;
  notes?: string;
};

type DateLike = Date | string | number;
const iso = (d: DateLike | undefined) => (d === undefined ? undefined : new Date(d).toISOString());

/**
 * Opens the system's "New Event" sheet filled in with this; the person saves
 * or cancels (no permission needed).
 */
export async function addEvent(event: {
  title: string;
  start: DateLike;
  end?: DateLike;
  allDay?: boolean;
  location?: string;
  notes?: string;
  url?: string;
}): Promise<"saved" | "cancelled"> {
  return (await nativeCall("addEvent", { ...event, start: iso(event.start), end: iso(event.end) })) as "saved" | "cancelled";
}

/** Events between `start` and `end`, from every calendar ("calendar" permission). */
export function getEvents(range: { start: DateLike; end: DateLike; limit?: number }): Promise<CalendarEvent[]> {
  return nativeCall("getEvents", { ...range, start: iso(range.start), end: iso(range.end) }) as Promise<CalendarEvent[]>;
}

/**
 * Health types. Amounts (steps, activeEnergy kcal, distance m, flights, water
 * mL) have totals; measurements (heartRate and restingHeartRate per minute,
 * bodyMass kg) have averages; sleep, workouts and mindful are sessions.
 */
export type HealthType =
  | "steps" | "activeEnergy" | "distance" | "flights" | "water"
  | "heartRate" | "restingHeartRate" | "bodyMass"
  | "sleep" | "workouts" | "mindful";

export type HealthSample = { start: string; end: string; value?: number; stage?: "inBed" | "awake" | "core" | "deep" | "rem" | "asleep" };
export type Workout = { start: string; end: string; activity: string; minutes: number; energy?: number; distance?: number };

type Range = { start?: DateLike; end?: DateLike };
const range = (r: Range = {}) => ({ start: iso(r.start), end: iso(r.end) });

/**
 * Health data ("health" permission). The first call asks the person which
 * types to share; Health never says whether they said no to reading (you
 * just get nothing), so show an empty state that says where to turn it on
 * (Settings › Health › Data Access).
 */
export const health = {
  /** The total (amounts) or average (measurements) over a range (default: today so far). */
  total: (type: HealthType, r?: Range) => nativeCall("healthTotal", { type, ...range(r) }) as Promise<number>,
  /** One value per day ("YYYY-MM-DD"), for charts. */
  daily: (type: HealthType, r?: Range) => nativeCall("healthDaily", { type, ...range(r) }) as Promise<{ date: string; value: number }[]>,
  /** The samples themselves, newest first: values, sleep stages, mindful minutes. */
  samples: (type: Exclude<HealthType, "workouts">, r?: Range & { limit?: number }) =>
    nativeCall("healthSamples", { type, ...range(r), limit: r?.limit }) as Promise<HealthSample[]>,
  /** Workouts, newest first. */
  workouts: (r?: Range & { limit?: number }) => nativeCall("healthSamples", { type: "workouts", ...range(r), limit: r?.limit }) as Promise<Workout[]>,
  /** Saves water (mL), bodyMass (kg) or mindful (minutes, ending now). */
  save: async (type: "water" | "bodyMass" | "mindful", value: number, at?: { start?: DateLike; end?: DateLike }) =>
    (await nativeCall("healthSave", { type, value, ...range(at) })) === true,
};
