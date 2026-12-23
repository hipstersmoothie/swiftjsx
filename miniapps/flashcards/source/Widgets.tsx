// The Home Screen widget (manifest.json "widgets"): study without opening the
// app. Tap the card to turn it over, then say whether you knew it; the card
// moves boxes as it does in the app, and the next one comes up.
import {
  VStack, HStack, ZStack, Text, Image, Spacer, RoundedRectangle, Capsule, WidgetButton, defineWidgets, type Color, type WidgetProps,
} from "swiftjsx";
import { startOfTomorrow } from "date-fns";
import { useFlashcards } from "./store";
import { currentStreak, dueCards, today, type Card, type Deck } from "./model";
import type { ThemeName } from "./theme";

const fill = { maxWidth: "infinity", maxHeight: "infinity" } as const;
const round = (size: number, weight: "semibold" | "bold" | "heavy" | "black" = "bold") => ({ size, weight, design: "rounded" }) as const;
const INK = "#1d1730";

/** Each deck's color, light to deep: the table the card lies on. */
const tables: Record<ThemeName, [Color, Color]> = {
  blue: ["#3a72ee", "#2456c4"],
  orange: ["#ec7f22", "#c75f0e"],
  green: ["#239a55", "#157540"],
  purple: ["#8a5ce0", "#6a3fbd"],
  pink: ["#e04a80", "#b92e62"],
  teal: ["#1a90ab", "#0f6c84"],
};

type Shown = { deck: Deck; card: Card; left: number; flipped: boolean };

/** The card on top: the one that was turned over, else the first one due. */
function pick(decks: Deck[], now: number): Shown | undefined {
  const saved = JSON.parse(localStorage.getItem("widget.card") ?? "null") as { id: string; flipped: boolean } | null;
  const piles = decks.map((deck) => ({ deck, due: dueCards(deck, now) })).filter((p) => p.due.length > 0);
  const left = piles.reduce((n, p) => n + p.due.length, 0);
  for (const { deck, due } of piles) {
    const card = due.find((c) => c.id === saved?.id);
    if (card) return { deck, card, left, flipped: saved!.flipped };
  }
  return piles[0] && { deck: piles[0].deck, card: piles[0].due[0], left, flipped: false };
}

function Answer({ knew, wide }: { knew: boolean; wide: boolean }) {
  return (
    <WidgetButton intent={{ action: "answer", args: { knew } }} buttonStyle="plain" accessibilityLabel={knew ? "Got it" : "Again"}>
      <HStack spacing={5} frame={{ maxWidth: "infinity", height: 30 }} background={knew ? "white" : "black/22"} cornerRadius="capsule" foregroundStyle={knew ? INK : "white"}>
        <Image systemName={knew ? "checkmark" : "arrow.counterclockwise"} font={{ size: 13, weight: "heavy" }} />
        {wide ? <Text font={round(14)}>{knew ? "Got it" : "Again"}</Text> : null}
      </HStack>
    </WidgetButton>
  );
}

function CardFace({ shown, size }: { shown: Shown; size: number }) {
  const { card, flipped } = shown;
  return (
    <WidgetButton intent={{ action: "flip" }} buttonStyle="plain" accessibilityLabel={flipped ? card.back : `${card.front}. Turn over`}>
      <ZStack frame={fill} padding={{ top: shown.left > 1 ? 6 : 0 }}>
        {shown.left > 1 ? <RoundedRectangle cornerRadius={16} fill="white/40" padding={{ horizontal: 9 }} offset={{ y: -6 }} /> : null}
        <RoundedRectangle cornerRadius={16} fill={flipped ? "#fff6d6" : "white"} shadow={{ radius: 5, y: 2, color: "#000000/18" }} />
        <VStack spacing={2} padding={10} foregroundStyle={INK}>
          {flipped ? <Text font={round(12, "semibold")} opacity={0.55} lineLimit={1}>{card.front}</Text> : null}
          <Text font={round(size, "heavy")} textAlignment="center" lineLimit={flipped ? 2 : 3} minimumScaleFactor={0.55}>{flipped ? card.back : card.front}</Text>
        </VStack>
      </ZStack>
    </WidgetButton>
  );
}

