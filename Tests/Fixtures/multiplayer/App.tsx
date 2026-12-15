import { useState } from "react";
import { VStack, Text, Button, useRoom, useSharedState, useRoomMessages } from "swiftjsx";

export default function App() {
  const room = useRoom({ name: "player" });
  const [count, setCount] = useSharedState(room, "count", 0);
  const [last, setLast] = useState("");
  useRoomMessages(room, (data, from) => setLast(`${data.text} from ${from.name}`));
  return (
    <VStack>
      <Text>{"status " + room.status}</Text>
      <Text>{"invite " + (room.invite ?? "")}</Text>
      <Text>{"peers " + room.peers.map((p) => p.name).join(",")}</Text>
      <Text>{"count " + count}</Text>
      <Text>{"last " + last}</Text>
      <Text>{"error " + (room.error ?? "")}</Text>
      <Button title="Add" onPress={() => setCount((c) => c + 1)} />
      <Button title="Wave" onPress={() => void room.send({ text: "wave" })} />
    </VStack>
  );
}
