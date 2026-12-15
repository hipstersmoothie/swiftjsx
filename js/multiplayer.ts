// Multiplayer: rooms between phones, peer to peer (iroh). No server keeps
// anything: whoever is in the room has the state, and newcomers get it from
// them.
//
//   const room = useRoom({ name: "Sam" });     // joins the invite the gadget was opened with, or starts a room
//   share({ url: room.invite! });              // send the link; tapping it opens this gadget in the room
//   const [board, setBoard] = useSharedState(room, "board", emptyBoard);
//   useRoomMessages(room, (data, from) => …);  // or room.send({ type: "emoji", value: "🎉" })

import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import { nativeCall } from "./renderer";
import { listen } from "./services";

type Json = null | boolean | number | string | Json[] | { [key: string]: Json };

export type RoomStatus = "connecting" | "waiting" | "connected" | "error";

export type RoomPeer = { id: string; name: string };

export type Room = {
  /** "connecting" (starting), "waiting" (no one else yet), "connected", "error". */
  status: RoomStatus;
  error: string | null;
  /** Your id in the room (the same for this gadget on this phone). */
  me: string | null;
  /** Everyone else here now. */
  peers: RoomPeer[];
  /** A link that opens this gadget in this room: share it (`share({ url })`, a QR code). */
  invite: string | null;
  /**
   * Sends JSON to everyone in the room (up to about 3.8 KB). Best effort:
   * someone who joins later doesn't get it (keep lasting things in
   * `useSharedState`). Resolves false (and sets `error`) if it couldn't.
   */
  send(data: unknown): Promise<boolean>;
  /** Like send, for frequent updates (positions, cursors): cheaper, direct neighbors only. */
  sendFast(data: unknown): Promise<boolean>;
  /** Calls `fn(data, from)` for each message from others; returns a function that stops. */
  onMessage(fn: (data: any, from: RoomPeer) => void): () => void;
  leave(): void;
};

type Entry = { v: Json; c: number; w: string };

let nextRoom = 1;
const HELLO_EVERY = 15_000;
const GONE_AFTER = 45_000;

class RoomHandle {
  readonly id = nextRoom++;
  status: RoomStatus = "connecting";
  error: string | null = null;
  me: string | null = null;
  invite: string | null = null;
  maxSize = 3800;
  peers = new Map<string, RoomPeer & { seen: number }>();
  state = new Map<string, Entry>();
  clock = 0;
  snapshot!: Room;
  private listeners = new Set<() => void>();
  private stateListeners = new Map<string, Set<() => void>>();
  private messageListeners = new Set<(data: any, from: RoomPeer) => void>();
  private stops: (() => void)[] = [];
  private left = false;

