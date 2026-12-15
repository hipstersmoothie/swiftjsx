# Photos, camera, contacts, calendar, Health

Prefer the system pickers: they need no permission, because the person picks exactly what the app gets.

| Free (system sheet) | Needs a permission (set_manifest `permissions`) |
|---|---|
| `pickPhotos({ limit })`, `pickPhoto()` | `takePhoto()`, `<CameraView>`: "camera" |
| `pickContact()` | `savePhoto(uri)`: "photos" |
| `addEvent({ title, start, end, location, notes })` | `getContacts({ name })`: "contacts" |
| | `getEvents({ start, end })`: "calendar" |
| | `health.*`: "health" |

```tsx
import { useState } from "react";
import { Button, Image, VStack, pickPhoto, addEvent, type Photo } from "swiftjsx";

export default function App() {
  const [photo, setPhoto] = useState<Photo | null>(null);
  return (
    <VStack spacing={12} padding={16}>
      {photo && <Image src={photo.uri} resizable aspectRatio={photo.width / photo.height} contentMode="fit" cornerRadius={12} />}
      <Button title="Choose a Photo" systemImage="photo" onPress={async () => setPhoto(await pickPhoto())} />
      <Button title="Add to Calendar" onPress={() => addEvent({ title: "Dinner", start: new Date(Date.now() + 86400000) })} />
    </VStack>
  );
}
```

- Photos are `{ uri, width, height }` with a JPEG `data:` URL (`maxSize` 1600 by default): show with `<Image src={photo.uri}>`. They're big strings: keep a few in state; don't put many in records.
- Camera: `takePhoto()` opens the system camera. For a live view, `<CameraView facing="back" />` (give it a frame) and `await ref.current!.capturePhoto()` with `const ref = useRef<HostInstance>(null)`. The simulator has no camera: handle the rejection and show it.
- Contacts: `{ name, givenName, familyName, phones: [{ label, number }], emails: [{ label, address }], birthday? }`.
- Calendar: `addEvent` resolves "saved" or "cancelled". `getEvents` gives `{ title, start, end, allDay, calendar, color?, location? }` (ISO strings).
- Health (`import { health } from "swiftjsx"`):
  - `await health.total("steps")` (today so far; `{ start, end }` for another range), `health.daily("steps", { start: weekAgo })` → `[{ date: "YYYY-MM-DD", value }]` for charts.
  - Amounts: steps, activeEnergy (kcal), distance (m), flights, water (mL). Measurements (averaged): heartRate, restingHeartRate, bodyMass (kg).
  - `health.samples("sleep")` → `[{ start, end, stage }]`; `health.workouts()` → `[{ activity, minutes, energy?, distance? }]`.
  - `health.save("water", 250)`, `health.save("bodyMass", 72.5)`, `health.save("mindful", 10)`.
  - Health never says if the person said no to reading: you get zeros. Show "No data: allow it in Settings › Health › Data Access" instead of a blank screen.
- Every call can reject (cancelled permission, no camera): catch and show a message.
