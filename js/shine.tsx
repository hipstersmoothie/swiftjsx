// Making a gadget shine in a few lines: color themes, living backdrops, and the
// big pieces that go on them.
//
//   <Stage theme="ocean" scene="waves" level={glasses / 8}>
//     <BigNumber value={glasses} label="of 8 glasses" />
//     <Tally value={glasses} total={8} symbol="drop" />
//     <RoundButton systemImage="plus" label="Add a glass" onPress={add} />
//   </Stage>
//
// `<Backdrop>` alone goes behind anything, also a widget (`background`), where
// it's drawn as it looks at that moment.

import { createContext, useContext, useEffect, useRef, type ComponentProps, type ReactNode } from "react";
import {
  Button, Canvas, Circle, HStack, Image, Rectangle, Text, VStack, WidgetButton, ZStack,
  type CanvasContext, type ColorValue, type Fill, type Modifiers,
} from "./components";
import { useSharedValue, withSequence, withSpring, withTiming } from "./worklets";

// MARK: Themes

/** Colors that go together: a deep or light background, what's drawn on it, and the text and buttons over both. */
export type Theme = {
  /** "dark": light text on a deep background; "light": dark text on a pale one. */
  scheme: "dark" | "light";
  /** The background, top to bottom: three shades of one color, or of neighbors. */
  background: readonly [ColorValue, ColorValue, ColorValue];
  /** What a scene draws (waves, hills), top to bottom. Text stays readable on it. */
  shape: readonly [ColorValue, ColorValue];
  /** Lighter details: the back wave, bubbles, rain. */
  soft: ColorValue;
  text: ColorValue;
  secondary: ColorValue;
  /** A big number's gradient. */
  number: readonly [ColorValue, ColorValue];
  /** The main button, and the symbol on it. */
  accent: ColorValue;
  ink: ColorValue;
  /** One thing to notice: today in a chart, the sun. */
  highlight: ColorValue;
  /** See-through pills and cards. */
  glass: ColorValue;
  /** Behind a list's rows, so their text reads over any scene (`listRowBackground`). */
  row: ColorValue;
};

export type ThemeName = "ocean" | "sunset" | "forest" | "midnight" | "ember" | "candy" | "lavender" | "lemon" | "mint" | "mono";

const dark = { scheme: "dark", text: "#ffffff", secondary: "#ffffff/85", glass: "#ffffff/18", row: "#000000/40" } as const;
const light = { scheme: "light", glass: "#ffffff/55", row: "#ffffff/65" } as const;

/**
 * The built-in themes. Each keeps to one family of color, so its background is a quiet
 * fade and not a mix of hues. Change one with a spread: `{ ...themes.ocean, highlight: "#f472b6" }`.
 */
