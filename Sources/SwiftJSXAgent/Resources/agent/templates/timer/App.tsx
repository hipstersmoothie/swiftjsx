import { useState } from "react";
import {
  Navigator, Screen, VStack, HStack, Text, Button, Chip, ZStack, ProgressRing,
  useNow, useKeepAwake, notifications, haptic, format,
} from "swiftjsx";

const PRESETS = [60, 3 * 60, 5 * 60, 10 * 60];

// Needs "notifications" in the manifest's permissions for the alert when it ends.
export default function App() {
  const [length, setLength] = useState(3 * 60);
  const [endsAt, setEndsAt] = useState<number | null>(null);
  const [notificationId, setNotificationId] = useState<string | null>(null);
  const now = useNow("second", { active: endsAt != null });
  useKeepAwake(endsAt != null);

  const left = endsAt != null ? Math.max(0, Math.ceil((endsAt - now) / 1000)) : length;
  if (endsAt != null && left === 0) {
    setEndsAt(null);
    haptic("success");
  }

  const start = async () => {
    setEndsAt(Date.now() + length * 1000);
    if (await notifications.requestPermission()) {
      setNotificationId(await notifications.schedule({ title: "Time's up", body: format.duration(length), seconds: length }));
    }
  };
  const stop = () => {
    setEndsAt(null);
    if (notificationId) void notifications.cancel(notificationId);
  };

  return (
    <Navigator>
      <Screen title="Timer">
        <VStack spacing={32} padding={24}>
          <ZStack frame={{ width: 240, height: 240 }}>
            <ProgressRing value={left / length} />
            <Text font={{ size: 56, weight: "light", design: "rounded" }} monospacedDigit>{format.duration(left)}</Text>
          </ZStack>
          <HStack spacing={8}>
            {PRESETS.map((seconds) => (
              <Chip key={seconds} label={format.duration(seconds)} selected={seconds === length}
                onPress={() => { if (endsAt == null) setLength(seconds); }} />
            ))}
          </HStack>
          {endsAt == null
            ? <Button title="Start" buttonStyle="borderedProminent" onPress={() => void start()} />
            : <Button title="Stop" role="destructive" buttonStyle="bordered" onPress={stop} />}
        </VStack>
      </Screen>
    </Navigator>
  );
}