function Streak({ days }: { days: number }) {
  return (
    <HStack spacing={4} opacity={days ? 1 : 0.65}>
      <Image systemName="flame.fill" font={{ size: 12, weight: "bold" }} />
      <Text font={round(12)}>{days ? `${days} ${days === 1 ? "day" : "days"}` : "Start today"}</Text>
    </HStack>
  );
}

function StudyWidget({ family, date }: WidgetProps) {
  const { decks, streak } = useFlashcards();
  const now = today(date.getTime());
  const shown = pick(decks, now);
  const days = currentStreak(streak, now);

  if (!shown) {
    return (
      <VStack alignment="leading" spacing={4} colorScheme="dark" foregroundStyle="white" frame={{ ...fill, alignment: "topLeading" }}>
        <Image systemName="checkmark.seal.fill" font={{ size: 36, weight: "bold" }} />
        <Spacer />
        <Text font={round(18, "heavy")}>All caught up</Text>
        <Streak days={days} />
      </VStack>
    );
  }

  const answers = <HStack spacing={7}><Answer knew={false} wide={family !== "small"} /><Answer knew wide={family !== "small"} /></HStack>;
  if (family === "small") {
    return (
      <VStack alignment="leading" spacing={8} colorScheme="dark" foregroundStyle="white" frame={fill}>
        {shown.flipped ? null : (
          <HStack spacing={5}>
            <Text font={round(14, "heavy")} lineLimit={1}>{`${shown.left} due`}</Text>
            <Spacer minLength={0} />
            {days ? <Streak days={days} /> : <Image systemName={shown.deck.symbol} font={{ size: 13, weight: "bold" }} />}
          </HStack>
        )}
        <CardFace shown={shown} size={21} />
        {shown.flipped ? answers : null}
      </VStack>
    );
  }

  const total = shown.deck.cards.length;
  const learned = shown.deck.cards.filter((c) => c.due > now).length;
  return (
    <HStack spacing={16} colorScheme="dark" foregroundStyle="white" frame={fill}>
      <VStack alignment="leading" spacing={0} frame={{ width: 96, maxHeight: "infinity", alignment: "topLeading" }}>
        <Text font={round(40, "black")} lineLimit={1}>{shown.left}</Text>
        <Text font={round(13)} padding={{ top: -4 }}>{shown.left === 1 ? "card due" : "cards due"}</Text>
        <Spacer minLength={0} />
        <Text font={round(12, "semibold")} opacity={0.85} lineLimit={1} minimumScaleFactor={0.8}>{shown.deck.name}</Text>
        <ZStack alignment="leading" padding={{ top: 5, bottom: 9 }}>
          <Capsule fill="black/22" frame={{ width: 96, height: 6 }} />
          <Capsule fill="white" frame={{ width: Math.max(6, (learned / total) * 96), height: 6 }} />
        </ZStack>
        <Streak days={days} />
      </VStack>
      <VStack spacing={8} frame={fill}>
        <CardFace shown={shown} size={26} />
        {shown.flipped ? answers : null}
      </VStack>
    </HStack>
  );
}

function Table({ date }: WidgetProps) {
  const shown = pick(useFlashcards((s) => s.decks), today(date.getTime()));
  return <ZStack frame={fill} background={{ gradient: tables[shown?.deck.theme ?? "purple"] ?? tables.purple }} />;
}

/** Runs outside a component: the store's hook reads the same records there. */
function current(store: ReturnType<typeof useFlashcards.getState>) {
  return pick(store.decks, today());
}

export const widgets = defineWidgets({
  study: {
    render: StudyWidget,
    background: Table,
    // More cards come due at midnight.
    timeline: ({ now }) => [{ date: now }, { date: startOfTomorrow() }],
    actions: {
      flip: () => {
        const shown = current(useFlashcards.getState());
        if (shown) localStorage.setItem("widget.card", JSON.stringify({ id: shown.card.id, flipped: !shown.flipped }));
      },
      answer: ({ knew }: { knew: boolean }) => {
        const store = useFlashcards.getState();
        const shown = current(store);
        if (shown?.flipped) store.review(shown.deck.id, shown.card.id, knew);
        // A card you missed is still due: the next one, not the same again.
        const next = pick(useFlashcards.getState().decks.map((d) => ({ ...d, cards: d.cards.filter((c) => c.id !== shown?.card.id) })), today());
        if (next) localStorage.setItem("widget.card", JSON.stringify({ id: next.card.id, flipped: false }));
        else localStorage.removeItem("widget.card");
      },
    },
  },
});
