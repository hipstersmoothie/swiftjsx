# Notifications, haptics and other device features

Notifications need `permissions: ["notifications"]` in the manifest (set_manifest).

```tsx
import { VStack, Button, Text, notifications, haptic, toast } from "swiftjsx";

export default function App() {
  const remind = async () => {
    if (!(await notifications.requestPermission())) return toast("Notifications are off", { systemImage: "bell.slash" });
    await notifications.schedule({ title: "Stretch!", body: "Time to stand up.", seconds: 60 * 30 });
    haptic("success");
    toast("Reminder set for 30 minutes", { systemImage: "bell" });
  };
  return (
    <VStack spacing={16} padding={24}>
      <Text font="title2">Stretch reminder</Text>
      <Button title="Remind me in 30 minutes" buttonStyle="borderedProminent" onPress={() => void remind()} />
    </VStack>
  );
}
```

- `await notifications.requestPermission()` is true when allowed. `notifications.schedule({ title, body, seconds | at: Date })` returns its id (or null); `cancel(id)`.
- `haptic("light" | "medium" | "heavy" | "success" | "warning" | "error" | "selection")`.
- `speech.speak(text)` reads aloud; `useKeepAwake()` keeps the screen on (timers, recipes).
- Clipboard (`permissions: ["clipboard"]` to read): `navigator.clipboard.writeText(text)`, `readText()`.
- Location (`permissions: ["location"]`): `useGeolocation()`.
- `openURL("https://…")` opens a web page.
