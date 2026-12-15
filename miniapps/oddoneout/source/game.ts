// The game's shared shapes and word pairs. Everyone but the odd one gets
// `word`; the odd one gets `oddWord`, close enough that they don't notice.

export type Phase = "lobby" | "clues" | "vote" | "reveal";

export type Profile = { name: string; emoji: string };

export type Round = {
  n: number;
  phase: Phase;
  category: string;
  word: string;
  oddWord: string;
  odd: string;
  /** Players in this round, in clue order. */
  order: string[];
  host: string;
  /** Set at the reveal. */
  caught?: boolean;
  votes?: Record<string, string>;
};

export const LOBBY: Round = { n: 0, phase: "lobby", category: "", word: "", oddWord: "", odd: "", order: [], host: "" };

export const PAIRS: { category: string; pairs: [string, string][] }[] = [
  { category: "Food", pairs: [["Pizza", "Flatbread"], ["Pancakes", "Waffles"], ["Sushi", "Burrito"], ["Ice cream", "Frozen yogurt"], ["Coffee", "Tea"], ["Popcorn", "Nachos"]] },
  { category: "Places", pairs: [["Beach", "Swimming pool"], ["Library", "Bookstore"], ["Zoo", "Farm"], ["Airport", "Train station"], ["Castle", "Palace"], ["Desert", "Savanna"]] },
  { category: "Animals", pairs: [["Cat", "Fox"], ["Dolphin", "Shark"], ["Owl", "Bat"], ["Penguin", "Puffin"], ["Bee", "Butterfly"], ["Horse", "Zebra"]] },
  { category: "Things", pairs: [["Guitar", "Violin"], ["Umbrella", "Raincoat"], ["Candle", "Flashlight"], ["Backpack", "Suitcase"], ["Kite", "Balloon"], ["Piano", "Keyboard"]] },
  { category: "Characters", pairs: [["Pirate", "Viking"], ["Wizard", "Witch"], ["Dragon", "Dinosaur"], ["Robot", "Alien"], ["Ninja", "Spy"], ["Mermaid", "Fairy"]] },
  { category: "Moments", pairs: [["Wedding", "Birthday party"], ["Road trip", "Camping"], ["First day of school", "First day at work"], ["Snow day", "Rainy day"], ["Concert", "Festival"]] },
];

export const AVATARS = ["🦊", "🐼", "🐸", "🦉", "🐙", "🦄", "🐯", "🐧", "🐨", "🦖", "🐝", "🐳"];

const ADJECTIVES = ["Sneaky", "Sunny", "Brave", "Fuzzy", "Witty", "Cosmic", "Jolly", "Quiet", "Speedy", "Lucky"];
const NOUNS = ["Otter", "Comet", "Pickle", "Falcon", "Muffin", "Panda", "Rocket", "Walrus", "Noodle", "Badger"];

export function randomName(): string {
  return `${ADJECTIVES[Math.floor(Math.random() * ADJECTIVES.length)]} ${NOUNS[Math.floor(Math.random() * NOUNS.length)]}`;
}

export function shuffle<T>(list: T[]): T[] {
  const out = [...list];
  for (let i = out.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [out[i], out[j]] = [out[j], out[i]];
  }
  return out;
}

export function newRound(previous: Round, players: string[], host: string): Round {
  const group = PAIRS[Math.floor(Math.random() * PAIRS.length)];
  const pair = group.pairs[Math.floor(Math.random() * group.pairs.length)];
  // Either word of the pair can be the odd one.
  const [word, oddWord] = Math.random() < 0.5 ? pair : [pair[1], pair[0]];
  const order = shuffle(players);
  return { n: previous.n + 1, phase: "clues", category: group.category, word, oddWord, odd: order[Math.floor(Math.random() * order.length)], order, host };
}

/** Who got the most votes (null on a tie for first). */
export function mostVoted(votes: Record<string, string>): string | null {
  const counts = new Map<string, number>();
  for (const suspect of Object.values(votes)) counts.set(suspect, (counts.get(suspect) ?? 0) + 1);
  let best: string | null = null;
  let top = 0;
  let tie = false;
  for (const [id, n] of counts) {
    if (n > top) { best = id; top = n; tie = false; } else if (n === top) tie = true;
  }
  return tie ? null : best;
}
