// Counts its own launches in localStorage and AsyncStorage (GuestTests.swift):
// two guests must not see each other's counts.
import { useEffect, useState } from "react";
import { render, Text, AsyncStorage } from "swiftjsx";

const local = Number(localStorage.getItem("launches") ?? 0) + 1;
localStorage.setItem("launches", String(local));

function App() {
  const [async, setAsync] = useState<number | null>(null);
  useEffect(() => {
    void (async () => {
      const count = Number((await AsyncStorage.getItem("launches")) ?? 0) + 1;
      await AsyncStorage.setItem("launches", String(count));
      setAsync(count);
    })();
  }, []);
  return <Text>{async == null ? "loading" : `local ${local} async ${async}`}</Text>;
}

render(<App />);
