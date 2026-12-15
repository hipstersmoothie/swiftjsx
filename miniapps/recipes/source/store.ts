// Favorites, the shopping list, servings per recipe and recent searches are
// records (manifest.json "data") kept with useCollection: saved on the phone and
// synced to the person's atproto account. `useRecipes(select)` gives the screens
// that state and the actions that change it.
import { useCollection, collection, type Item, type GadgetData } from "swiftjsx";
import type { Recipe, RecipeSummary } from "./api";
import { summaryOf } from "./api";
import { ingredientKey as keyOf } from "./quantity";

/** TheMealDB has no servings; its recipes are mostly for about four. */
export const BASE_SERVINGS = 4;

export type ListRecipe = RecipeSummary & { servings: number; ingredients: { name: string; measure: string }[] };

type State = {
  favorites: RecipeSummary[];
  /** Recipes whose ingredients are on the shopping list. */
  list: ListRecipe[];
  /** Ingredient keys (see `ingredientKey`) ticked off in the shop. */
  checked: Record<string, true>;
  /** Servings chosen on a recipe's page, by recipe id. */
  servings: Record<string, number>;
  recentSearches: string[];

  toggleFavorite(recipe: RecipeSummary): void;
  setServings(id: string, servings: number): void;
  addToList(recipe: Recipe, servings: number): void;
  removeFromList(id: string): void;
  setListServings(id: string, servings: number): void;
  toggleChecked(key: string): void;
  clearChecked(): void;
  uncheckAll(): void;
  clearList(): void;
  rememberSearch(term: string): void;
  forgetSearches(): void;
};

// MARK: Records ↔ the app's shapes

const now = () => new Date().toISOString();
const newestFirst = <T extends { value: { addedAt: string } }>(items: T[]) => [...items].sort((a, b) => b.value.addedAt.localeCompare(a.value.addedAt));

function summary(id: string, v: { name: string; thumb: string; category?: string; area?: string }): RecipeSummary {
  return { id, name: v.name, thumb: v.thumb, ...(v.category ? { category: v.category } : {}), ...(v.area ? { area: v.area } : {}) };
}

function summaryRecord({ id: _, ...rest }: RecipeSummary) {
  return { name: rest.name, thumb: rest.thumb, ...(rest.category ? { category: rest.category } : {}), ...(rest.area ? { area: rest.area } : {}) };
}

type Lists = GadgetData["lists"];
const lists = (): Lists => collection("lists").get("lists")?.value ?? { checked: [], recentSearches: [] };
const setLists = (change: Partial<Lists>) => collection("lists").put("lists", { ...lists(), ...change });

function putListRecipe(recipe: ListRecipe, addedAt = now()) {
  const { id, servings, ingredients } = recipe;
  collection("listRecipe").put(id, { ...summaryRecord(recipe), servings, ingredients, addedAt });
}

// MARK: Actions

const actions = {
  toggleFavorite(recipe: RecipeSummary) {
    if (collection("favorite").get(recipe.id)) collection("favorite").remove(recipe.id);
    else collection("favorite").put(recipe.id, { ...summaryRecord(summaryOf(recipe)), addedAt: now() });
  },
  setServings(id: string, servings: number) {
    collection("servings").put(id, { servings });
  },
  addToList(recipe: Recipe, servings: number) {
    putListRecipe({ ...summaryOf(recipe), servings, ingredients: recipe.ingredients });
  },
  removeFromList(id: string) {
    collection("listRecipe").remove(id);
  },
  setListServings(id: string, servings: number) {
    collection("listRecipe").update(id, { servings });
  },
  toggleChecked(key: string) {
    const { checked } = lists();
    setLists({ checked: checked.includes(key) ? checked.filter((k) => k !== key) : [...checked, key] });
  },
  clearChecked() {
    // Drop ticked ingredients from every recipe, then recipes with nothing left.
    const checked = new Set(lists().checked);
    for (const item of collection("listRecipe").items) {
      const ingredients = item.value.ingredients.filter((i) => !checked.has(keyOf(i.name)));
      if (ingredients.length === 0) collection("listRecipe").remove(item.id);
      else if (ingredients.length !== item.value.ingredients.length) collection("listRecipe").update(item.id, { ingredients });
    }
    setLists({ checked: [] });
  },
  uncheckAll() {
    setLists({ checked: [] });
  },
  clearList() {
    for (const item of collection("listRecipe").items) collection("listRecipe").remove(item.id);
    setLists({ checked: [] });
  },
  rememberSearch(term: string) {
    const { recentSearches } = lists();
    setLists({ recentSearches: [term, ...recentSearches.filter((t) => t.toLowerCase() !== term.toLowerCase())].slice(0, 8) });
  },
  forgetSearches() {
    setLists({ recentSearches: [] });
  },
};

function state(
  favorites: Item<GadgetData["favorite"]>[],
  list: Item<GadgetData["listRecipe"]>[],
  servings: Item<GadgetData["servings"]>[],
  saved?: Item<Lists>,
): State {
  return {
    favorites: newestFirst(favorites).map(({ id, value }) => summary(id, value)),
    list: newestFirst(list).map(({ id, value }) => ({ ...summary(id, value), servings: value.servings, ingredients: value.ingredients })),
    checked: Object.fromEntries((saved?.value.checked ?? []).map((k) => [k, true as const])),
    servings: Object.fromEntries(servings.map(({ id, value }) => [id, value.servings])),
    recentSearches: saved?.value.recentSearches ?? [],
    ...actions,
  };
}

/** The app's state and actions, live: `useRecipes((s) => s.favorites)`. */
export function useRecipes<T>(select: (state: State) => T): T {
  return select(
    state(useCollection("favorite").items, useCollection("listRecipe").items, useCollection("servings").items, useCollection("lists").get("lists")),
  );
}

export const useIsFavorite = (id: string) => useRecipes((s) => s.favorites.some((f) => f.id === id));
export const useServings = (id: string) => useRecipes((s) => s.servings[id] ?? BASE_SERVINGS);
export const useIsOnList = (id: string) => useRecipes((s) => s.list.some((r) => r.id === id));
