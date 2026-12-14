// Prefetches an image from its declared host and one from a host it didn't
// declare (GuestTests.swift): the second is refused without loading.
import { useEffect, useState } from "react";
import { render, Text, prefetchImage } from "swiftjsx";

function App() {
  const [result, setResult] = useState("loading");
  useEffect(() => {
    const tracker = prefetchImage("https://tracker.test/pixel.png").then(String, () => "refused");
    void Promise.all([prefetchImage("https://mock.test/pixel.png"), tracker]).then(([mine, other]) =>
      setResult(`mine ${mine} tracker ${other}`),
    );
  }, []);
  return <Text>{result}</Text>;
}

render(<App />);
