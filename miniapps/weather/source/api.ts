// Open-Meteo (https://open-meteo.com): forecasts and city search, no API key.
// Responses are validated with valibot and reshaped into rows the UI can map over.
import * as v from "valibot";
import { queryOptions } from "@tanstack/react-query";

export type City = { id: number; name: string; region: string; latitude: number; longitude: number };

const nums = v.array(v.number());

const ForecastResponse = v.pipe(
  v.object({
    utc_offset_seconds: v.number(),
    current: v.object({
      time: v.string(),
      temperature_2m: v.number(),
      apparent_temperature: v.number(),
      weather_code: v.number(),
      wind_speed_10m: v.number(),
      relative_humidity_2m: v.number(),
      is_day: v.number(),
    }),
    hourly: v.object({ time: v.array(v.string()), temperature_2m: nums, weather_code: nums, is_day: nums }),
    daily: v.object({
      time: v.array(v.string()),
      weather_code: nums,
      temperature_2m_max: nums,
      temperature_2m_min: nums,
      sunrise: v.array(v.string()),
      sunset: v.array(v.string()),
      precipitation_probability_max: v.array(v.nullable(v.number())),
    }),
  }),
  // Times are the city's local wall-clock time ("2026-10-27T14:00", no offset).
  v.transform(({ utc_offset_seconds, current, hourly, daily }) => ({
    utcOffsetSeconds: utc_offset_seconds,
    current: {
      time: current.time,
      temperature: current.temperature_2m,
      feelsLike: current.apparent_temperature,
      code: current.weather_code,
      windSpeed: current.wind_speed_10m,
      humidity: current.relative_humidity_2m,
      isDay: current.is_day === 1,
    },
    hours: hourly.time.map((time, i) => ({
      time,
      temperature: hourly.temperature_2m[i],
      code: hourly.weather_code[i],
      isDay: hourly.is_day[i] === 1,
    })),
    days: daily.time.map((date, i) => ({
      date,
      code: daily.weather_code[i],
      min: daily.temperature_2m_min[i],
      max: daily.temperature_2m_max[i],
      sunrise: daily.sunrise[i],
      sunset: daily.sunset[i],
      precipitation: daily.precipitation_probability_max[i],
    })),
  })),
);

export type Forecast = v.InferOutput<typeof ForecastResponse>;
export type Hour = Forecast["hours"][number];
export type Day = Forecast["days"][number];

const SearchResponse = v.pipe(
  v.object({
    results: v.optional(
      v.array(
        v.object({
          id: v.number(),
          name: v.string(),
          latitude: v.number(),
          longitude: v.number(),
          admin1: v.optional(v.string()),
          country: v.optional(v.string()),
        }),
      ),
    ),
  }),
  v.transform(({ results = [] }): City[] =>
    results.map(({ id, name, latitude, longitude, admin1, country }) => ({
      id,
      name,
      latitude,
      longitude,
      region: [admin1, country].filter((part) => part && part !== name).join(", "),
    })),
  ),
);

async function get<T>(url: string, schema: v.GenericSchema<unknown, T>, signal?: AbortSignal): Promise<T> {
  const response = await fetch(url, { signal });
  const body = await response.json().catch(() => null);
  if (!response.ok) throw new Error(body?.reason ?? `Open-Meteo: ${response.status} ${response.statusText}`);
  return v.parse(schema, body);
}

export function fetchForecast(city: City, signal?: AbortSignal) {
  const params = new URLSearchParams({
    latitude: String(city.latitude),
    longitude: String(city.longitude),
    current: "temperature_2m,apparent_temperature,weather_code,wind_speed_10m,relative_humidity_2m,is_day",
    hourly: "temperature_2m,weather_code,is_day",
    daily: "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,precipitation_probability_max",
    timezone: "auto",
    forecast_days: "10",
  });
  return get(`https://api.open-meteo.com/v1/forecast?${params}`, ForecastResponse, signal);
}

export function searchCities(name: string, signal?: AbortSignal) {
  const params = new URLSearchParams({ name, count: "10", language: "en" });
  return get(`https://geocoding-api.open-meteo.com/v1/search?${params}`, SearchResponse, signal);
}

/** Shared by the city list and the detail screen, so opening a city is instant. */
export const forecastQuery = (city: City) =>
  queryOptions({
    queryKey: ["forecast", city.latitude, city.longitude],
    queryFn: ({ signal }) => fetchForecast(city, signal),
  });