  constructor(invite: string | null, readonly name: string) {
    this.refresh();
    this.stops.push(
      listen("room", (event: { id: number; kind: string; peer: string; data?: string }) => {
        if (event.id === this.id) this.event(event.kind, event.peer, event.data);
      }),
    );
    const timer = setInterval(() => this.tick(), 5_000);
    this.stops.push(() => clearInterval(timer));
    nativeCall("roomJoin", { id: this.id, invite: invite ?? undefined }).then(
      (info: any) => {
        if (this.left) return void nativeCall("roomLeave", { id: this.id });
        this.me = info.me;
        this.invite = info.invite;
        this.maxSize = info.maxSize;
        this.status = this.peers.size ? "connected" : "waiting";
        this.hello();
        this.refresh();
      },
      (error: Error) => {
        this.status = "error";
        this.error = error.message;
        this.refresh();
      },
    );
  }

  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  };

  subscribeKey(key: string, listener: () => void) {
    let set = this.stateListeners.get(key);
    if (!set) this.stateListeners.set(key, (set = new Set()));
    set.add(listener);
    return () => set!.delete(listener);
  }

  private refresh() {
    this.snapshot = {
      status: this.status,
      error: this.error,
      me: this.me,
      peers: [...this.peers.values()].map(({ id, name }) => ({ id, name })),
      invite: this.invite,
      send: (data) => this.post({ t: "m", d: data as Json }, false),
      sendFast: (data) => this.post({ t: "m", d: data as Json }, true),
      onMessage: (fn) => {
        this.messageListeners.add(fn);
        return () => this.messageListeners.delete(fn);
      },
      leave: () => this.leave(),
    };
    (this.snapshot as any).__handle = this;
    this.listeners.forEach((l) => l());
  }

  private async post(message: Json, fast: boolean): Promise<boolean> {
    if (this.left || !this.me) return false;
    try {
      await nativeCall("roomSend", { id: this.id, data: JSON.stringify(message), fast });
      return true;
    } catch (error) {
      this.error = (error as Error).message;
      this.refresh();
      return false;
    }
  }

  private lastHello = 0;

  private hello() {
    this.lastHello = Date.now();
    void this.post({ t: "hi", n: this.name }, false);
  }

  /** Sends everything we know, in messages that fit. */
  private sync() {
    let batch: [string, Json, number, string][] = [];
    let size = 0;
    const flush = () => {
      if (batch.length) void this.post({ t: "ss", e: batch as unknown as Json }, false);
      batch = [];
      size = 0;
    };
    for (const [key, entry] of this.state) {
      const item: [string, Json, number, string] = [key, entry.v, entry.c, entry.w];
      const length = JSON.stringify(item).length + 1;
      if (size + length > this.maxSize - 40) flush();
      batch.push(item);
      size += length;
    }
    flush();
  }

  private event(kind: string, peer: string, data?: string) {
    switch (kind) {
      case "peerUp":
        this.hello();
        this.sync();
        return;
      case "peerDown":
        if (this.peers.delete(peer)) this.changed();
        return;
      case "message": {
        let message: any;
        try {
          message = JSON.parse(data ?? "null");
        } catch {
          return;
        }
        const known = this.peers.get(peer);
        const isNew = !known;
        const entry = known ?? { id: peer, name: "", seen: 0 };
        entry.seen = Date.now();
        if (message?.t === "hi" && typeof message.n === "string") entry.name = message.n;
        this.peers.set(peer, entry);
        if (isNew || message?.t === "hi") this.changed();
        // Someone we don't know the name of: say hello, and ask everyone to.
        if (isNew && message?.t !== "hi") {
          this.hello();
          void this.post({ t: "who" }, false);
        }
        if (message?.t === "who" && Date.now() - this.lastHello > 1_000) this.hello();
        if (message?.t === "m") {
          const from = { id: entry.id, name: entry.name };
          this.messageListeners.forEach((fn) => fn(message.d, from));
        } else if (message?.t === "s") {
          this.apply(message.k, { v: message.v, c: message.c, w: peer });
        } else if (message?.t === "ss" && Array.isArray(message.e)) {
          for (const [k, v, c, w] of message.e) this.apply(k, { v, c, w });
        } else if (message?.t === "bye") {
          this.peers.delete(peer);
          this.changed();
        }
      }
    }
  }

  private changed() {
    const status = this.status === "error" || !this.me ? this.status : this.peers.size ? "connected" : "waiting";
    this.status = status;
    this.refresh();
  }

  private tick() {
    const now = Date.now();
    let gone = false;
    for (const [id, peer] of this.peers) {
      if (now - peer.seen > GONE_AFTER) {
        this.peers.delete(id);
        gone = true;
      }
    }
    if (gone) this.changed();
    if (this.me && now - this.lastHello >= HELLO_EVERY) this.hello();
  }

  private apply(key: unknown, entry: Entry) {
    if (typeof key !== "string" || typeof entry.c !== "number" || typeof entry.w !== "string") return;
    this.clock = Math.max(this.clock, entry.c);
    const current = this.state.get(key);
    if (current && (current.c > entry.c || (current.c === entry.c && current.w >= entry.w))) return;
    this.state.set(key, entry);
    this.stateListeners.get(key)?.forEach((l) => l());
  }

  set(key: string, value: Json) {
    this.clock += 1;
    const entry = { v: value, c: this.clock, w: this.me ?? "" };
    this.state.set(key, entry);
    this.stateListeners.get(key)?.forEach((l) => l());
    void this.post({ t: "s", k: key, v: value, c: entry.c }, false);
  }

  leave() {
    if (this.left) return;
    void this.post({ t: "bye" }, false);
    this.left = true;
    this.stops.forEach((stop) => stop());
    if (this.me) void nativeCall("roomLeave", { id: this.id });
  }
}

