import { QueryClient, QueryClientProvider, useQuery } from "@tanstack/react-query";
import * as v from "valibot";
import {
  Navigator, Screen, ScrollView, VStack, HStack, Text, Image, Spacer, ProgressView,
  ContentUnavailable, Button, type ColorValue,
} from "swiftjsx";

// Needs "api.open-meteo.com" in the manifest's network list.
const client = new QueryClient();

const Weather = v.object({
  current: v.object({ temperature_2m: v.number(), wind_speed_10m: v.number(), relative_humidity_2m: v.number() }),
});

async function loadWeather() {
  const url = "https://api.open-meteo.com/v1/forecast?latitude=52.52&longitude=13.41&current=temperature_2m,wind_speed_10m,relative_humidity_2m";
  const response = await fetch(url);
  if (!response.ok) throw new Error(`HTTP ${response.status}`);
  return v.parse(Weather, await response.json());
}

function Card({ title, value, systemImage, color }: { title: string; value: string; systemImage: string; color: ColorValue }) {
  return (
    <HStack spacing={12} padding={16} background="secondarySystemBackground" cornerRadius={16}>
      <Image systemName={systemImage} font="title2" foregroundStyle={color} frame={{ width: 36 }} />
      <VStack alignment="leading" spacing={2}>
        <Text font="subheadline" foregroundStyle="secondary">{title}</Text>
        <Text font="title2" fontWeight="semibold" monospacedDigit>{value}</Text>
      </VStack>
      <Spacer />
    </HStack>
  );
}

function Dashboard() {
  const { data, error, isLoading, refetch } = useQuery({ queryKey: ["weather"], queryFn: loadWeather });
  if (isLoading) return <ProgressView />;
  if (error || !data) {
    return (
      <ContentUnavailable systemImage="wifi.exclamationmark" title="Couldn't load" description={error?.message}>
        <Button title="Try Again" onPress={() => void refetch()} />
      </ContentUnavailable>
    );
  }
  const now = data.current;
  return (
    <ScrollView onRefresh={async () => { await refetch(); }}>
      <VStack spacing={12} padding={16}>
        <Card title="Temperature" value={`${Math.round(now.temperature_2m)}°`} systemImage="thermometer.medium" color="orange" />
        <Card title="Wind" value={`${Math.round(now.wind_speed_10m)} km/h`} systemImage="wind" color="teal" />
        <Card title="Humidity" value={`${now.relative_humidity_2m}%`} systemImage="humidity" color="blue" />
      </VStack>
    </ScrollView>
  );
}

export default function App() {
  return (
    <QueryClientProvider client={client}>
      <Navigator>
        <Screen title="Weather">
          <Dashboard />
        </Screen>
      </Navigator>
    </QueryClientProvider>
  );
}
