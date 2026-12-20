// A gadget's data, kept by the host: on the phone first (works offline and
// signed out), synced to a space in the user's atproto account (PDS) when
// they're signed in, and shared with a group when the gadget is shared with
// its data. Record types come from manifest.json ("data", "lexicons"); the
// host generates gadget-data.d.ts from them, which types everything here.

import { useEffect, useState, useSyncExternalStore } from "react";
import { listen } from "./services";

/**
 * A gadget's own record types, by name (`useCollection("todo")`), plus the
 * existing lexicons it writes. Filled in by the generated gadget-data.d.ts.
 */
// eslint-disable-next-line @typescript-eslint/no-empty-interface
export interface GadgetData {}
/** Lexicons the gadget may read public records of (manifest.json "lexicons"). */
// eslint-disable-next-line @typescript-eslint/no-empty-interface
export interface PublicRecords {}
/** Lexicons the gadget may publish to the user's public repo ("publish"). */
// eslint-disable-next-line @typescript-eslint/no-empty-interface
export interface PublishRecords {}

/** A blob in a record (an image, say). */
export type BlobRef = { $type: "blob"; ref: { $link: string }; mimeType: string; size: number };

/** One item of a collection. */
export type Item<T> = {
  /** Its id (a record key): stable, sortable by when it was made. */
  id: string;
  value: T;
  /** Whether this phone's user wrote the current version. */
  mine: boolean;
  /** The DID of whoever wrote the current version (null: this phone's user). */
  author: string | null;
  /** When it was last changed (ISO 8601). */
  updatedAt: string;
};

export type Collection<T> = {
  /** Every item, oldest first. */
  items: Item<T>[];
  get(id: string): Item<T> | undefined;
  /** Adds an item; returns its new id. Throws if `value` doesn't match the record type. */
  add(value: T): string;
  /** Creates or replaces the item `id` (a fixed id works for one-of-a-kind records: "settings"). */
  put(id: string, value: T): void;
  /** Changes some fields of an item (or all of them, from the current value). */
  update(id: string, change: Partial<T> | ((value: T) => T)): void;
  remove(id: string): void;
};

declare const __host: { call(name: string, json: string): string } | undefined;

/** @internal Calls the gadg.at host synchronously. */
export function host(name: string, args: unknown): any {
  if (typeof __host === "undefined") {
    throw new Error("Gadget data (useCollection) only works in a gadget run by the gadg.at host.");
  }
  const reply = JSON.parse(__host.call(name, JSON.stringify(args ?? {})));
  if ("error" in reply) throw new Error(reply.error);
  return reply.ok;
}

// Network calls answer later, through a "hostResult" event.
let nextCallback = 1;
const pendingCalls = new Map<number, { resolve: (v: any) => void; reject: (e: Error) => void }>();
let listeningForResults = false;
/** @internal Calls the gadg.at host; it answers later. */
export function hostAsync(name: string, args: Record<string, unknown>): Promise<any> {
  if (!listeningForResults) {
    listeningForResults = true;
    listen("hostResult", (payload: { callback: number; ok?: unknown; error?: string }) => {
      const call = pendingCalls.get(payload.callback);
      if (!call) return;
      pendingCalls.delete(payload.callback);
      if (payload.error !== undefined) call.reject(new Error(payload.error));
      else call.resolve(payload.ok);
    });
  }
  return new Promise((resolve, reject) => {
    const callback = nextCallback++;
    pendingCalls.set(callback, { resolve, reject });
    try {
      host(name, { ...args, callback });
    } catch (error) {
      pendingCalls.delete(callback);
      reject(error as Error);
    }
  });
}

// MARK: Collections

type Entry = {
  items: Item<any>[];
  listeners: Set<() => void>;
  collection: Collection<any>;
  /** What `useCollection` hands out for `items` as they are now (see `view`). */
  view?: { items: Item<any>[]; collection: Collection<any> };
};
const entries = new Map<string, Entry>();
let listeningForData = false;

