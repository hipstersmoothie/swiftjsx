# Motion polish: celebrations, particles, hero transitions, animated text, Lottie

```tsx
import { useState } from "react";
import { VStack, ZStack, Text, Button, RoundedRectangle, ParticleView, Lottie, celebrate, withAnimation } from "swiftjsx";

export default function App() {
  const [open, setOpen] = useState(false);
  return (
    <ZStack>
      <ParticleView preset="snow" ignoresSafeArea />
      <VStack spacing={20} padding={24}>
        <Text font="largeTitle" fontWeight="bold" textEffect={{ type: "wave" }}>Streak: 7 days</Text>
        {open
          ? <RoundedRectangle matchedId="card" fill="indigo" cornerRadius={28} frame={{ maxWidth: "infinity", height: 360 }}
              onTapGesture={() => withAnimation("spring", () => setOpen(false))} />
          : <RoundedRectangle matchedId="card" fill="indigo" cornerRadius={14} frame={{ width: 120, height: 80 }}
              onTapGesture={() => withAnimation("spring", () => setOpen(true))} />}
        <Lottie src="https://assets.example.com/check.json" loop={false} frame={{ width: 120, height: 120 }} />
        <Button title="I did it" onPress={() => celebrate("confetti")} />
      </VStack>
    </ZStack>
  );
}
```

- `celebrate(preset?, { emoji })` fires a full-screen burst over everything and clears itself after a few seconds. Use it for wins, streaks and finished tasks: `celebrate()` (confetti), `celebrate("fireworks")`, `celebrate("hearts")`, `celebrate("confetti", { emoji: "🎉" })`.
- `<ParticleView>` is a see-through particle layer that touches pass through. Put it in a ZStack, `overlay` or `background`.
  - `preset`: "confetti", "sparkles", "fireworks", "hearts", "snow", "rain", "bubbles", "fire", "smoke", "explosion".
  - `emoji` makes each particle an emoji ("🌸", "⭐️", "🍂"); `size` sets its points. `color` / `colors` tint the others.
  - `origin`: "top", "center", "bottom" or `[x, y]` from 0 to 1.
  - It emits all the time (`emitting={false}` pauses it), or give `burst={hits} count={40}`: 40 particles each time `hits` changes (bump a counter). Without `count`, `burst={n}` fires n.
  - `birthRate` and `speed` scale the preset.
- Hero transitions: give the view in both states the same `matchedId` and change state inside `withAnimation`. The view grows and moves from one place to the other (a thumbnail into a full card, a tab underline sliding). Only one view with a given id should be on screen at a time.
- `textEffect` on a Text animates its letters: `{ type: "wave" | "bounce" | "shimmer" | "jitter" | "rainbow" | "typewriter" | "fadeIn", speed, amount, duration }`.
  - "typewriter" and "fadeIn" reveal the text over `duration` seconds, again whenever the text changes.
  - The others loop. `speed` 2 is twice as fast; `amount` scales how far letters move.
- `<Lottie src>` plays a Lottie animation from an https URL to its .json. The host must be in the manifest's `"network"`; otherwise `onError` gets the reason.
  - It loops by default. `loop={false}` plays once and calls `onFinish`.
  - `playing={false}` pauses; `progress` 0…1 scrubs it (from state or a Slider); `speed` 2 is twice as fast.
  - Give it a `frame`. LottieFiles (lottiefiles.com) has free animations; copy the "Lottie JSON" URL.
- For particles inside a game or 3D scene, use the scene's own particles (docs "games" and "3d").
