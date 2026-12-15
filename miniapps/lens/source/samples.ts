// Sample photos to try without a camera, and friendly names for Vision's labels.

export type Picture = { id: string; uri: string; width: number; height: number; name?: string };

export const SAMPLES: Picture[] = [
  {
    id: "menu", name: "Chalkboard",
    uri: "https://upload.wikimedia.org/wikipedia/commons/thumb/6/69/Cafe_menu_%28Unsplash%29.jpg/960px-Cafe_menu_%28Unsplash%29.jpg",
    width: 960, height: 640,
  },
  { id: "dog", name: "Good dog", uri: "https://images.unsplash.com/photo-1552053831-71594a27632d?w=900", width: 400, height: 641 },
  { id: "bowl", name: "Lunch", uri: "https://images.unsplash.com/photo-1546069901-ba9599a7e63c?w=900", width: 400, height: 400 },
  { id: "coffee", name: "Coffee", uri: "https://images.unsplash.com/photo-1495474472287-4d71bcdd2085?w=900", width: 400, height: 267 },
  { id: "bay", name: "Far away", uri: "https://images.unsplash.com/photo-1528127269322-539801943592?w=900", width: 400, height: 267 },
];

const EMOJI: Record<string, string> = {
  dog: "🐶", canine: "🐕", puppy: "🐶", cat: "🐱", feline: "🐈", animal: "🐾", mammal: "🐾", bird: "🐦",
  food: "🍽️", vegetable: "🥦", fruit: "🍎", salad: "🥗", bowl: "🥣", coffee: "☕️", drink: "🥤", liquid: "💧", tableware: "🍴",
  utensil: "🍴", plate: "🍽️", bread: "🍞", dessert: "🍰", people: "🧑‍🤝‍🧑", adult: "🧑", child: "🧒", hand: "✋",
  outdoor: "🌤️", sky: "☁️", cloudy: "☁️", water: "🌊", sea: "🌊", island: "🏝️", mountain: "⛰️", land: "🏞️", beach: "🏖️",
  tree: "🌳", plant: "🪴", flower: "🌸", structure: "🏛️", building: "🏢", cityscape: "🏙️", interior_room: "🛋️",
  restaurant: "🍽️", furniture: "🪑", table: "🪑", document: "📄", handwriting: "✍️", chalkboard: "🧑‍🏫", text: "🔤",
  book: "📚", fence: "🚧", car: "🚗", vehicle: "🚙", bicycle: "🚲", boat: "⛵️", sport: "⚽️", night: "🌙", sun: "☀️",
};

export function emojiFor(label: string): string {
  const key = label.replace(/ /g, "_");
  return EMOJI[key] ?? EMOJI[key.split("_")[0]] ?? "🏷️";
}

export function prettyLabel(label: string): string {
  const words = label.replace(/_/g, " ");
  return words.charAt(0).toUpperCase() + words.slice(1);
}
