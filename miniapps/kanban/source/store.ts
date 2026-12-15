// Boards and cards are records of the "board" and "card" types in manifest.json's
// "data", kept with useCollection: saved on the phone and synced to the person's
// atproto account. A board record holds its columns (and their card order); each
// card is its own record, so editing two cards on two devices doesn't collide.
// The actions below edit a plain copy of a board (`updateBoard`), and only the
// records that changed are written.
import { useCollection, collection, type Item, type GadgetData, type Color } from "swiftjsx";
import { nanoid } from "nanoid";
import { newBoard, newCard, newColumn, seedBoards, type Board, type BoardColor, type Card, type Column } from "./model";

// MARK: Records ↔ boards

type BoardRecord = GadgetData["board"];
type CardRecord = GadgetData["card"];

const iso = (ms: number) => new Date(ms).toISOString();

function toCard({ id, value: v }: Item<CardRecord>): Card {
  return {
    id, columnId: v.columnId, title: v.title, description: v.description, labelIds: v.labelIds, assigneeId: v.assigneeId ?? null,
    due: v.due ? new Date(v.due).getTime() : null, checklist: v.checklist, archived: v.archived, createdAt: new Date(v.createdAt).getTime(),
  };
}

function cardRecord(boardId: string, { id: _, assigneeId, due, createdAt, ...card }: Card): CardRecord {
  return { ...card, boardId, createdAt: iso(createdAt), ...(assigneeId ? { assigneeId } : {}), ...(due === null ? {} : { due: iso(due) }) };
}

function toBoard({ id, value: v }: Item<BoardRecord>, cards: Item<CardRecord>[]): Board {
  return {
    id, name: v.name, color: v.color as BoardColor, symbol: v.symbol,
    labels: v.labels.map((l) => ({ ...l, color: l.color as Color })),
    columns: v.columns.map((c) => ({ ...c, color: c.color as Color })),
    cards: Object.fromEntries(cards.filter((c) => c.value.boardId === id).map((c) => [c.id, toCard(c)])),
    createdAt: new Date(v.createdAt).getTime(),
  };
}

function boardRecord({ id: _, cards: __, createdAt, ...board }: Board): BoardRecord {
  return { ...board, createdAt: iso(createdAt) };
}

/** Writes what changed between two versions of a board (`before` undefined: a new board). */
function save(before: Board | undefined, after: Board) {
  const record = boardRecord(after);
  if (!before || JSON.stringify(boardRecord(before)) !== JSON.stringify(record)) collection("board").put(after.id, record);
  for (const card of Object.values(after.cards)) {
    const old = before?.cards[card.id];
    if (!old || JSON.stringify(old) !== JSON.stringify(card)) collection("card").put(card.id, cardRecord(after.id, card));
  }
  for (const id of Object.keys(before?.cards ?? {})) if (!after.cards[id]) collection("card").remove(id);
}

function loadBoard(id: string): Board | undefined {
  const item = collection("board").get(id);
  return item && toBoard(item, collection("card").items);
}

/** Every board, oldest first. */
export function useBoards(): Board[] {
  const cards = useCollection("card").items;
  return useCollection("board").items.map((b) => toBoard(b, cards)).sort((a, b) => a.createdAt - b.createdAt);
}

export function useBoard(id: string): Board | undefined {
  const board = useCollection("board").get(id);
  const cards = useCollection("card").items;
  return board && toBoard(board, cards);
}

// First launch: the sample boards.
if (collection("board").items.length === 0 && !localStorage.getItem("seeded")) {
  localStorage.setItem("seeded", "1");
  for (const board of seedBoards()) save(undefined, board);
}

// MARK: Helpers (edit a copy, write what changed)

function updateBoard(boardId: string, fn: (board: Board) => void) {
  const before = loadBoard(boardId);
  if (!before) return;
  const draft: Board = JSON.parse(JSON.stringify(before));
  fn(draft);
  save(before, draft);
}

function updateCardIn(boardId: string, cardId: string, fn: (card: Card, board: Board) => void) {
  updateBoard(boardId, (board) => {
    const card = board.cards[cardId];
    if (card) fn(card, board);
  });
}

const detach = (board: Board, cardId: string) => {
  for (const column of board.columns) column.cardIds = column.cardIds.filter((id) => id !== cardId);
};

// MARK: Boards

export function addBoard(name: string, color: BoardColor, symbol: string, columnNames?: string[]): string {
  const board = newBoard(name, color, symbol, columnNames);
  save(undefined, board);
  return board.id;
}

export function updateBoardInfo(boardId: string, changes: Partial<Pick<Board, "name" | "color" | "symbol">>) {
  updateBoard(boardId, (board) => Object.assign(board, changes));
}