function entry(name: string): Entry {
  let found = entries.get(name);
  if (found) return found;
  if (!listeningForData) {
    listeningForData = true;
    listen("data", (payload: { collection: string }) => {
      const changed = entries.get(payload.collection);
      if (!changed) return;
      changed.items = host("data.list", { collection: payload.collection });
      changed.listeners.forEach((l) => l());
    });
  }
  const made: Entry = {
    items: host("data.list", { collection: name }),
    listeners: new Set(),
    collection: undefined as unknown as Collection<any>,
  };
  const refresh = () => {
    made.items = host("data.list", { collection: name });
    made.listeners.forEach((l) => l());
  };
  made.collection = {
    get items() {
      return made.items;
    },
    get: (id) => made.items.find((item) => item.id === id),
    add(value) {
      const item = host("data.put", { collection: name, value });
      refresh();
      return item.id;
    },
    put(id, value) {
      host("data.put", { collection: name, id, value });
      refresh();
    },
    update(id, change) {
      const current = made.items.find((item) => item.id === id);
      if (!current) throw new Error(`No ${name} with id "${id}".`);
      const value = typeof change === "function" ? change(current.value) : { ...current.value, ...change };
      host("data.put", { collection: name, id, value });
      refresh();
    },
    remove(id) {
      host("data.remove", { collection: name, id });
      refresh();
    },
  };
  entries.set(name, made);
  return made;
}

/**
 * The gadget's records of one type, live: re-renders when they change (here,
 * in another of the gadget's views, or synced from another device or a
 * group member). `name` is a type from manifest.json's "data" ("todo") or a
 * lexicon it may write ("community.lexicon.calendar.event").
 *
 * ```tsx
 * const todos = useCollection("todo");
 * todos.add({ title: "Milk", done: false, createdAt: new Date().toISOString() });
 * todos.items.map((t) => <Text key={t.id}>{t.value.title}</Text>);
 * ```
 */
export function useCollection<K extends keyof GadgetData & string>(name: K): Collection<GadgetData[K]> {
  const e = entry(name);
  const items = useSyncExternalStore(
    (listener) => {
      e.listeners.add(listener);
      return () => e.listeners.delete(listener);
    },
    () => e.items,
  );
  return view(e, items);
}

/**
 * The collection as of `items`: a new object whenever they change. The React
 * Compiler memoizes `todos.get(id)` on `todos`, so handing out the same object
 * every render would keep a component showing the first copy it read.
 */
function view(e: Entry, items: Item<any>[]): Collection<any> {
  if (e.view?.items === items) return e.view.collection;
  const { add, put, update, remove } = e.collection;
  const collection: Collection<any> = {
    items,
    get: (id) => items.find((item) => item.id === id),
    add,
    put,
    update,
    remove,
  };
  e.view = { items, collection };
  return collection;
}

/** The same collection outside components (widgets, Shortcuts actions, event handlers). */
export function collection<K extends keyof GadgetData & string>(name: K): Collection<GadgetData[K]> {
  return entry(name).collection;
}

// MARK: Sync status and account

export type SyncStatus = {
  /** "local": not signed in (data stays on this phone); "pending"/"syncing"/"synced"; "error". */
  state: "local" | "pending" | "syncing" | "synced" | "error";
  /** The signed-in atproto account, or null. */
  account: { did: string; handle: string | null } | null;
  /** Whether the data is shared with a group (every member sees and edits it). */
  shared: boolean;
  lastSync: string | null;
  error?: string;
};

let status: SyncStatus | undefined;
const statusListeners = new Set<() => void>();
let listeningForStatus = false;

function currentStatus(): SyncStatus {
  if (!listeningForStatus) {
    listeningForStatus = true;
    listen("dataStatus", (payload: SyncStatus) => {
      status = payload;
      statusListeners.forEach((l) => l());
    });
  }
  if (!status) status = host("data.status", {});
  return status!;
}

/** Whether the gadget's data is synced, who's signed in, and whether it's shared. */
export function useSyncStatus(): SyncStatus {
  return useSyncExternalStore(
    (listener) => {
      statusListeners.add(listener);
      return () => statusListeners.delete(listener);
    },
    currentStatus,
  );
}

/** Asks the host to sync now (pull-to-refresh). It also syncs by itself. */
export function syncNow(): void {
  host("data.sync", {});
}

// MARK: The group (atmosphere groups)

/** Someone in the gadget's group. */
export type GroupMember = {
  did: string;
  /** Their handle ("alice.bsky.social"), once the host has looked it up. */
  handle: string | null;
  /** Their display name, when known; else show the handle. */
  name: string | null;
  /**
   * Their profile picture, small and square, as a `data:` URL (no network or
   * manifest host needed), or null. For `<Avatar src={m.avatar} name={…} />`.
   */
  avatar: string | null;
  /** An admin of the group. */
  isAdmin: boolean;
  /** This phone's user. */
  isMe: boolean;
};

