import { useState } from "react";
import { VStack, HStack, Text, Button, ShareLink, ProgressView, Spacer, useRoom, useSharedState, useRoomMessages, playSound, celebrate } from "swiftjsx";

type Mark = "X" | "O" | "";
type Game = { cells: Mark[]; x: string | null; o: string | null; turn: "X" | "O" };

const fresh: Game = { cells: Array(9).fill(""), x: null, o: null, turn: "X" };
const lines = [[0, 1, 2], [3, 4, 5], [6, 7, 8], [0, 3, 6], [1, 4, 7], [2, 5, 8], [0, 4, 8], [2, 4, 6]];

function winner(cells: Mark[]): Mark {
  for (const [a, b, c] of lines) if (cells[a] && cells[a] === cells[b] && cells[a] === cells[c]) return cells[a];
  return "";
}

export default function App() {
  // Joins the invite this gadget was opened with, or starts a new room.
  const room = useRoom();
  const [game, setGame] = useSharedState<Game>(room, "game", fresh);
  const [reaction, setReaction] = useState("");
  useRoomMessages(room, (data) => {
    if (typeof data?.emoji === "string") {
      setReaction(data.emoji);
      playSound("pop");
    }
  });

  // The first two people to tap a cell become X and O.
  const mine: "X" | "O" | null = game.x === room.me ? "X" : game.o === room.me ? "O" : null;
  const won = winner(game.cells);
  const full = game.cells.every((c) => c);

  const play = (i: number) => {
    if (game.cells[i] || won || !room.me) return;
    let next = { ...game };
    if (!mine) {
      if (game.turn === "X" && !game.x) next.x = room.me;
      else if (game.turn === "O" && !game.o) next.o = room.me;
      else return;
    } else if (mine !== game.turn) return;
    const cells = [...next.cells];
    cells[i] = next.turn;
    next = { ...next, cells, turn: next.turn === "X" ? "O" : "X" };
    setGame(next);
    playSound("tap");
    if (winner(cells)) celebrate("confetti");
  };

  if (room.status === "error") {
    return <Text padding={24} foregroundStyle="red">{room.error}</Text>;
  }
  if (room.status === "connecting") {
    return <ProgressView padding={24}>Starting a room…</ProgressView>;
  }

  const status = won ? `${won} wins!` : full ? "It's a draw" : mine ? (mine === game.turn ? "Your turn" : "Their turn") : `${game.turn} to play`;

  return (
    <VStack spacing={20} padding={24}>
      <Text font="largeTitle" fontWeight="bold">Tic-tac-toe</Text>
      <Text font="title3" foregroundStyle="secondary">
        {room.peers.length ? `Playing with ${room.peers.length} other${room.peers.length > 1 ? "s" : ""}` : "Waiting for a friend…"}
      </Text>
      {room.invite ? (
        <ShareLink url={room.invite} message="Play tic-tac-toe with me">
          <Text>Invite a friend</Text>
        </ShareLink>
      ) : null}
      <VStack spacing={8}>
        {[0, 1, 2].map((row) => (
          <HStack key={row} spacing={8}>
            {[0, 1, 2].map((col) => {
              const i = row * 3 + col;
              return (
                <Button key={i} onPress={() => play(i)} buttonStyle="bordered" frame={{ width: 84, height: 84 }}>
                  <Text font="largeTitle" fontWeight="heavy" foregroundStyle={game.cells[i] === "X" ? "indigo" : "orange"}>
                    {game.cells[i] || " "}
                  </Text>
                </Button>
              );
            })}
          </HStack>
        ))}
      </VStack>
      <Text font="title2" fontWeight="semibold">{status}</Text>
      <HStack spacing={12}>
        {["👏", "😂", "😱", "🔥"].map((emoji) => (
          <Button key={emoji} title={emoji} onPress={() => { setReaction(emoji); void room.send({ emoji }); }} />
        ))}
      </HStack>
      {reaction ? <Text font="largeTitle">{reaction}</Text> : null}
      <Spacer />
      <Button title="New game" onPress={() => setGame(fresh)} />
    </VStack>
  );
}
