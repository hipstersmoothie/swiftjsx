// The gallery runs the mini-apps outside the gadg.at host, which is what keeps gadgets'
// records (`useCollection`). This stands in for it: records in memory, gone when it closes.
// Imported first in App.tsx, since some mini-apps read their records as they load.
type Item = { id: string; value: unknown; author: null; mine: true; updatedAt: string };

const collections = new Map<string, Map<string, Item>>();
let nextID = 1;

function records(name: string) {
  let found = collections.get(name);
  if (!found) collections.set(name, (found = new Map()));
  return found;
}

function answer(call: string, args: any): unknown {
  switch (call) {
    case "data.list":
      return [...records(args.collection).values()].sort((a, b) => (a.id < b.id ? -1 : 1));
    case "data.put": {
      const id = args.id ?? `item-${String(nextID++).padStart(8, "0")}`;
      const item: Item = { id, value: args.value, author: null, mine: true, updatedAt: new Date().toISOString() };
      records(args.collection).set(id, item);
      return item;
    }
    case "data.remove":
      records(args.collection).delete(args.id);
      return null;
    case "data.status":
      return { state: "local", account: null, lastSync: null, shared: false };
    case "activity.list":
      return [];
    case "data.sync":
    case "group.get":
    case "spotlight.set":
    case "spotlight.opened":
      return null;
    default:
      throw new Error(`${call} needs the gadg.at host.`);
  }
}

(globalThis as any).__host ??= {
  call(name: string, json: string): string {
    try {
      return JSON.stringify({ ok: answer(name, JSON.parse(json)) });
    } catch (error) {
      return JSON.stringify({ error: String((error as Error).message) });
    }
  },
};

// The mini-apps also share one localStorage here, and it outlives the records: each one that
// marks itself "seeded" would leave the next (and itself, next time) without its examples.
const getItem = localStorage.getItem.bind(localStorage);
localStorage.getItem = (key: string) => (key === "seeded" ? null : getItem(key));