export const themes: Record<ThemeName, Theme> = {
  ocean: {
    ...dark, background: ["#0a2747", "#0e4272", "#14609b"], shape: ["#186aa4", "#0b3a66"], soft: "#8fd0f5",
    number: ["#ffffff", "#dff2fd"], accent: "#ffffff", ink: "#0b3a66", highlight: "#ffd23f",
  },
  sunset: {
    ...dark, background: ["#4a1d3f", "#8a2c4c", "#b3443b"], shape: ["#7d2440", "#3d1230"], soft: "#ffb58a",
    number: ["#ffffff", "#ffe9dc"], accent: "#fff4ea", ink: "#8a2c4c", highlight: "#ffd166",
  },
  forest: {
    ...dark, background: ["#0d2a22", "#143f32", "#1f5c46"], shape: ["#2a7457", "#0f3328"], soft: "#9fdcbd",
    number: ["#ffffff", "#e2f6ea"], accent: "#f3faee", ink: "#143f32", highlight: "#ffd95a",
  },
  midnight: {
    ...dark, background: ["#090d1c", "#111832", "#1d2850"], shape: ["#2a3868", "#0f1630"], soft: "#aab8ee",
    number: ["#ffffff", "#e3e8fb"], accent: "#fde68a", ink: "#111832", highlight: "#fde68a",
  },
  ember: {
    ...dark, background: ["#1f0f0b", "#4a1a10", "#86301a"], shape: ["#9c3a1f", "#32110b"], soft: "#ffb27a",
    number: ["#ffffff", "#ffe8d6"], accent: "#ffedd9", ink: "#6b2414", highlight: "#ffb938",
  },
  candy: {
    ...dark, background: ["#8f1650", "#b32365", "#c23571"], shape: ["#a01c5a", "#6f0f3d"], soft: "#ffb3d3",
    number: ["#ffffff", "#ffe4f0"], accent: "#ffffff", ink: "#a01c5a", highlight: "#ffe066",
  },
  lavender: {
    ...light, background: ["#f8f6ff", "#efeaff", "#dfd6ff"], shape: ["#cbbdfb", "#b3a0f5"], soft: "#ffffff", text: "#2a1758", secondary: "#2a1758/90",
    number: ["#2a1758", "#3f2a8c"], accent: "#5b3fc4", ink: "#ffffff", highlight: "#c92a78",
  },
  lemon: {
    ...light, background: ["#fffbea", "#fff3c4", "#ffe694"], shape: ["#ffd84f", "#fcc419"], soft: "#ffffff", text: "#43230a", secondary: "#43230a/90",
    number: ["#43230a", "#5c3210"], accent: "#43230a", ink: "#fff3c4", highlight: "#d3321d",
  },
  mint: {
    ...light, background: ["#f3fbf8", "#def5ec", "#c0ead9"], shape: ["#93dcc2", "#66c9a8"], soft: "#ffffff", text: "#0a332a", secondary: "#0a332a/90",
    number: ["#0a332a", "#0f5a48"], accent: "#0f5a48", ink: "#f3fbf8", highlight: "#d92e5b",
  },
  mono: {
    ...dark, background: ["#1f1f22", "#17171a", "#0e0e10"], shape: ["#34343a", "#1a1a1d"], soft: "#c9c9d0",
    number: ["#ffffff", "#e8e8ec"], accent: "#fafafa", ink: "#17171a", highlight: "#facc15",
  },
};

const ThemeContext = createContext<Theme | null>(null);

const resolve = (theme: ThemeName | Theme): Theme => (typeof theme === "string" ? themes[theme] ?? themes.ocean : theme);

/** The colors of the `<Stage>` around this component (ocean's without one). */
export function useTheme(): Theme {
  return useContext(ThemeContext) ?? themes.ocean;
}

// MARK: Backdrops

/**
 * - "glow": the background with a soft light from above.
 * - "waves": water filled up to `level`, which rises with a splash.
 * - "hills": layered hills under a sun as high as `level`.
 * - "stars": a twinkling sky; more stars with a higher `level`.
 * - "bubbles", "rain", "snow": drifting by, more with a higher `level`.
 * - "plain": just the background.
 */
export type Scene = "glow" | "waves" | "hills" | "stars" | "bubbles" | "rain" | "snow" | "plain";

function fillBelow(ctx: CanvasContext, width: number, height: number, top: number, colors: readonly ColorValue[], alpha: number, wave: (x: number) => number) {
  "worklet";
  const gradient = ctx.createLinearGradient(0, top, 0, height);
  gradient.addColorStop(0, colors[0]);
  gradient.addColorStop(1, colors[colors.length - 1]);
  ctx.globalAlpha = alpha;
  ctx.fillStyle = gradient;
  ctx.beginPath();
  ctx.moveTo(0, height);
  for (let x = 0; x < width + 8; x += 8) ctx.lineTo(x, top + wave(x));
  ctx.lineTo(width + 8, height);
  ctx.fill();
  ctx.globalAlpha = 1;
}

