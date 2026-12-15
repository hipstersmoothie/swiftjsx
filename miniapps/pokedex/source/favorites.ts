// Favorite Pokémon: records of the "favorite" type (manifest.json "data"), kept
// with useCollection and synced to the person's atproto account. The record id is
// the Pokédex number.
import { useCollection, collection } from "swiftjsx";
import type { Entry } from "./api";

/** Favorites in Pokédex order. */
export function useFavorites(): Entry[] {
  return useCollection("favorite")
    .items.map((item) => ({ id: Number(item.id), name: item.value.name }))
    .sort((a, b) => a.id - b.id);
}

export const useIsFavorite = (id: number) => useCollection("favorite").get(String(id)) !== undefined;

export function toggleFavorite(entry: Entry) {
  const favorites = collection("favorite");
  const id = String(entry.id);
  if (favorites.get(id)) favorites.remove(id);
  else favorites.put(id, { name: entry.name });
}
