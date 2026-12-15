// Spotlight: a gadget's own things (each todo, each recipe) found from the
// Home Screen search. The gadget says what to index; opening a result opens
// the gadget and hands it the item's id.
//
//   useSearchableItems(todos.map((t) => ({ id: t.id, title: t.title, subtitle: listName(t) })));
//   useOpenedItem((id) => nav.push(<TodoDetail id={id} />));
//
// Only this phone's Spotlight sees them, and only while the gadget is installed.
import { useEffect, useRef } from "react";
import { host } from "./data";
import { listen } from "./services";

export type SearchableItem = {
  /** The gadget's own id for it (what `useOpenedItem` gets back). */
  id: string;
  title: string;
  /** A second line ("Groceries · due Friday"). */
  subtitle?: string;
  /** More words it should be found by. */
  keywords?: string[];
};

/** Replaces everything this gadget has in Spotlight with `items` (at most 500). */
export function setSearchableItems(items: SearchableItem[]): void {
  host("spotlight.set", { items });
}

/** Keeps the gadget's Spotlight items in step with `items` (re-indexes when they change). */
export function useSearchableItems(items: SearchableItem[]): void {
  const key = JSON.stringify(items);
  useEffect(() => {
    try {
      setSearchableItems(JSON.parse(key));
    } catch (error) {
      console.warn("spotlight:", error);
    }
  }, [key]);
}

/**
 * Calls `onOpen(id)` when the person opens one of the gadget's Spotlight items:
 * at launch (if that's what opened it) and while it's open.
 */
export function useOpenedItem(onOpen: (id: string) => void): void {
  const handler = useRef(onOpen);
  handler.current = onOpen;
  useEffect(() => {
    const stop = listen("spotlightOpen", (payload: { id: string }) => handler.current(payload.id));
    try {
      const opened: string | null = host("spotlight.opened", {});
      if (opened) handler.current(opened);
    } catch {
      // Not in the gadg.at host.
    }
    return stop;
  }, []);
}