function drawScene(ctx: CanvasContext, width: number, height: number, scene: Scene, theme: Theme, level: number, swell: number, time: number) {
  "worklet";
  // The same "random" number every frame for the same i.
  const pick = (i: number, n: number) => {
    const v = Math.sin(i * 127.1 + n * 311.7) * 43758.5453;
    return v - Math.floor(v);
  };
  // A widget is small: thinner waves and fewer things, so it looks like the app from afar.
  const small = Math.min(1, height / 600);
  const many = (most: number) => Math.round(most * (0.35 + 0.65 * level) * (0.4 + 0.6 * small));
  if (scene === "waves") {
    const top = height * (0.88 - 0.6 * level);
    const h = swell * (0.45 + 0.55 * small);
    fillBelow(ctx, width, height, top - h, [theme.soft], 0.35, (x) => Math.sin(x * 0.018 + time * 0.9) * h + Math.sin(x * 0.031 - time * 1.7) * h * 0.3);
    fillBelow(ctx, width, height, top, theme.shape, 1, (x) => Math.sin(x * 0.014 - time * 1.3) * h + Math.sin(x * 0.029 + time * 1.1) * h * 0.3);
  } else if (scene === "hills") {
    const r = Math.min(width, height) * 0.13;
    // To the side and above the middle, where a big number is.
    const x = width * 0.82, y = height * (0.6 - 0.48 * level) + Math.sin(time * 0.5) * 3;
    ctx.fillStyle = theme.scheme === "dark" ? theme.highlight : "#ffffff";
    for (let i = 3; i >= 0; i--) {
      ctx.globalAlpha = i === 0 ? 1 : 0.1;
      ctx.beginPath();
      ctx.circle(x, y, r * (1 + i * (0.35 + Math.sin(time * 0.8) * 0.02)));
      ctx.fill();
    }
    const s = Math.max(0.35, small);
    fillBelow(ctx, width, height, height * 0.64, [theme.soft, theme.shape[0]], 0.3, (px) => Math.sin(px * 0.009 / s + 1) * 34 * s);
    fillBelow(ctx, width, height, height * 0.72, theme.shape, 0.75, (px) => Math.sin(px * 0.012 / s + 3.4) * 26 * s);
    fillBelow(ctx, width, height, height * 0.81, [theme.shape[1], theme.shape[1]], 1, (px) => Math.sin(px * 0.01 / s + 5) * 20 * s);
  } else if (scene === "stars") {
    ctx.fillStyle = theme.scheme === "dark" ? "#ffffff" : theme.accent;
    for (let i = 0, n = many(90); i < n; i++) {
      ctx.globalAlpha = 0.25 + 0.6 * Math.abs(Math.sin(time * (0.4 + pick(i, 3)) + i));
      ctx.beginPath();
      ctx.circle(pick(i, 1) * width, pick(i, 2) * height, 0.7 + pick(i, 4) * 1.5);
      ctx.fill();
    }
  } else if (scene === "bubbles") {
    for (let i = 0, n = many(26); i < n; i++) {
      const r = (6 + pick(i, 4) * 26) * (0.4 + 0.6 * small);
      const y = height + r - ((pick(i, 2) * (height + 2 * r) + time * (14 + pick(i, 3) * 26)) % (height + 2 * r));
      const x = pick(i, 1) * width + Math.sin(time * 0.7 + i) * 9;
      ctx.globalAlpha = 0.22;
      ctx.fillStyle = theme.soft;
      ctx.beginPath();
      ctx.circle(x, y, r);
      ctx.fill();
      ctx.globalAlpha = 0.5;
      ctx.beginPath();
      ctx.circle(x - r * 0.35, y - r * 0.35, r * 0.16);
      ctx.fill();
    }
  } else if (scene === "rain") {
    ctx.strokeStyle = theme.soft;
    ctx.lineCap = "round";
    ctx.lineWidth = 1.6;
    for (let i = 0, n = many(70); i < n; i++) {
      const length = 12 + pick(i, 4) * 16;
      const y = ((pick(i, 2) * (height + 40) + time * (420 + pick(i, 3) * 260)) % (height + 40)) - 30;
      const x = pick(i, 1) * width;
      ctx.globalAlpha = 0.18 + pick(i, 5) * 0.3;
      ctx.beginPath();
      ctx.moveTo(x, y);
      ctx.lineTo(x - length * 0.12, y + length);
      ctx.stroke();
    }
  } else if (scene === "snow") {
    ctx.fillStyle = theme.scheme === "dark" ? "#ffffff" : theme.soft;
    for (let i = 0, n = many(60); i < n; i++) {
      const r = 1.4 + pick(i, 4) * 3.2;
      const y = ((pick(i, 2) * (height + 20) + time * (18 + pick(i, 3) * 34)) % (height + 20)) - 10;
      ctx.globalAlpha = 0.35 + pick(i, 5) * 0.5;
      ctx.beginPath();
      ctx.circle(pick(i, 1) * width + Math.sin(time * 0.6 + i) * 14, y, r);
      ctx.fill();
    }
  }
  ctx.globalAlpha = 1;
}

