import {
  Alert,
  Box,
  Card,
  CardActionArea,
  CardContent,
  Chip,
  Grid,
  Tooltip,
  Typography,
} from '@mui/material';
import { SparkLineChart } from '@mui/x-charts/SparkLineChart';
import {
  fmt,
  METRIC_COLOR,
  type Readings,
  type Room,
  useAdmin,
  when,
} from './api';

/** One room: each metric, its latest value and the last 24 h. */
const RoomCard = ({ room }: { room: Room }) => {
  const { data } = useAdmin<Readings>(
    `/readings?room=${room.id}&span=${24 * 3600_000}&points=48`,
  );
  const last = Math.max(0, ...room.metrics.map((m) => m.t ?? 0));
  return (
    <Card variant="outlined">
      <CardActionArea href={`/admin/rooms/${room.id}`}>
        <CardContent>
          <Box sx={{ display: 'flex', alignItems: 'center', gap: 1, mb: 1 }}>
            <Typography variant="h6">{room.name}</Typography>
            {room.mock && <Chip size="small" label="mock" color="warning" />}
            <Box sx={{ flex: 1 }} />
            <Typography variant="caption" color="text.secondary">
              {last ? when(last) : 'no readings'}
            </Typography>
          </Box>
          {room.metrics.map((m) => {
            const values = data?.metrics.find(
              (x) => x.metric === m.metric,
            )?.values;
            return (
              <Box
                key={m.metric}
                sx={{
                  display: 'grid',
                  gridTemplateColumns: '5.5rem 6.5rem 1fr',
                  alignItems: 'center',
                  height: 28,
                }}
              >
                <Tooltip title={m.about} placement="left">
                  <Typography variant="body2" color="text.secondary">
                    {m.label}
                  </Typography>
                </Tooltip>
                <Typography
                  variant="body2"
                  sx={{ fontVariantNumeric: 'tabular-nums' }}
                >
                  {fmt(m.now, m.decimals)} {m.unit}
                </Typography>
                {values?.some((v) => v !== null) ? (
                  <Box sx={{ height: 24, overflow: 'hidden' }}>
                    <SparkLineChart
                      // A spark line has no gaps: skip the steps with no data.
                      data={values.filter((v): v is number => v !== null)}
                      height={24}
                      color={METRIC_COLOR[m.metric]}
                      curve="linear"
                    />
                  </Box>
                ) : (
                  <span />
                )}
              </Box>
            );
          })}
        </CardContent>
      </CardActionArea>
    </Card>
  );
};

/** The home page of the dashboard: each room of the house. */
const Rooms = () => {
  const { data, error } = useAdmin<{ rooms: Room[] }>('/rooms');
  return (
    <>
      <Typography variant="h5" gutterBottom>
        Rooms
      </Typography>
      {error && <Alert severity="error">{error}</Alert>}
      <Grid container spacing={2}>
        {data?.rooms.map((r) => (
          <Grid key={r.id} size={{ xs: 12, md: 6, lg: 4 }}>
            <RoomCard room={r} />
          </Grid>
        ))}
      </Grid>
    </>
  );
};

export { Rooms };
