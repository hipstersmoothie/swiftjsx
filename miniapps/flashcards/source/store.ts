// Decks, cards and the study streak are records of the "deck", "card" and
// "streak" types in manifest.json's "data", kept with useCollection: saved on the
// phone and synced to the person's atproto account. Each card is its own record,
// so studying on two devices doesn't collide. `useFlashcards(select)` gives the
// screens decks with their cards, the streak, and the actions.
import { useCollection, collection, type Item, type GadgetData } from "swiftjsx";
import { nanoid } from "nanoid";
import { extendStreak, newCard, schedule, today, type Box, type Card, type Deck, type Streak } from "./model";
import type { ThemeName } from "./theme";
import { seedDecks } from "./seed";

type DeckInput = Pick<Deck, "name" | "theme" | "symbol">;
type CardInput = Pick<Card, "front" | "back"> & { id?: string };

type Store = {
  decks: Deck[];
  streak: Streak;
  addDeck(deck: DeckInput): string;
  updateDeck(id: string, changes: Partial<DeckInput>): void;
  removeDeck(id: string): void;
  /** Adds a card, or edits the one with `card.id`. */
  saveCard(deckId: string, card: CardInput): void;
  removeCard(deckId: string, cardId: string): void;
  review(deckId: string, cardId: string, knewIt: boolean): void;
  resetProgress(deckId: string): void;
};

// MARK: Records ↔ the app's shapes

const iso = (ms: number) => new Date(ms).toISOString();
const ms = (iso: string) => new Date(iso).getTime();

const toCard = ({ id, value: v }: Item<GadgetData["card"]>): Card => ({ id, front: v.front, back: v.back, box: v.box as Box, due: ms(v.due) });

function putCard(deckId: string, card: Card, createdAt = Date.now()) {
  const existing = collection("card").get(card.id);
  collection("card").put(card.id, {
    deckId, front: card.front, back: card.back, box: card.box, due: iso(card.due),
    createdAt: existing?.value.createdAt ?? iso(createdAt),
  });
}

function decks(deckItems: Item<GadgetData["deck"]>[], cardItems: Item<GadgetData["card"]>[]): Deck[] {
  const cards = [...cardItems].sort((a, b) => a.value.createdAt.localeCompare(b.value.createdAt));
  return [...deckItems]
    .sort((a, b) => b.value.createdAt.localeCompare(a.value.createdAt)) // newest first
    .map(({ id, value }) => ({
      id, name: value.name, theme: value.theme as ThemeName, symbol: value.symbol,
      cards: cards.filter((c) => c.value.deckId === id).map(toCard),
    }));
}

function streak(item?: Item<GadgetData["streak"]>): Streak {
  return { days: item?.value.days ?? 0, lastStudied: item?.value.lastStudied ? ms(item.value.lastStudied) : null };
}

// MARK: Actions

const actions = {
  addDeck(input: DeckInput) {
    const id = nanoid();
    collection("deck").put(id, { ...input, createdAt: iso(Date.now()) });
    return id;
  },
  updateDeck(id: string, changes: Partial<DeckInput>) {
    collection("deck").update(id, changes);
  },
  removeDeck(id: string) {
    collection("deck").remove(id);
    for (const card of collection("card").items.filter((c) => c.value.deckId === id)) collection("card").remove(card.id);
  },
  saveCard(deckId: string, { id, front, back }: CardInput) {
    if (id && collection("card").get(id)) collection("card").update(id, { front, back });
    else putCard(deckId, newCard(front, back));
  },
  removeCard(_deckId: string, cardId: string) {
    collection("card").remove(cardId);
  },
  review(_deckId: string, cardId: string, knewIt: boolean) {
    const item = collection("card").get(cardId);
    if (item) {
      const { box, due } = schedule(toCard(item), knewIt);
      collection("card").update(cardId, { box, due: iso(due) });
    }
    const next = extendStreak(streak(collection("streak").get("streak")));
    collection("streak").put("streak", { days: next.days, ...(next.lastStudied === null ? {} : { lastStudied: iso(next.lastStudied) }) });
  },
  resetProgress(deckId: string) {
    for (const card of collection("card").items.filter((c) => c.value.deckId === deckId)) {
      collection("card").update(card.id, { box: 1, due: iso(today()) });
    }
  },
};

export function useFlashcards(): Store;
export function useFlashcards<T>(select: (store: Store) => T): T;
export function useFlashcards<T>(select?: (store: Store) => T): T | Store {
  const store: Store = {
    decks: decks(useCollection("deck").items, useCollection("card").items),
    streak: streak(useCollection("streak").get("streak")),
    ...actions,
  };
  return select ? select(store) : store;
}

/** The same outside a component (the widget's buttons). */
useFlashcards.getState = (): Store => ({
  decks: decks(collection("deck").items, collection("card").items),
  streak: streak(collection("streak").get("streak")),
  ...actions,
});

export const useDeck = (id: string) => useFlashcards((state) => state.decks.find((d) => d.id === id));

// First launch: the sample decks.
if (collection("deck").items.length === 0 && !localStorage.getItem("seeded")) {
  localStorage.setItem("seeded", "1");
  const now = Date.now();
  seedDecks().forEach((deck, d) => {
    collection("deck").put(deck.id, { name: deck.name, theme: deck.theme, symbol: deck.symbol, createdAt: iso(now - d * 1000) });
    deck.cards.forEach((card, c) => putCard(deck.id, card, now + c));
  });
}