export type BackdropProps = Modifiers & {
  /** A built-in theme's name or your own colors (default: the Stage's, or "ocean"). */
  theme?: ThemeName | Theme;
  /** What moves in it (default "glow"). */
  scene?: Scene;
  /** 0…1, how far along things are: the water's height, the sun's, how many stars. Changes spring. */
  level?: number;
  /** Hold still (a busy screen, or behind text to read). */
  still?: boolean;
};

/** A living background to the edges, for a screen or a widget's `background`. */
export function Backdrop({ theme, scene = "glow", level = 0.4, still = false, ...props }: BackdropProps) {
  const around = useTheme();
  const colors = theme ? resolve(theme) : around;
  const to = Math.min(1, Math.max(0, level));
  const shown = useSharedValue(to);
  const swell = useSharedValue(9);
  const last = useRef(to);
  useEffect(() => {
    if (last.current === to) return;
    last.current = to;
    shown.set(withSpring(to, { duration: 0.9, bounce: 0.35 }));
    swell.set(withSequence(withTiming(22, { duration: 0.18 }), withSpring(9, { duration: 1.6, bounce: 0.5 })));
  }, [to, shown, swell]);
  return (
    <ZStack ignoresSafeArea accessibilityHidden {...props}>
      <Rectangle fill={{ gradient: colors.background }} ignoresSafeArea />
      {scene === "glow" ? (
        <Rectangle
          fill={{ gradient: [colors.scheme === "dark" ? colors.shape[0] : colors.soft, "clear"], type: "radial", center: "top", endRadius: 420 }}
          opacity={colors.scheme === "dark" ? 0.55 : 0.7}
          ignoresSafeArea
        />
      ) : null}
      {scene === "glow" || scene === "plain" ? null : (
        <Canvas
          continuous={!still}
          ignoresSafeArea
          draw={(ctx, size, time) => {
            "worklet";
            drawScene(ctx, size.width, size.height, scene, colors, shown.get(), swell.get(), time);
          }}
        />
      )}
    </ZStack>
  );
}

/**
 * A whole screen with a look: a `<Backdrop>` behind, its text colors and theme
 * for everything inside. Children are stacked in the middle, filling the safe
 * area (`spacing`, `alignment`); put `<Spacer />`s between them to spread out.
 */
export function Stage({
  theme = "ocean", scene, level, still, spacing = 12, alignment, padding = { horizontal: 24, vertical: 16 }, children, ...props
}: BackdropProps & { spacing?: number; alignment?: "leading" | "center" | "trailing"; children?: ReactNode }) {
  const colors = resolve(theme);
  return (
    <ThemeContext.Provider value={colors}>
      <ZStack colorScheme={colors.scheme} foregroundStyle={colors.text} {...props}>
        <Backdrop scene={scene} level={level} still={still} />
        <VStack spacing={spacing} alignment={alignment} padding={padding} frame={{ maxWidth: "infinity", maxHeight: "infinity" }}>
          {children}
        </VStack>
      </ZStack>
    </ThemeContext.Provider>
  );
}

// MARK: What goes on them

/** A small shadow that keeps text readable where a wave or a hill passes behind it. */
const lift = (theme: Theme) => ({ radius: 5, y: 1, color: theme.scheme === "dark" ? "#000000/35" : "#ffffff/60" }) as const;

