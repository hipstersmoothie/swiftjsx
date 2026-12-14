export type Item = { id: string; title: string; notes: string; createdAt: number };

export function newItem(title: string): Item {
  return { id: crypto.randomUUID(), title, notes: "", createdAt: Date.now() };
}
