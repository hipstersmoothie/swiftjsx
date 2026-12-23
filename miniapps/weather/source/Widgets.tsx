// The Home Screen widget (manifest.json "widgets"): the sky and the temperature
// now, the hours ahead as a curve, and on the large one, the next days. The
// timeline fetches the forecast first (the last one kept, for when there's no
// connection) and gives an entry an hour. The button goes to the next saved city.
import {
  VStack, HStack, ZStack, Text, Image, Spacer, Canvas, Capsule, Circle, WidgetButton, defineWidgets, type WidgetContext, type WidgetProps,
} from "swiftjsx";
import { addHours, format, startOfHour } from "date-fns";
import { collection } from "swiftjsx";
import { fetchForecast, type City, type Forecast } from "./api";
import { conditionGradient, conditionLabel, conditionSymbol, temperatureColor } from "./conditions";
import { hourLabel, useTemperature, weekday } from "./format";

type Props = { city?: string; cities?: number; forecast?: Forecast };

const fill = { maxWidth: "infinity", maxHeight: "infinity", alignment: "topLeading" } as const;
const round = (size: number, weight: "medium" | "semibold" | "bold" | "heavy" = "semibold") => ({ size, weight, design: "rounded" }) as const;

function savedCities(): City[] {
  return [...collection("city").items]
    .sort((a, b) => a.value.addedAt.localeCompare(b.value.addedAt))
    .map(({ id, value: v }) => ({ id: Number(id), name: v.name, region: v.region, latitude: v.latitudeE5 / 1e5, longitude: v.longitudeE5 / 1e5 }));
}

const turn = () => Number(localStorage.getItem("widget.city") ?? 0);

/** The city's forecast now, or the last one that came. */
async function load(city: City): Promise<Forecast | undefined> {
  const key = `widget.forecast.${city.id}`;
  const giveUp = new AbortController();
  const timer = setTimeout(() => giveUp.abort(), 3500);
  try {
    const forecast = await fetchForecast(city, giveUp.signal);
    localStorage.setItem(key, JSON.stringify(forecast));
    return forecast;
  } catch {
    const kept = localStorage.getItem(key);
    return kept ? (JSON.parse(kept) as Forecast) : undefined;
  } finally {
    clearTimeout(timer);
  }
}

/** Where `date` is in the forecast's hours (they're the city's own clock). */
function hourAt(forecast: Forecast, date: Date) {
  const there = new Date(date.getTime() + date.getTimezoneOffset() * 60_000 + forecast.utcOffsetSeconds * 1000);
  const i = forecast.hours.findIndex((h) => h.time === format(there, "yyyy-MM-dd'T'HH:00"));
  return Math.max(0, i);
}

/** The temperature as a line, a dot at each hour (the first is now). */
function Curve({ temperatures }: { temperatures: number[] }) {
  const low = Math.min(...temperatures), span = Math.max(Math.max(...temperatures) - low, 3);
  return (
    <Canvas frame={{ maxWidth: "infinity", maxHeight: "infinity" }} draw={(ctx, size) => {
      const step = size.width / temperatures.length;
      const x = (i: number) => step * (i + 0.5);
      const y = (i: number) => size.height - 6 - ((temperatures[i] - low) / span) * (size.height - 12);
      const line = () => {
        ctx.beginPath();
        ctx.moveTo(x(0), y(0));
        for (let i = 1; i < temperatures.length; i++) ctx.bezierCurveTo(x(i) - step / 2, y(i - 1), x(i) - step / 2, y(i), x(i), y(i));
      };
      const under = ctx.createLinearGradient(0, 0, 0, size.height);
      under.addColorStop(0, "#ffffff/35");
      under.addColorStop(1, "#ffffff/0");
      line();
      ctx.lineTo(x(temperatures.length - 1), size.height);
      ctx.lineTo(x(0), size.height);
      ctx.fillStyle = under;
      ctx.fill();
      line();
      ctx.strokeStyle = "#ffffff";
      ctx.lineWidth = 2.5;
      ctx.lineCap = "round";
      ctx.stroke();
      ctx.fillStyle = "#ffd84d";
      ctx.beginPath();
      ctx.arc(x(0), y(0), 5, 0, Math.PI * 2);
      ctx.fill();
    }} />
  );
}

