// 2048: slide numbered tiles on a 4×4 (or 5×5, 6×6) grid; equal tiles merge.
// Swipe on the board (direction-locked, main-thread worklets) or use the
// arrow buttons. Tiles slide to their cells (stable ids → animated offsets),
// merged tiles pop, new tiles grow in. Score with floating "+N", best score,
// one-step undo, a move counter and a clock that pauses in the background.
// Games, bests and stats per size persist with zustand + localStorage.
import { useRef, useState } from "react";
import {
  Navigator, useNavigation, Screen, ToolbarItem, VStack, HStack, Text, Image, Spacer, Button, Menu, Picker, Divider, Label,
  ConfirmationDialog, haptic, useSharedValue, withSpring, withTiming, withSequence, playNotes, playSound, celebrate,
} from "swiftjsx";
import type { Direction } from "./game";
import { useGame, useSlot, useGameClock, BOARD_SIZES, type BoardSize } from "./store";
import { BoardArea } from "./Board";
import { ScoreBox, Clock, Stat, GameButton, EndCard, GAIN_MS, type Gain } from "./ui";
import { StatsScreen } from "./StatsScreen";
import { palette, PAGE_FILL, SETTLE_MS } from "./theme";

/** A merge's note: each doubling climbs a pentatonic scale, so bigger merges ring higher. */
function mergeNote(value: number) {
  const step = Math.max(0, Math.round(Math.log2(value)) - 2);
  const scale = [0, 2, 4, 7, 9];
  return 60 + 12 * Math.floor(step / 5) + scale[step % 5];
}

export function Game2048App() {
  return (
    <Navigator>
      <GameScreen />
    </Navigator>
  );
}

const ARROWS: { direction: Direction; icon: string }[] = [
  { direction: "left", icon: "arrow.left" },
  { direction: "up", icon: "arrow.up" },
  { direction: "down", icon: "arrow.down" },
  { direction: "right", icon: "arrow.right" },
];

/** Points the board bumps toward a direction that doesn't move anything. */
const BUMP = 6;

const KEY_DIRECTIONS: Record<string, Direction> = { ArrowUp: "up", ArrowDown: "down", ArrowLeft: "left", ArrowRight: "right" };