export function deleteBoard(boardId: string) {
  collection("board").remove(boardId);
  for (const card of collection("card").items.filter((c) => c.value.boardId === boardId)) collection("card").remove(card.id);
}

// MARK: Columns

export function addColumn(boardId: string, name: string, color: Color) {
  updateBoard(boardId, (board) => {
    board.columns.push(newColumn(name, color));
  });
}

export function updateColumn(boardId: string, columnId: string, changes: Partial<Pick<Column, "name" | "color">>) {
  updateBoard(boardId, (board) => {
    const column = board.columns.find((c) => c.id === columnId);
    if (column) Object.assign(column, changes);
  });
}

/** Moves a column one place left (-1) or right (+1) among the unarchived ones. */
export function shiftColumn(boardId: string, columnId: string, by: -1 | 1) {
  updateBoard(boardId, (board) => {
    const visible = board.columns.filter((c) => !c.archived);
    const from = visible.findIndex((c) => c.id === columnId);
    const neighbor = visible[from + by];
    if (from < 0 || !neighbor) return;
    const a = board.columns.findIndex((c) => c.id === columnId);
    const b = board.columns.findIndex((c) => c.id === neighbor.id);
    [board.columns[a], board.columns[b]] = [board.columns[b], board.columns[a]];
  });
}

export function setColumnArchived(boardId: string, columnId: string, archived: boolean) {
  updateBoard(boardId, (board) => {
    const column = board.columns.find((c) => c.id === columnId);
    if (column) column.archived = archived;
  });
}

export function deleteColumn(boardId: string, columnId: string) {
  updateBoard(boardId, (board) => {
    const column = board.columns.find((c) => c.id === columnId);
    if (!column) return;
    for (const id of column.cardIds) delete board.cards[id];
    for (const card of Object.values(board.cards)) if (card.columnId === columnId) delete board.cards[card.id];
    board.columns = board.columns.filter((c) => c.id !== columnId);
  });
}

// MARK: Cards

export function addCard(boardId: string, columnId: string, title: string): string {
  const card = newCard(columnId, title);
  updateBoard(boardId, (board) => {
    board.cards[card.id] = card;
    board.columns.find((c) => c.id === columnId)?.cardIds.push(card.id);
  });
  return card.id;
}

export function updateCard(boardId: string, cardId: string, changes: Partial<Omit<Card, "id" | "columnId" | "archived">>) {
  updateCardIn(boardId, cardId, (card) => Object.assign(card, changes));
}

/**
 * Moves a card to `columnId`, before the card `beforeId` (or to the end when
 * null). `beforeId` can be any card of that column, so a drop between two
 * visible cards works while filters hide others.
 */
export function moveCard(boardId: string, cardId: string, columnId: string, beforeId: string | null) {
  updateCardIn(boardId, cardId, (card, board) => {
    const column = board.columns.find((c) => c.id === columnId);
    if (!column || beforeId === cardId) return;
    detach(board, cardId);
    const at = beforeId ? column.cardIds.indexOf(beforeId) : -1;
    if (at < 0) column.cardIds.push(cardId);
    else column.cardIds.splice(at, 0, cardId);
    card.columnId = columnId;
  });
}

export function setCardArchived(boardId: string, cardId: string, archived: boolean) {
  updateCardIn(boardId, cardId, (card, board) => {
    card.archived = archived;
    detach(board, cardId);
    if (archived) return;
    // Back to its column, or the first one if that's gone or archived.
    const home = board.columns.find((c) => c.id === card.columnId && !c.archived) ?? board.columns.find((c) => !c.archived);
    if (!home) return;
    card.columnId = home.id;
    home.cardIds.push(card.id);
  });
}

export function deleteCard(boardId: string, cardId: string) {
  updateBoard(boardId, (board) => {
    detach(board, cardId);
    delete board.cards[cardId];
  });
}

export function toggleLabel(boardId: string, cardId: string, labelId: string) {
  updateCardIn(boardId, cardId, (card) => {
    card.labelIds = card.labelIds.includes(labelId) ? card.labelIds.filter((id) => id !== labelId) : [...card.labelIds, labelId];
  });
}

// MARK: Checklists

export function addChecklistItem(boardId: string, cardId: string, text: string) {
  updateCardIn(boardId, cardId, (card) => {
    card.checklist.push({ id: nanoid(6), text, done: false });
  });
}

export function updateChecklistItem(boardId: string, cardId: string, itemId: string, changes: { text?: string; done?: boolean }) {
  updateCardIn(boardId, cardId, (card) => {
    const item = card.checklist.find((i) => i.id === itemId);
    if (item) Object.assign(item, changes);
  });
}

export function removeChecklistItem(boardId: string, cardId: string, itemId: string) {
  updateCardIn(boardId, cardId, (card) => {
    card.checklist = card.checklist.filter((i) => i.id !== itemId);
  });
}