function Hours({ forecast, from, count }: { forecast: Forecast; from: number; count: number }) {
  const temperature = useTemperature();
  const hours = forecast.hours.slice(from, from + count);
  return (
    <VStack spacing={2} frame={{ maxWidth: "infinity", maxHeight: "infinity" }}>
      <HStack spacing={0}>
        {hours.map((h, i) => <Text key={h.time} font={round(13, i === 0 ? "heavy" : "semibold")} frame={{ maxWidth: "infinity" }}>{temperature(h.temperature)}</Text>)}
      </HStack>
      <Curve temperatures={hours.map((h) => h.temperature)} />
      <HStack spacing={0}>
        {hours.map((h, i) => (
          <VStack key={h.time} spacing={2} frame={{ maxWidth: "infinity" }}>
            <Image systemName={conditionSymbol(h.code, h.isDay)} symbolRenderingMode="multicolor" font={{ size: 13 }} frame={{ height: 16 }} />
            <Text font={round(10)} opacity={0.75}>{i === 0 ? "Now" : hourLabel(h.time)}</Text>
          </VStack>
        ))}
      </HStack>
    </VStack>
  );
}

/** The days ahead: each one's low to high, on the same scale. */
function Days({ forecast }: { forecast: Forecast }) {
  const temperature = useTemperature();
  const days = forecast.days.slice(1, 5);
  const low = Math.min(...days.map((d) => d.min)), span = Math.max(1, Math.max(...days.map((d) => d.max)) - low);
  const track = 124;
  return (
    <VStack spacing={8}>
      {days.map((d) => (
        <HStack key={d.date} spacing={8}>
          <Text font={round(14, "bold")} frame={{ width: 38, alignment: "leading" }}>{weekday(d.date)}</Text>
          <Image systemName={conditionSymbol(d.code)} symbolRenderingMode="multicolor" font={{ size: 14 }} frame={{ width: 24, height: 16 }} />
          <Spacer minLength={0} />
          <Text font={round(14)} opacity={0.7} frame={{ width: 34, alignment: "trailing" }}>{temperature(d.min)}</Text>
          <ZStack alignment="leading" frame={{ width: track, height: 6 }}>
            <Capsule fill="black/20" />
            <Capsule fill={{ gradient: [temperatureColor(d.min), temperatureColor(d.max)], start: "leading", end: "trailing" }}
              frame={{ width: Math.max(8, ((d.max - d.min) / span) * track), height: 6 }} offset={{ x: ((d.min - low) / span) * track }} />
          </ZStack>
          <Text font={round(14, "bold")} frame={{ width: 34, alignment: "trailing" }}>{temperature(d.max)}</Text>
        </HStack>
      ))}
    </VStack>
  );
}

