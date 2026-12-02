import raw from '../config.json';

/** The kinds of reading. The keys are the names in a sensor's JSON. */
const METRICS = {
  temp: { label: 'Temp', unit: '°C', decimals: 1 },
  humidity: { label: 'Humidity', unit: '%', decimals: 0 },
  co2: { label: 'CO2', unit: 'ppm', decimals: 0 },
  voc: { label: 'VOC', unit: 'idx', decimals: 0 },
  pm25: { label: 'PM2.5', unit: 'µg/m³', decimals: 0 },
  pm10: { label: 'PM10', unit: 'µg/m³', decimals: 0 },
} as const;

type Metric = keyof typeof METRICS;

const isMetric = (s: string): s is Metric => Object.hasOwn(METRICS, s);

type Room = { id: string; name: string; metrics: Metric[] };

type Config = {
  /** The house that this backend serves. Each device row names a house. */
  house: string;
  timezone: string;
  history: { hours: number; points: number };
  rooms: Room[];
  transit: {
    line: string;
    station: { crs: string; slug: string; name: string };
    departures: number;
    tube: {
      stop: string;
      name: string;
      per_direction: number;
      timetable: Record<string, string>;
      labels: Record<string, string>;
    };
  };
  weather: { lat: number; lon: number; name: string };
};

const config = raw as Config;
for (const room of config.rooms) {
  for (const m of room.metrics) {
    if (!isMetric(m)) throw new Error(`config.json: unknown metric "${m}"`);
  }
}

export { config, isMetric, METRICS };
export type { Config, Metric, Room };
