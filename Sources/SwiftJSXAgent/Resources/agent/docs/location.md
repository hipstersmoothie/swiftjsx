# Where the person is

Needs `permissions: ["location"]` (set_manifest). iOS asks the first time.

```tsx
import { useState } from "react";
import { VStack, Text, Button, ProgressView, ContentUnavailable, useGeolocation, usePersistentState } from "swiftjsx";

type Place = { lat: number; lon: number };

export default function App() {
  // The last place, so there's something to show at once (and without a signal).
  const [last, setLast] = usePersistentState<Place | null>("place", null);
  const [asked, setAsked] = useState(false);
  const { position, error } = useGeolocation({ enabled: asked || last !== null });
  const here = position ? { lat: position.coords.latitude, lon: position.coords.longitude } : last;
  if (position && (last === null || Math.abs(last.lat - position.coords.latitude) + Math.abs(last.lon - position.coords.longitude) > 0.01)) setLast(here);
  if (here) return <Text>{`${here.lat.toFixed(2)}, ${here.lon.toFixed(2)}`}</Text>;
  if (error) {
    return (
      <ContentUnavailable systemImage="location.slash" title="Location is off" description="Turn it on for gadg.at in the Settings app, under Privacy & Security > Location Services." />
    );
  }
  if (asked) return <ProgressView />;
  return (
    <VStack spacing={12} padding={24}>
      <Text textAlignment="center">See the sunset times where you are.</Text>
      <Button title="Use My Location" systemImage="location" buttonStyle="borderedProminent" onPress={() => setAsked(true)} />
    </VStack>
  );
}
```

- `useGeolocation({ enabled, enableHighAccuracy })` gives `{ position, error }`, both null until it knows; `position.coords` has `latitude`, `longitude`, `accuracy` (m), `speed`, `heading`, `altitude`. `error.code` 1: the person said no; 2: no fix; 3: timed out.
- Once, on a tap: `navigator.geolocation.getCurrentPosition(onPosition, onError)`.
- Widgets, actions and background work can't ask for it: save the last place (above) and read it there with `localStorage`.
- There's no built-in name for a place. Open-Meteo is free with no key: weather and sunrise by coordinates at `api.open-meteo.com`, and coordinates for a town's name at `geocoding-api.open-meteo.com` (both in `network`). Let the person type a town when location is off.
- While you're building, the preview may have no location: check that the "off" and "waiting" screens look right, and don't treat them as a bug.