/** The atmosphere group a gadget was made for or shared in (a book club, a team, a family). */
export type GroupInfo = {
  did: string;
  handle: string | null;
  /** The group's name ("Tuesday Night Book Club"). */
  name: string;
  description: string | null;
  /** What it's about ("books", "sci-fi"). */
  topics: string[];
  /** Everyone in it, admins first. */
  members: GroupMember[];
  /** This phone's user's DID (null when signed out). */
  me: string | null;
};

let group: GroupInfo | null | undefined;
const groupListeners = new Set<() => void>();
let listeningForGroup = false;

function currentGroup(): GroupInfo | null {
  if (typeof __host === "undefined") return null;
  if (!listeningForGroup) {
    listeningForGroup = true;
    listen("group", (payload: GroupInfo | null) => {
      group = payload;
      groupListeners.forEach((l) => l());
    });
  }
  if (group === undefined) group = host("group.get", {});
  return group ?? null;
}

/**
 * The atmosphere group the gadget is for, live: its name, topics and members,
 * and which member is this phone's user. null when the gadget isn't in a group
 * (made for yourself, or shared with people one by one), so handle that.
 * Members match the `author` of collection items (both are DIDs).
 *
 * ```tsx
 * const group = useGroup();
 * if (!group) return <Text>Publish this to a group to see who's in it.</Text>;
 * const picker = group.members[weekNumber % group.members.length];
 * <Text>{picker.isMe ? "Your pick this week!" : `${picker.name ?? "@" + picker.handle} picks this week`}</Text>
 * ```
 */
export function useGroup(): GroupInfo | null {
  return useSyncExternalStore(
    (listener) => {
      groupListeners.add(listener);
      return () => groupListeners.delete(listener);
    },
    currentGroup,
  );
}

/** The group outside components (widgets, Shortcuts actions, event handlers). */
export function getGroup(): GroupInfo | null {
  return currentGroup();
}

// MARK: Public records (existing lexicons)

export type PublicRecord<T> = { uri: string; cid: string; value: T };

/**
 * Public records of a lexicon in someone's repo (newest first): "self" (the
 * signed-in user), a handle or a DID. The lexicon must be in manifest.json's
 * "lexicons". Reading someone else's needs no sign-in.
 */
export async function listPublicRecords<C extends keyof PublicRecords & string>(
  collection: C,
  options: { repo?: string; limit?: number; cursor?: string } = {},
): Promise<{ records: PublicRecord<PublicRecords[C]>[]; cursor: string | null }> {
  return hostAsync("public.list", { collection, repo: options.repo ?? "self", limit: options.limit ?? 50, cursor: options.cursor });
}

/** `listPublicRecords` as a hook: loads on mount and when `repo` changes. */
export function usePublicRecords<C extends keyof PublicRecords & string>(
  collection: C,
  options: { repo?: string; limit?: number } = {},
): { records: PublicRecord<PublicRecords[C]>[]; loading: boolean; error: string | null; refresh: () => void } {
  const [state, setState] = useState<{ records: PublicRecord<PublicRecords[C]>[]; loading: boolean; error: string | null }>({
    records: [],
    loading: true,
    error: null,
  });
  const [generation, setGeneration] = useState(0);
  const repo = options.repo ?? "self";
  const limit = options.limit ?? 50;
  useEffect(() => {
    let live = true;
    setState((s) => ({ ...s, loading: true }));
    listPublicRecords(collection, { repo, limit }).then(
      (page) => live && setState({ records: page.records, loading: false, error: null }),
      (error: Error) => live && setState({ records: [], loading: false, error: error.message }),
    );
    return () => {
      live = false;
    };
  }, [collection, repo, limit, generation]);
  return { ...state, refresh: () => setGeneration((n) => n + 1) };
}

/**
 * Writes a PUBLIC record into the user's repo (posting to Bluesky, say).
 * Needs `"<nsid>": "publish"` in manifest.json's "lexicons"; the user grants
 * it when installing. `$type` is added for you.
 */
export async function publishRecord<C extends keyof PublishRecords & string>(
  collection: C,
  value: Omit<PublishRecords[C], "$type">,
): Promise<{ uri: string; cid: string }> {
  return hostAsync("public.publish", { collection, value });
}

/** Deletes a public record `publishRecord` made (by its `uri`). */
export async function unpublishRecord(uri: string): Promise<void> {
  await hostAsync("public.unpublish", { uri });
}