/** The one number the screen is about, huge; it rolls when it changes. `value` may be text ("$420", "3:20"). */
export function BigNumber({ value, label, size = 140, theme, ...props }: Modifiers & {
  value: number | string;
  /** Under it, small: what it counts. */
  label?: string;
  size?: number;
  theme?: ThemeName | Theme;
}) {
  const around = useTheme();
  const colors = theme ? resolve(theme) : around;
  return (
    <VStack spacing={0} accessibilityElement="combine" {...props}>
      <Text
        font={{ size, weight: "black", design: "rounded" }}
        monospacedDigit
        lineLimit={1}
        minimumScaleFactor={0.4}
        contentTransition="numericText"
        animation="spring"
        foregroundStyle={{ gradient: colors.number }}
        shadow={{ radius: size / 14, y: size / 40, color: colors.scheme === "dark" ? "#000000/18" : "#000000/6" }}
      >
        {String(value)}
      </Text>
      {label ? (
        <Text font={{ size: Math.max(12, Math.round(size / 6.5)), weight: "bold", design: "rounded" }} foregroundStyle={colors.text} shadow={lift(colors)}>
          {label}
        </Text>
      ) : null}
    </VStack>
  );
}

/**
 * The screen's main button: round, big, one symbol. `quiet` for the ones next
 * to it (undo, settings). In a widget, give it an `intent` instead of `onPress`.
 */
export function RoundButton({ systemImage, label, onPress, intent, quiet = false, size = quiet ? 54 : 88, disabled, theme, ...props }: Modifiers & {
  systemImage: string;
  /** What it does, for VoiceOver ("Add a glass"). */
  label: string;
  onPress?: () => void;
  intent?: ComponentProps<typeof WidgetButton>["intent"];
  quiet?: boolean;
  size?: number;
  theme?: ThemeName | Theme;
}) {
  const around = useTheme();
  const colors = theme ? resolve(theme) : around;
  const face = (
    <ZStack frame={{ width: size, height: size }} opacity={disabled ? 0.5 : 1}>
      <Circle fill={quiet ? colors.glass : colors.accent} shadow={quiet ? undefined : { radius: size / 6, y: size / 12, color: "#000000/25" }} />
      <Image systemName={systemImage} font={{ size: size * 0.42, weight: "heavy" }} foregroundStyle={quiet ? colors.text : colors.ink} />
    </ZStack>
  );
  if (intent) return <WidgetButton intent={intent} buttonStyle="plain" accessibilityLabel={label} {...props}>{face}</WidgetButton>;
  return <Button buttonStyle="plain" onPress={onPress ?? (() => {})} disabled={disabled} accessibilityLabel={label} {...props}>{face}</Button>;
}

/** A see-through capsule: a status ("4 days in a row"), or with `onPress` a small second action. */
export function Pill({ label, systemImage, onPress, theme, children, ...props }: Modifiers & {
  label?: string;
  systemImage?: string;
  onPress?: () => void;
  theme?: ThemeName | Theme;
  /** After the label (a ticking `<Text date>`). */
  children?: ReactNode;
}) {
  const around = useTheme();
  const colors = theme ? resolve(theme) : around;
  const face = (
    <HStack spacing={7} padding={{ horizontal: 15, vertical: 9 }} background={colors.glass} cornerRadius="capsule" foregroundStyle={colors.text} font="subheadline" fontWeight="semibold">
      {systemImage ? <Image systemName={systemImage} /> : null}
      {label ? <Text>{label}</Text> : null}
      {children}
    </HStack>
  );
  return onPress ? <Button buttonStyle="plain" onPress={onPress} {...props}>{face}</Button> : <HStack {...props}>{face}</HStack>;
}

/** `value` of `total` as a row of symbols that fill in ("drop" shows drop and drop.fill). Up to about ten. */
export function Tally({ value, total, symbol = "circle", size = 20, theme, ...props }: Modifiers & {
  value: number;
  total: number;
  /** An SF Symbol that also has a ".fill". */
  symbol?: string;
  size?: number;
  theme?: ThemeName | Theme;
}) {
  const around = useTheme();
  const colors = theme ? resolve(theme) : around;
  return (
    <HStack spacing={size * 0.4} accessibilityLabel={`${value} of ${total}`} accessibilityElement="ignore" {...props}>
      {Array.from({ length: total }, (_, i) => (
        <Image
          key={i}
          systemName={i < value ? `${symbol}.fill` : symbol}
          font={{ size, weight: "semibold" }}
          foregroundStyle={colors.text as Fill}
          opacity={i < value ? 1 : 0.5}
          scale={i < value ? 1 : 0.85}
          animation="bouncy"
        />
      ))}
    </HStack>
  );
}
