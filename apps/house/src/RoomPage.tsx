import {
  Alert,
  Box,
  Chip,
  Grid,
  LinearProgress,
  Paper,
  ToggleButton,
  ToggleButtonGroup,
  Typography,
} from '@mui/material';
import { LineChart } from '@mui/x-charts/LineChart';
import { DataGrid, type GridColDef } from '@mui/x-data-grid';
import { useMemo, useState } from 'react';
import { fmt, METRIC_COLOR, type Readings, type Room, useAdmin } from './api';

const H = 3600_000;
const D = 24 * H;

/** The time ranges, and the points for each (one each 5 min to 1 day). */
const RANGES = [
  { id: '6h', span: 6 * H, points: 72 },
  { id: '24h', span: D, points: 96 },
  { id: '48h', span: 2 * D, points: 96 },
  { id: '7d', span: 7 * D, points: 168 },
  { id: '30d', span: 30 * D, points: 180 },
  { id: '1y', span: 365 * D, points: 365 },
] as const;

type Metric = Readings['metrics'][number];

/** The decimals of the y labels: none when the values span 5 or more. */
const labelDecimals = (m: Metric) => {
  const vs = m.values.filter((v): v is number => v !== null);
  if (vs.length === 0) return 0;
  return Math.max(...vs) - Math.min(...vs) >= 5 ? 0 : m.decimals;
};

/**
 * The width of the y axis: the widest label and a small gap, no more. A
 * fixed width leaves empty space for short labels.
 */
const yAxisWidth = (m: Metric, decimals: number) => {
  const vs = m.values.filter((v): v is number => v !== null);
  // The nice bounds can be a step above the data: allow for one more digit
  // at a power of ten.
  const chars = Math.max(
    1,
    ...vs.map((v) => (v * 1.25).toFixed(decimals).length),
  );
  // About 7 px for each character at 12 px, the tick and a small gap.
  return chars * 7 + 14;
};

const timeLabel = (span: number) => (t: Date) =>
  span <= 2 * D
    ? t.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })
    : t.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' });

/** One graph for one metric of the room. */
const MetricChart = ({
  m,
  times,
  span,
}: {
  m: Metric;
  times: Date[];
  span: number;
}) => {
  const d = labelDecimals(m);
  const empty = m.values.every((v) => v === null);
  return (
    <Paper variant="outlined" sx={{ p: 1.5 }}>
      <Box sx={{ display: 'flex', alignItems: 'baseline', gap: 1 }}>
        <Typography variant="subtitle2">{m.label}</Typography>
        <Typography variant="caption" color="text.secondary">
          {m.unit} · {m.about}
        </Typography>
      </Box>
      {empty ? (
        <Typography
          variant="body2"
          color="text.secondary"
          sx={{ height: 160, display: 'grid', placeItems: 'center' }}
        >
          No readings in this range.
        </Typography>
      ) : (
        <LineChart
          height={160}
          margin={{ top: 8, right: 8, bottom: 0, left: 0 }}
          skipAnimation
          hideLegend
          grid={{ horizontal: true }}
          xAxis={[
            {
              data: times,
              scaleType: 'time',
              valueFormatter: timeLabel(span),
              tickNumber: 5,
              height: 24,
              domainLimit: 'strict',
            },
          ]}
          yAxis={[
            {
              domainLimit: 'nice',
              tickNumber: 3,
              width: yAxisWidth(m, d),
              valueFormatter: (v: number) => v.toFixed(d),
            },
          ]}
          series={[
            {
              data: m.values,
              color: METRIC_COLOR[m.metric],
              showMark: false,
              area: true,
              // The area fills down to the lowest value, not to 0, so the
              // y axis can start near the data.
              baseline: 'min',
              label: m.label,
              valueFormatter: (v) =>
                v === null ? 'no data' : `${fmt(v, m.decimals)} ${m.unit}`,
            },
          ]}
          sx={{ '& .MuiAreaElement-root': { fillOpacity: 0.15 } }}
        />
      )}
    </Paper>
  );
};

/** One room: a time range, a graph for each metric, and the readings. */
const RoomPage = ({ id }: { id: string }) => {
  const [rangeId, setRangeId] = useState<string>('24h');
  const range = RANGES.find((r) => r.id === rangeId) ?? RANGES[1];
  const rooms = useAdmin<{ rooms: Room[] }>('/rooms');
  const { data, error, loading } = useAdmin<Readings>(
    `/readings?room=${id}&span=${range.span}&points=${range.points}`,
  );
  const room = rooms.data?.rooms.find((r) => r.id === id);
  const times = useMemo(
    () => (data ? data.times.map((t) => new Date(t + data.step)) : []),
    [data],
  );

  // The table: one row for each step, the newest first.
  const columns = useMemo<GridColDef[]>(
    () => [
      {
        field: 't',
        headerName: 'Time',
        width: 170,
        type: 'dateTime',
        valueFormatter: (v: Date) =>
          v.toLocaleString('en-GB', {
            dateStyle: 'medium',
            timeStyle: 'short',
          }),
      },
      ...(data?.metrics ?? []).map(
        (m): GridColDef => ({
          field: m.metric,
          headerName: `${m.label} ${m.unit}`,
          description: m.about,
          type: 'number',
          flex: 1,
          minWidth: 90,
          valueFormatter: (v: number | null) =>
            v === null ? '' : fmt(v, m.decimals),
        }),
      ),
    ],
    [data],
  );
  const rows = useMemo(
    () =>
      times
        .map((t, i) => ({
          id: i,
          t,
          ...Object.fromEntries(
            (data?.metrics ?? []).map((m) => [m.metric, m.values[i]]),
          ),
        }))
        .reverse(),
    [data, times],
  );

  return (
    <>
      <Box
        sx={{
          display: 'flex',
          alignItems: 'center',
          gap: 2,
          mb: 2,
          flexWrap: 'wrap',
        }}
      >
        <Typography variant="h5">{room?.name ?? id}</Typography>
        {data?.mock && <Chip size="small" label="mock" color="warning" />}
        <Box sx={{ flex: 1 }} />
        <ToggleButtonGroup
          size="small"
          exclusive
          value={rangeId}
          onChange={(_, v) => v && setRangeId(v)}
          aria-label="Time range"
        >
          {RANGES.map((r) => (
            <ToggleButton key={r.id} value={r.id}>
              {r.id}
            </ToggleButton>
          ))}
        </ToggleButtonGroup>
      </Box>
      {loading && !data && <LinearProgress />}
      {error && <Alert severity="error">{error}</Alert>}
      {data && (
        <>
          <Grid container spacing={2}>
            {data.metrics.map((m) => (
              <Grid key={m.metric} size={{ xs: 12, md: 6 }}>
                <MetricChart m={m} times={times} span={range.span} />
              </Grid>
            ))}
          </Grid>
          <Typography variant="h6" sx={{ mt: 4, mb: 1 }}>
            Readings
          </Typography>
          <Typography variant="body2" color="text.secondary" sx={{ mb: 1 }}>
            The mean of each step of{' '}
            {Math.round(data.step / 60_000) >= 60
              ? `${Math.round(data.step / H)} h`
              : `${Math.round(data.step / 60_000)} min`}
            . Raw readings stay 30 days, then 15-minute buckets.
          </Typography>
          <DataGrid
            rows={rows}
            columns={columns}
            density="compact"
            disableRowSelectionOnClick
            disableColumnMenu
            initialState={{ pagination: { paginationModel: { pageSize: 25 } } }}
            pageSizeOptions={[25, 50, 100]}
            sx={{ height: 560 }}
          />
        </>
      )}
    </>
  );
};

export { RoomPage };
