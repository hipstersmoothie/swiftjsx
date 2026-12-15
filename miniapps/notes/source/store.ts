// Folders, notes and the sort order are records of the "folder", "note" and
// "settings" types in manifest.json's "data", kept with useCollection: saved on
// the phone and synced to the person's atproto account. `useNotes(select)` turns
// them into the shapes the screens use; the functions below change them.
import { useCollection, collection, type Item, type GadgetData } from "swiftjsx";
import { nanoid } from "nanoid";
import { seed } from "./seed";

export type Folder = { id: string; name: string; icon: string };

export type Note = {
  id: string;
  folderId: string;
  title: string;
  /** Lightweight markdown, lines separated by "\n". */
  body: string;
  createdAt: number;
  updatedAt: number;
  pinned: boolean;
  /** Set while the note is in Recently Deleted. */
  deletedAt: number | null;
};

export type Sort = "edited" | "created" | "title";

/** What the notes column shows: every note, one folder, or Recently Deleted. */
export type Scope = "all" | "deleted" | { folderId: string };

export const DEFAULT_FOLDER = "notes";
export const RETENTION_DAYS = 30;
const DAY = 24 * 60 * 60 * 1000;

export type State = { folders: Folder[]; notes: Note[]; sort: Sort };

// MARK: Records ↔ the app's shapes

type NoteRecord = GadgetData["note"];

const time = (iso: string | undefined) => (iso ? new Date(iso).getTime() : null);
const iso = (ms: number) => new Date(ms).toISOString();

function toNote({ id, value: v }: Item<NoteRecord>): Note {
  return { id, folderId: v.folderId, title: v.title, body: v.body, createdAt: time(v.createdAt)!, updatedAt: time(v.updatedAt)!, pinned: v.pinned, deletedAt: time(v.deletedAt) };
}

function toRecord({ id: _, deletedAt, createdAt, updatedAt, ...rest }: Note): NoteRecord {
  return { ...rest, createdAt: iso(createdAt), updatedAt: iso(updatedAt), ...(deletedAt === null ? {} : { deletedAt: iso(deletedAt) }) };
}

function state(folders: Item<GadgetData["folder"]>[], notes: Item<NoteRecord>[], settings?: Item<GadgetData["settings"]>): State {
  return {
    folders: folders.map(({ id, value }) => ({ id, ...value })),
    // Newest first, as the list shows them before sorting.
    notes: notes.map(toNote).sort((a, b) => b.createdAt - a.createdAt),
    sort: (settings?.value.sort as Sort | undefined) ?? "edited",
  };
}

/** The notes, live: `useNotes((s) => s.notes)`. */
export function useNotes<T>(select: (state: State) => T): T {
  const folders = useCollection("folder").items;
  const notes = useCollection("note").items;
  const settings = useCollection("settings").get("settings");
  return select(state(folders, notes, settings));
}

/** The same, outside a component. */
useNotes.getState = (): State => state(collection("folder").items, collection("note").items, collection("settings").get("settings"));

/** About how much the notes take (characters of their records). */
export function useStorageSize(): number {
  return useNotes((s) => JSON.stringify(s).length);
}

// First launch: the seed's folders and notes (fixed ids, so a second device merges).
if (collection("folder").items.length === 0 && !localStorage.getItem("seeded")) {
  localStorage.setItem("seeded", "1");
  const first = seed();
  first.folders.forEach(({ id, ...folder }) => collection("folder").put(id, folder));
  first.notes.forEach((note) => collection("note").put(note.id, toRecord(note)));
}

function change(id: string, edit: (note: Note) => void) {
  const item = collection("note").get(id);
  if (!item) return;
  const note = toNote(item);
  edit(note);
  collection("note").put(id, toRecord(note));
}

// MARK: Actions

/** Creates an empty note and returns its id. */
export function createNote(folderId: string): string {
  const now = Date.now();
  const id = nanoid();
  collection("note").put(id, toRecord({ id, folderId, title: "", body: "", createdAt: now, updatedAt: now, pinned: false, deletedAt: null }));
  return id;
}

/** Saves the editor's draft. Only bumps `updatedAt` when something changed. */
export function saveNote(id: string, changes: { title: string; body: string }) {
  change(id, (note) => {
    if (note.title === changes.title && note.body === changes.body) return;
    note.title = changes.title;
    note.body = changes.body;
    note.updatedAt = Date.now();
  });
}

export function updateNote(id: string, changes: Partial<Pick<Note, "pinned" | "folderId">>) {
  change(id, (note) => Object.assign(note, changes));
}

/** Moves notes to Recently Deleted. */
export function trashNotes(ids: string[]) {
  const now = Date.now();
  for (const id of ids) {
    change(id, (note) => {
      note.deletedAt = now;
      note.pinned = false;
    });
  }
}

export function restoreNote(id: string) {
  change(id, (note) => {
    note.deletedAt = null;
    // Its folder may have been deleted since.
    if (!collection("folder").get(note.folderId)) note.folderId = DEFAULT_FOLDER;
  });
}

export function destroyNotes(ids: string[]) {
  for (const id of ids) collection("note").remove(id);
}

/** Permanently deletes notes that have been in Recently Deleted for 30 days. */
export function purgeExpired(now: number) {
  const cutoff = now - RETENTION_DAYS * DAY;
  const expired = useNotes.getState().notes.filter((n) => n.deletedAt !== null && n.deletedAt < cutoff);
  if (expired.length) destroyNotes(expired.map((n) => n.id));
}

export function daysLeft(note: Note, now: number): number {
  return Math.max(0, Math.ceil(((note.deletedAt ?? now) + RETENTION_DAYS * DAY - now) / DAY));
}

export function setSort(sort: Sort) {
  collection("settings").put("settings", { sort });
}

export function addFolder(name: string, icon: string): string {
  const id = nanoid();
  collection("folder").put(id, { name, icon });
  return id;
}

/** Deletes a folder; its notes go to Recently Deleted (and restore to Notes). */
export function deleteFolder(id: string) {
  if (id === DEFAULT_FOLDER) return;
  const now = Date.now();
  collection("folder").remove(id);
  for (const item of collection("note").items.filter((n) => n.value.folderId === id)) {
    change(item.id, (note) => {
      note.folderId = DEFAULT_FOLDER;
      if (note.deletedAt === null) {
        note.deletedAt = now;
        note.pinned = false;
      }
    });
  }
}

// MARK: Queries

export function inScope(note: Note, scope: Scope): boolean {
  if (scope === "deleted") return note.deletedAt !== null;
  if (note.deletedAt !== null) return false;
  return scope === "all" || note.folderId === scope.folderId;
}

export const sameScope = (a: Scope, b: Scope) =>
  typeof a === "string" || typeof b === "string" ? a === b : a.folderId === b.folderId;

export function scopeName(scope: Scope, folders: Folder[]): string {
  if (scope === "all") return "All Notes";
  if (scope === "deleted") return "Recently Deleted";
  return folders.find((f) => f.id === scope.folderId)?.name ?? "Notes";
}
