import {
  Alert,
  Box,
  Button,
  Chip,
  MenuItem,
  Paper,
  TextField,
  Typography,
} from '@mui/material';
import { DataGrid, type GridColDef } from '@mui/x-data-grid';
import { useMemo, useState } from 'react';
import {
  admin,
  type Device,
  message,
  type Pairing,
  type Room,
  useAdmin,
  when,
} from './api';
import { Tablets } from './Tablets';

/**
 * The devices and their tokens: pair a device, list the devices, revoke a
 * device. Each device has one token. The server keeps only its hash
 * (REQ-HOUSE-004), so this page shows the state of the token and never the
 * token. Under them: all netthings tablets, with or without a token
 * (REQ-HOUSE-028).
 */
const Devices = () => {
  const { data, error, reload } = useAdmin<{
    devices: Device[];
    rooms: Room[];
  }>('/devices', 30_000);
  const [actionError, setActionError] = useState<string | null>(null);
  const [role, setRole] = useState<'kiosk' | 'sensor'>('kiosk');
  const [room, setRoom] = useState('');
  const [name, setName] = useState('');
  const [pairing, setPairing] = useState<Pairing | null>(null);
  const rooms = data?.rooms ?? [];

  const create = async (e: React.FormEvent) => {
    e.preventDefault();
    try {
      setPairing(
        await admin<Pairing>('/pairing-codes', {
          role,
          name,
          room: role === 'sensor' ? room || rooms[0]?.id : undefined,
        }),
      );
      setName('');
      setActionError(null);
    } catch (err) {
      setActionError(message(err));
    }
  };

  const columns = useMemo<GridColDef<Device>[]>(() => {
    const revoke = async (d: Device) => {
      if (!window.confirm(`Revoke "${d.name}"? Its token stops at once.`)) {
        return;
      }
      try {
        await admin(`/devices/${d.id}/revoke`, {});
        await reload();
      } catch (err) {
        setActionError(message(err));
      }
    };
    const time = (v: number | null) => when(v);
    return [
      { field: 'id', headerName: 'ID', width: 70, type: 'number' },
      { field: 'name', headerName: 'Name', flex: 1, minWidth: 140 },
      { field: 'role', headerName: 'Role', width: 90 },
      { field: 'room', headerName: 'Room', width: 110 },
      {
        field: 'revokedAt',
        headerName: 'Token',
        width: 110,
        valueGetter: (v: number | null) => (v ? 'revoked' : 'active'),
        renderCell: ({ row }) =>
          row.revokedAt ? (
            <Chip
              size="small"
              label="revoked"
              title={`Revoked ${when(row.revokedAt)}`}
            />
          ) : (
            <Chip size="small" color="success" label="active" />
          ),
      },
      {
        field: 'createdAt',
        headerName: 'Paired',
        width: 170,
        valueFormatter: time,
      },
      {
        field: 'lastSeen',
        headerName: 'Last seen',
        width: 170,
        valueFormatter: time,
      },
      { field: 'lastIp', headerName: 'LAN address', width: 130 },
      // The image of a tablet (REQ-HOUSE-026). A sensor sends none.
      { field: 'imageVersion', headerName: 'Image', width: 120 },
      {
        field: 'actions',
        headerName: '',
        width: 100,
        sortable: false,
        filterable: false,
        renderCell: ({ row }) =>
          row.revokedAt ? null : (
            <Button size="small" color="error" onClick={() => void revoke(row)}>
              Revoke
            </Button>
          ),
      },
    ];
  }, [reload]);

  return (
    <>
      <Typography variant="h5" gutterBottom>
        Devices and tokens
      </Typography>
      {(error || actionError) && (
        <Alert severity="error" sx={{ mb: 2 }}>
          {actionError ?? error}
        </Alert>
      )}

      <Paper variant="outlined" sx={{ p: 2, mb: 3 }}>
        <Typography variant="subtitle1" gutterBottom>
          Pair a device
        </Typography>
        <Box
          component="form"
          onSubmit={create}
          sx={{ display: 'flex', gap: 2, flexWrap: 'wrap' }}
        >
          <TextField
            select
            size="small"
            label="Role"
            value={role}
            onChange={(e) => setRole(e.target.value as 'kiosk' | 'sensor')}
            sx={{ minWidth: 240 }}
          >
            <MenuItem value="kiosk">kiosk (reads the dashboard)</MenuItem>
            <MenuItem value="sensor">sensor (posts readings)</MenuItem>
          </TextField>
          {role === 'sensor' && (
            <TextField
              select
              size="small"
              label="Room"
              value={room || rooms[0]?.id || ''}
              onChange={(e) => setRoom(e.target.value)}
              sx={{ minWidth: 160 }}
            >
              {rooms.map((r) => (
                <MenuItem key={r.id} value={r.id}>
                  {r.name}
                </MenuItem>
              ))}
            </TextField>
          )}
          <TextField
            size="small"
            label="Name"
            value={name}
            onChange={(e) => setName(e.target.value)}
            slotProps={{ htmlInput: { maxLength: 60 } }}
            required
            placeholder="Hall tablet"
          />
          <Button type="submit" variant="contained">
            Make a pairing code
          </Button>
        </Box>
        {pairing && (
          <Alert severity="success" sx={{ mt: 2 }}>
            Pairing code for {pairing.role} "{pairing.name}"
            {pairing.room ? ` in ${pairing.room}` : ''}:{' '}
            <Box
              component="span"
              sx={{ fontFamily: 'monospace', fontSize: 24, mx: 1 }}
            >
              {pairing.code}
            </Box>
            It works once, until {when(pairing.expiresAt)}. The device sends it
            to <code>POST /api/house/pair</code> as{' '}
            <code>{`{"code":"${pairing.code}"}`}</code>.
          </Alert>
        )}
      </Paper>

      <DataGrid
        rows={data?.devices ?? []}
        columns={columns}
        density="compact"
        disableRowSelectionOnClick
        disableColumnMenu
        autoHeight
        initialState={{
          sorting: { sortModel: [{ field: 'id', sort: 'desc' }] },
          pagination: { paginationModel: { pageSize: 25 } },
        }}
        pageSizeOptions={[25, 50, 100]}
        getRowClassName={({ row }) => (row.revokedAt ? 'revoked' : '')}
        sx={{ '& .revoked': { color: 'text.disabled' } }}
      />

      <Tablets />
    </>
  );
};

export { Devices };
