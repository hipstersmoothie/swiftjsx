import { useEffect, useState } from "react";
import { render, Text } from "swiftjsx";

// Busy, then starts a request: closed while it's busy, the request comes just after the
// engine let go of its network session (GuestTests.swift).
function busyThenFetch() {
  const end = Date.now() + 60;
  while (Date.now() < end);
  fetch("https://mock.test/json").catch(() => {});
}

function App() {
  const [ready, setReady] = useState(false);
  useEffect(() => {
    // The first request makes the session.
    void fetch("https://mock.test/json").then(() => {
      setReady(true);
      setTimeout(busyThenFetch, 30);
    });
  }, []);
  return <Text>{ready ? "ready" : "loading"}</Text>;
}

render(<App />);