// The invite this gadget was opened with (undefined until asked).
let incoming: string | null | undefined;
const incomingListeners = new Set<() => void>();
let asked = false;

function useIncomingInvite(): string | null | undefined {
  useEffect(() => {
    if (asked) return;
    asked = true;
    listen("roomInvite", (link: string) => {
      incoming = link;
      incomingListeners.forEach((l) => l());
    });
    nativeCall("roomInvite", {}).then(
      (link) => {
        if (incoming === undefined || typeof link === "string") incoming = (link as string | null) ?? null;
        incomingListeners.forEach((l) => l());
      },
      () => {
        incoming = null;
        incomingListeners.forEach((l) => l());
      },
    );
  }, []);
  return useSyncExternalStore(
    (l) => {
      incomingListeners.add(l);
      return () => incomingListeners.delete(l);
    },
    () => incoming,
  );
}

const idle: Room = {
  status: "connecting",
  error: null,
  me: null,
  peers: [],
  invite: null,
  send: async () => false,
  sendFast: async () => false,
  onMessage: () => () => {},
  leave: () => {},
};
const never = () => () => {};

export type RoomOptions = {
  /** Your name for the others (`room.peers[i].name`). */
  name?: string;
  /**
   * An invite link to join. Leave it out to join the invite the gadget was
   * opened with (someone tapped a shared link), else start a new room; null
   * always starts a new room.
   */
  invite?: string | null;
  /** false: not in a room (yet), e.g. until the player taps "Play together". */
  enabled?: boolean;
};

/**
 * A room with other phones running this gadget. Needs the "multiplayer"
 * permission. Share `room.invite`; whoever taps it joins. Leaves on unmount.
 */
export function useRoom(options: RoomOptions = {}): Room {
  const opened = useIncomingInvite();
  const explicit = options.invite !== undefined;
  const invite = explicit ? options.invite! : opened;
  const ready = explicit || opened !== undefined;
  const enabled = options.enabled !== false;
  const name = options.name ?? "";
  const [handle, setHandle] = useState<RoomHandle | null>(null);
  useEffect(() => {
    if (!ready || !enabled) return;
    const made = new RoomHandle(invite ?? null, name);
    setHandle(made);
    return () => {
      made.leave();
      setHandle(null);
    };
    // The name is sent when joining; changing it later doesn't rejoin.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ready, enabled, invite]);
  return useSyncExternalStore(handle?.subscribe ?? never, () => handle?.snapshot ?? idle);
}

/**
 * State everyone in the room shares, like useState: when anyone sets it, all
 * see it (the latest write wins). Newcomers get it from the others. Keep each
 * key's value small (under about 3 KB of JSON); use several keys for more.
 */
export function useSharedState<T>(room: Room, key: string, initial: T): [T, (value: T | ((previous: T) => T)) => void] {
  const handle = (room as any).__handle as RoomHandle | undefined;
  const value = useSyncExternalStore(
    handle ? (l) => handle.subscribeKey(key, l) : never,
    () => handle?.state.get(key)?.v,
  );
  const current = (value === undefined ? initial : value) as T;
  const latest = useRef(current);
  latest.current = current;
  const set = (next: T | ((previous: T) => T)) => {
    const resolved = typeof next === "function" ? (next as (previous: T) => T)(latest.current) : next;
    latest.current = resolved;
    handle?.set(key, resolved as Json);
  };
  return [current, set];
}

/** Calls `fn(data, from)` for each message others send with `room.send`. */
export function useRoomMessages(room: Room, fn: (data: any, from: RoomPeer) => void): void {
  const latest = useRef(fn);
  latest.current = fn;
  const handle = (room as any).__handle as RoomHandle | undefined;
  useEffect(() => handle?.snapshot.onMessage((data, from) => latest.current(data, from)), [handle]);
}
