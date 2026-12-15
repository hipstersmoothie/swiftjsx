# Multiplayer: rooms between phones

People play or work together live: a game, a shared list, a drawing, a poll. Phones connect directly (peer to peer, encrypted); no server keeps anything. Add `"multiplayer"` to the manifest's permissions.

```tsx
import { VStack, Text, Button, ShareLink, useRoom, useSharedState, useRoomMessages } from "swiftjsx";

export default function App() {
  const room = useRoom({ name: "Sam" });                 // joins the invite the gadget was opened with, or starts a room
  const [count, setCount] = useSharedState(room, "count", 0);
  useRoomMessages(room, (data, from) => console.log(from.name, "sent", data));
  if (room.status === "error") return <Text>{room.error}</Text>;
  return (
    <VStack spacing={16} padding={24}>
      <Text>{room.peers.length ? `${room.peers.length + 1} here` : "Waiting for someone…"}</Text>
      {room.invite ? <ShareLink url={room.invite} message="Join me"><Text>Invite</Text></ShareLink> : null}
      <Button title={`Count: ${count}`} onPress={() => setCount((c) => c + 1)} />
      <Button title="Wave" onPress={() => room.send({ wave: true })} />
    </VStack>
  );
}
```

- `useRoom(options?)` returns the room.
  - It joins the invite this gadget was opened with (someone tapped a shared link). Otherwise it starts a new room.
  - `{ invite: link }` joins a specific one; `{ invite: null }` always starts fresh.
  - `{ enabled: false }` waits, for example until the player taps "Play together".
  - It leaves when the component unmounts.
- Room fields:
  - `status`: "connecting", "waiting" (no one else yet), "connected" or "error" (`error` says why).
  - `me`: your id. It is the same for this gadget on this phone every time.
  - `peers`: `[{ id, name }]`, everyone else here now; `name` comes from `useRoom({ name })`.
  - `invite`: an https link that opens this gadget in this room. Share it with `ShareLink` or `share({ url })`. It contains the room's secret, so whoever has it can join.
- `useSharedState(room, key, initial)` works like useState for everyone in the room: the latest write wins.
  - Someone who joins later gets the current values from the others.
  - Keep each key under about 3 KB of JSON. Split big state over keys: one per player, per item or per row.
  - Two people setting the same key at once: one write wins. For moves, store whose turn it is and ignore taps out of turn.
- `room.send(data)` sends JSON to everyone now. It's for moments: reactions, sounds, "ding".
  - `useRoomMessages(room, (data, from) => …)` receives them. Your own sends don't come back.
  - People who join later don't get earlier messages.
  - `room.sendFast(data)` is for many updates a second (positions, cursors): keep them small and at most about 20 a second.
  - `send` resolves false and sets `error` when it couldn't send; it never throws.
- Messages are signed, so `from.id` is really who sent them. Anyone with the invite can join and send, so check moves (whose turn, valid cells) on every phone.
- Rooms work while the gadget is open. When it closes, it leaves; the people still in the room keep the state.
- To try it you need two devices: two phones, or a phone and the simulator.