function NowWidget({ family, date, city, cities = 0, forecast }: WidgetProps<Props>) {
  const temperature = useTemperature();
  if (!forecast || !city) {
    return (
      <VStack alignment="leading" spacing={6} colorScheme="dark" foregroundStyle="white" frame={fill}>
        <Image systemName="cloud.sun.fill" symbolRenderingMode="multicolor" font={{ size: 38 }} />
        <Spacer />
        <Text font={round(17, "heavy")}>{city ?? "Weather"}</Text>
        <Text font={round(13)} opacity={0.8}>{city ? "Waiting for a connection" : "Add a city in the app"}</Text>
      </VStack>
    );
  }
  const at = hourAt(forecast, date);
  const hour = forecast.hours[at];
  const day = forecast.days.find((d) => hour.time.startsWith(d.date)) ?? forecast.days[0];

  const place = (
    <HStack spacing={6}>
      <Text font={round(16, "heavy")} lineLimit={1} minimumScaleFactor={0.7}>{city}</Text>
      <Spacer minLength={0} />
      {cities > 1 ? (
        <WidgetButton intent={{ action: "nextCity" }} buttonStyle="plain" accessibilityLabel="Next city">
          <ZStack frame={{ width: 26, height: 26 }}>
            <Circle fill="white/22" />
            <Image systemName="chevron.right" font={{ size: 12, weight: "heavy" }} />
          </ZStack>
        </WidgetButton>
      ) : null}
    </HStack>
  );
  const range = `H:${temperature(day.max)}  L:${temperature(day.min)}`;

  if (family === "small") {
    return (
      <VStack alignment="leading" spacing={0} colorScheme="dark" foregroundStyle="white" frame={fill}>
        {place}
        <Text font={round(50, "medium")} padding={{ top: -2 }}>{temperature(hour.temperature)}</Text>
        <Spacer minLength={0} />
        <Image systemName={conditionSymbol(hour.code, hour.isDay)} symbolRenderingMode="multicolor" font={{ size: 18 }} />
        <Text font={round(13, "bold")} lineLimit={1} padding={{ top: 3 }}>{conditionLabel(hour.code)}</Text>
        <Text font={round(12)} opacity={0.8}>{range}</Text>
      </VStack>
    );
  }

  if (family === "medium") {
    return (
      <HStack alignment="top" spacing={14} colorScheme="dark" foregroundStyle="white" frame={fill}>
        <VStack alignment="leading" spacing={0} frame={{ width: 104, maxHeight: "infinity", alignment: "topLeading" }}>
          {place}
          <Text font={round(46, "medium")}>{temperature(hour.temperature)}</Text>
          <Spacer minLength={0} />
          <Text font={round(13, "bold")} lineLimit={1} minimumScaleFactor={0.8}>{conditionLabel(hour.code)}</Text>
          <Text font={round(12)} opacity={0.8}>{range}</Text>
        </VStack>
        <Hours forecast={forecast} from={at} count={6} />
      </HStack>
    );
  }

  return (
    <VStack alignment="leading" spacing={12} colorScheme="dark" foregroundStyle="white" frame={fill}>
      {place}
      <HStack spacing={12} padding={{ top: -10 }}>
        <Text font={round(56, "medium")}>{temperature(hour.temperature)}</Text>
        <VStack alignment="leading" spacing={1}>
          <Text font={round(16, "bold")}>{conditionLabel(hour.code)}</Text>
          <Text font={round(14)} opacity={0.8}>{range}</Text>
        </VStack>
        <Spacer minLength={0} />
        <Image systemName={conditionSymbol(hour.code, hour.isDay)} symbolRenderingMode="multicolor" font={{ size: 40 }} />
      </HStack>
      <Hours forecast={forecast} from={at} count={8} />
      <Days forecast={forecast} />
    </VStack>
  );
}

const Sky = ({ date, forecast }: WidgetProps<Props>) => {
  const hour = forecast?.hours[hourAt(forecast, date)];
  return <ZStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }} background={{ gradient: hour ? conditionGradient(hour.code, hour.isDay) : ["#2f6fc4", "#6aa8e8"] }} />;
};

export const widgets = defineWidgets({
  now: {
    render: NowWidget,
    background: Sky,
    timeline: async ({ now }: WidgetContext) => {
      const cities = savedCities();
      const city = cities[turn() % Math.max(1, cities.length)];
      if (!city) return [{ date: now, props: {} }];
      const props: Props = { city: city.name, cities: cities.length, forecast: await load(city) };
      // Now, then as each of the next hours starts.
      return [now, ...Array.from({ length: 8 }, (_, i) => addHours(startOfHour(now), i + 1))].map((date) => ({ date, props }));
    },
    actions: {
      nextCity: () => localStorage.setItem("widget.city", String((turn() + 1) % Math.max(1, savedCities().length))),
    },
  },
});
