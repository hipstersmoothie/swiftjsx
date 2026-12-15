// Saved cities and the temperature unit: records of the "city" and "settings"
// types (manifest.json "data"), kept with useCollection and synced to the
// person's atproto account. Lexicons have no floats, so a city's coordinates are
// stored as integers (hundred-thousandths of a degree).
import { useCollection, collection } from "swiftjsx";
import type { City } from "./api";

export type Unit = "celsius" | "fahrenheit";

const seed: City[] = [
  { id: 5341145, name: "Cupertino", region: "California, United States", latitude: 37.323, longitude: -122.03218 },
  { id: 2643743, name: "London", region: "England, United Kingdom", latitude: 51.50853, longitude: -0.12574 },
  { id: 1850147, name: "Tokyo", region: "Japan", latitude: 35.6895, longitude: 139.69171 },
];

/** Saved cities, in the order they were added. */
export function useCities(): City[] {
  return useCollection("city")
    .items.slice()
    .sort((a, b) => a.value.addedAt.localeCompare(b.value.addedAt))
    .map(({ id, value }) => ({
      id: Number(id),
      name: value.name,
      region: value.region,
      latitude: value.latitudeE5 / 1e5,
      longitude: value.longitudeE5 / 1e5,
    }));
}

export const useIsSaved = (id: number) => useCollection("city").get(String(id)) !== undefined;

export function addCity(city: City, addedAt = new Date()) {
  const cities = collection("city");
  if (cities.get(String(city.id))) return;
  cities.put(String(city.id), {
    name: city.name,
    region: city.region,
    latitudeE5: Math.round(city.latitude * 1e5),
    longitudeE5: Math.round(city.longitude * 1e5),
    addedAt: addedAt.toISOString(),
  });
}

export const removeCity = (id: number) => collection("city").remove(String(id));

export function useUnit(): Unit {
  return (useCollection("settings").get("settings")?.value.unit as Unit | undefined) ?? "celsius";
}

export const setUnit = (unit: Unit) => collection("settings").put("settings", { unit });

// First launch: three cities to start with (fixed ids, so a second device merges).
if (collection("city").items.length === 0 && !localStorage.getItem("seeded")) {
  localStorage.setItem("seeded", "1");
  seed.forEach((city, i) => addCity(city, new Date(Date.UTC(2026, 0, 1, 0, 0, i))));
}
