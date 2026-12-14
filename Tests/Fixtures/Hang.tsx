// A guest that hangs (GuestTests.swift): renders, then loops forever when
// "hang" is pressed. The host and other guests must carry on.
import { useState } from "react";
import { render, VStack, Text, Button } from "swiftjsx";

function App() {
  const [count, setCount] = useState(0);
  return (
    <VStack>
      <Text>{`count ${count}`}</Text>
      <Button title="tap" onPress={() => setCount((c) => c + 1)} />
      <Button
        title="hang"
        onPress={() => {
          for (;;) {}
        }}
      />
      <Button
        title="throw"
        onPress={() => {
          throw new Error("guest blew up");
        }}
      />
    </VStack>
  );
}

render(<App />);
