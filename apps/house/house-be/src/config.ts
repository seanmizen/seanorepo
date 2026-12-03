import raw from '../config.json';

/**
 * The kinds of reading: the outputs of the Sensirion SEN6x family
 * (REQ-HOUSE-014). The keys are the names in a sensor's JSON. VOC and NOx
 * are Sensirion indexes from 1 to 500, not ppb: 100 is the mean of the
 * sensor's last 24 h for VOC, and 1 is clean air for NOx.
 */
const METRICS = {
  temp: { label: 'Temp', unit: '°C', decimals: 1, about: 'Temperature' },
  humidity: {
    label: 'Humidity',
    unit: '%',
    decimals: 0,
    about: 'Relative humidity',
  },
  co2: { label: 'CO2', unit: 'ppm', decimals: 0, about: 'CO2 (SEN66, SEN69C)' },
  voc: {
    label: 'VOC',
    unit: 'idx',
    decimals: 0,
    about: 'VOC index, 1 to 500. 100 is the mean of the last 24 h.',
  },
  nox: {
    label: 'NOx',
    unit: 'idx',
    decimals: 0,
    about: 'NOx index, 1 to 500. 1 is clean air.',
  },
  pm1: { label: 'PM1', unit: 'µg/m³', decimals: 0, about: 'PM1.0' },
  pm25: { label: 'PM2.5', unit: 'µg/m³', decimals: 0, about: 'PM2.5' },
  pm4: { label: 'PM4', unit: 'µg/m³', decimals: 0, about: 'PM4.0' },
  pm10: { label: 'PM10', unit: 'µg/m³', decimals: 0, about: 'PM10' },
  hcho: {
    label: 'HCHO',
    unit: 'ppb',
    decimals: 0,
    about: 'Formaldehyde (SEN68, SEN69C)',
  },
} as const;

type Metric = keyof typeof METRICS;

/**
 * The metrics that a room card on the panel shows. The card has space for
 * six (the tray under the graph has three rows of two), so the other
 * SEN6x metrics are on the web dashboard only (REQ-HOUSE-014).
 */
const PANEL_METRICS: readonly Metric[] = [
  'temp',
  'humidity',
  'co2',
  'voc',
  'pm25',
  'pm10',
];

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

export { config, isMetric, METRICS, PANEL_METRICS };
export type { Config, Metric, Room };