function GameScreen() {
  const nav = useNavigation();
  const size = useGame((s) => s.size);
  const since = useGame((s) => s.clockSince);
  const { game, previous, stats } = useSlot();
  const [gains, setGains] = useState<Gain[]>([]);
  const [confirmingNew, setConfirmingNew] = useState(false);
  const nextGain = useRef(0);
  // The board's lean: the drag worklets write it, and so does a blocked move here.
  const nudge = useSharedValue({ x: 0, y: 0 });

  const showingWin = game.won && !game.keepPlaying && !game.over;
  const blocked = game.over || showingWin;
  useGameClock(game.moves > 0 && !blocked, game.id);

  const swipe = (direction: Direction) => {
    const result = useGame.getState().move(direction);
    if (!result) return;
    if (!result.moved) {
      // Nothing moves that way: bump the board toward it and back.
      const x = direction === "left" ? -BUMP : direction === "right" ? BUMP : 0;
      const y = direction === "up" ? -BUMP : direction === "down" ? BUMP : 0;
      nudge.set(withTiming({ x, y }, { duration: 0.06, easing: "easeOut" }));
      setTimeout(() => nudge.set(withSpring({ x: 0, y: 0 }, { duration: 0.3, bounce: 0.5 })), 60);
      haptic("rigid");
      return;
    }
    if (result.reachedWin) haptic("success");
    else if (result.ended) haptic("error");
    else if (result.merges > 0) haptic(result.merges > 1 ? "medium" : "light");

    // Sound: a soft slide, and a note per merge (a chord when several merge at once).
    // This move's merged tiles: the newest ids (the spawned tile comes after them).
    const firstNew = result.game.nextId - result.merges - 1;
    const merged = result.game.tiles.filter((t) => t.origin === "merge" && t.id >= firstNew).map((t) => t.value).sort((a, b) => a - b);
    if (merged.length > 0) {
      playNotes(merged.slice(-3).map((value, i) => ({ note: mergeNote(value), time: i * 0.045 })), { instrument: "marimba", volume: 0.55, duration: 0.5 });
      const biggest = merged[merged.length - 1];
      // A big merge thumps the board.
      if (biggest >= 128) {
        const kick = Math.min(10, 3 + Math.log2(biggest) - 7);
        nudge.set(withSequence(withTiming({ x: 0, y: kick }, { duration: 0.05 }), withSpring({ x: 0, y: 0 }, { duration: 0.35, bounce: 0.6 })));
      }
    } else {
      playSound("whoosh", { volume: 0.12, pitch: 1.6 });
    }
    if (result.reachedWin) {
      playNotes([{ note: "C5" }, { note: "E5", time: 0.1 }, { note: "G5", time: 0.2 }, { note: "C6", time: 0.3, duration: 0.8 }], { instrument: "bell", volume: 0.7 });
      celebrate();
    } else if (result.ended) {
      playSound("error", { volume: 0.5 });
    }

    if (result.gained > 0) {
      const id = ++nextGain.current;
      setGains((g) => [...g, { id, amount: result.gained }]);
      setTimeout(() => setGains((g) => g.filter((x) => x.id !== id)), GAIN_MS);
    }
    const { id, moves } = result.game;
    setTimeout(() => useGame.getState().settle(id, moves), SETTLE_MS);
  };

  const startNewGame = () => {
    setGains([]);
    useGame.getState().newGame();
  };
  // Only ask when there's a game in progress to lose.
  const askNewGame = () => {
    if (game.moves === 0 || game.over) startNewGame();
    else setConfirmingNew(true);
  };
  const undo = () => useGame.getState().undo();

  const best = Math.max(stats.bestScore, game.score);
  const overlay = game.over ? (
    <EndCard kind="over" score={game.score} canUndo={previous !== null} onPrimary={startNewGame} onSecondary={undo} />
  ) : showingWin ? (
    <EndCard kind="won" score={game.score} canUndo={false} onPrimary={() => useGame.getState().keepPlaying()} onSecondary={startNewGame} />
  ) : null;

  return (
    <Screen title="2048" titleDisplayMode="inline">
      <ToolbarItem placement="topBarLeading">
        <Button onPress={() => nav.push(<StatsScreen />)} accessibilityLabel="Statistics" accessibilityIdentifier="show-stats">
          <Image systemName="chart.bar.xaxis" />
        </Button>
      </ToolbarItem>
      <ToolbarItem placement="primaryAction">
        <Menu systemImage="square.grid.3x3" accessibilityLabel="Board size" accessibilityIdentifier="size-menu">
          <Picker
            label="Board size"
            value={String(size)}
            onChange={(value) => {
              setGains([]);
              useGame.getState().setSize(Number(value) as BoardSize);
            }}
            options={BOARD_SIZES.map((n) => ({ value: String(n), label: `${n} × ${n}` }))}
            pickerStyle="inline"
          />
          <Divider />
          <Button onPress={askNewGame}>
            <Label title="New Game" systemImage="arrow.counterclockwise" />
          </Button>
        </Menu>
      </ToolbarItem>

      <VStack
        spacing={14}
        padding={{ horizontal: 16, top: 8, bottom: 12 }}
        frame={{ maxWidth: "infinity", maxHeight: "infinity" }}
        background={PAGE_FILL}
        preferredColorScheme="dark"
        // Arrow keys on a hardware keyboard (iPad, Mac).
        keys={Object.keys(KEY_DIRECTIONS)}
        onKeyPress={({ key }) => {
          if (!blocked) swipe(KEY_DIRECTIONS[key]);
        }}
      >
        <HStack spacing={8}>
          <VStack alignment="leading" spacing={0}>
            <Text font={{ size: 46, weight: "black", design: "rounded" }} foregroundStyle={{ gradient: ["#FFE27A", "#FF5DBE", "#7563FF"], start: "leading", end: "trailing" }}
              shadow={{ radius: 12, color: "#FF5DBE80" }} accessibilityTraits="header">
              2048
            </Text>
            <Text font={{ size: 13, weight: "medium" }} foregroundStyle={palette.subtext}>
              {`${size} × ${size} · get to the 2048 tile`}
            </Text>
          </VStack>
          <Spacer />
          <ScoreBox label="SCORE" value={game.score} identifier="score" gains={gains} />
          <ScoreBox label="BEST" value={best} identifier="best-score" />
        </HStack>

        <HStack spacing={14}>
          <Stat icon="arrow.up.and.down.and.arrow.left.and.right" accessibilityIdentifier="moves" label={`${game.moves} moves`}>
            {String(game.moves)}
          </Stat>
          <Clock elapsedMs={game.elapsedMs} since={since} />
          <Spacer />
          <GameButton
            icon="arrow.uturn.backward"
            onPress={undo}
            disabled={previous === null}
            accessibilityLabel="Undo"
            accessibilityIdentifier="undo"
          />
          <GameButton title="New Game" onPress={askNewGame} accessibilityIdentifier="new-game">
            <ConfirmationDialog
              isPresented={confirmingNew}
              onDismiss={() => setConfirmingNew(false)}
              title="Start a new game?"
              message={`Your current game (${game.score} points) will be lost.`}
            >
              <Button title="New Game" role="destructive" onPress={startNewGame} />
              <Button title="Keep Playing" role="cancel" onPress={() => {}} />
            </ConfirmationDialog>
          </GameButton>
        </HStack>

        <BoardArea game={game} nudge={nudge} enabled={!blocked} onSwipe={swipe} overlay={overlay} />

        <HStack spacing={10}>
          {ARROWS.map(({ direction, icon }) => (
            <GameButton
              key={direction}
              icon={icon}
              width={58}
              height={44}
              onPress={() => swipe(direction)}
              disabled={blocked}
              accessibilityLabel={`Move ${direction}`}
              accessibilityIdentifier={`move-${direction}`}
            />
          ))}
        </HStack>
      </VStack>
    </Screen>
  );
}

// The mini-app's root component (the host renders it).
export default Game2048App;
