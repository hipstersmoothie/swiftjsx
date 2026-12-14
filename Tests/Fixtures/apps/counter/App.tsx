import { useState } from "react";
import { Button, Text, VStack } from "swiftjsx";
import { create } from "zustand";
import { Label } from "./Label";

const useTaps = create<{ taps: number; tap(): void }>((set) => ({
  taps: 0,
  tap: () => set((state) => ({ taps: state.taps + 1 })),
}));

export function App() {
  const [count, setCount] = useState(0);
  const taps = useTaps((state) => state.taps);
  const tap = useTaps((state) => state.tap);
  return (
    <VStack>
      <Label count={count} />
      <Text>{`Taps: ${taps}`}</Text>
      <Button title="Add" onPress={() => { setCount(count + 1); tap(); }} />
      <Button title="Crash" onPress={crash} />
    </VStack>
  );
}

function crash() {
  throw new Error("Crashed on purpose"); // GuestCompilerTests expects this on line 26
}
