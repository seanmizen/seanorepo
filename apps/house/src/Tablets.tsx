import {
  Alert,
  Box,
  Button,
  Checkbox,
  Chip,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
  FormControlLabel,
  TextField,
  Typography,
} from '@mui/material';
import { DataGrid, type GridColDef } from '@mui/x-data-grid';
import { useMemo, useState } from 'react';
import {
  admin,
  type KnownFlag,
  message,
  type Tablet,
  useAdmin,
  when,
} from './api';

/** "3 d 4 h", "5 h 12 min" or "8 min": an uptime in seconds. */
const uptime = (s: number) => {
  const d = Math.floor(s / 86400);
  const h = Math.floor((s % 86400) / 3600);
  const m = Math.floor((s % 3600) / 60);
  if (d > 0) return `${d} d ${h} h`;
  if (h > 0) return `${h} h ${m} min`;
  return `${m} min`;
};

/**
 * The netthings tablets: each tablet that checked in with its update check,
 * with or without a token (REQ-HOUSE-028). Sean gives each one a label and
 * flags (REQ-HOUSE-029). The labels and flags are in the house database
 * only, never in git.
 */
const Tablets = () => {
  const { data, error, reload } = useAdmin<{
    tablets: Tablet[];
    knownFlags: KnownFlag[];
  }>('/tablets', 60_000);
  const [editing, setEditing] = useState<Tablet | null>(null);
  const known = data?.knownFlags ?? [];

  const columns = useMemo<GridColDef<Tablet>[]>(
    () => [
      { field: 'id', headerName: 'ID', width: 80 },
      { field: 'label', headerName: 'Label', flex: 1, minWidth: 140 },
      { field: 'version', headerName: 'Image', width: 120 },
      {
        field: 'lastSeen',
        headerName: 'Last check',
        width: 170,
        valueFormatter: (v: number) => when(v),
      },
      {
        // The health report of the last check-in (REQ-HOUSE-059).
        field: 'uptime',
        headerName: 'Up',
        width: 100,
        valueGetter: (_v: unknown, row: Tablet) => row.health?.uptimeS ?? null,
        valueFormatter: (v: number | null) => (v === null ? '' : uptime(v)),
      },
      {
        field: 'panelRestarts',
        headerName: 'Panel restarts',
        width: 120,
        valueGetter: (_v: unknown, row: Tablet) =>
          row.health?.panelRestarts ?? null,
      },
      {
        field: 'lastRestartReason',
        headerName: 'Last restart',
        width: 180,
        valueGetter: (_v: unknown, row: Tablet) =>
          row.health?.lastRestartReason ?? '',
      },
      {
        field: 'firstSeen',
        headerName: 'First check',
        width: 170,
        valueFormatter: (v: number) => when(v),
      },
      {
        field: 'flags',
        headerName: 'Flags',
        flex: 1,
        minWidth: 160,
        sortable: false,
        valueGetter: (v: string[]) => v.join(' '),
        renderCell: ({ row }) => (
          <Box sx={{ display: 'flex', gap: 0.5, alignItems: 'center' }}>
            {row.flags.map((f) => (
              <Chip key={f} size="small" label={f} />
            ))}
          </Box>
        ),
      },
      {
        field: 'actions',
        headerName: '',
        width: 80,
        sortable: false,
        filterable: false,
        renderCell: ({ row }) => (
          <Button size="small" onClick={() => setEditing(row)}>
            Edit
          </Button>
        ),
      },
    ],
    [],
  );

  return (
    <>
      <Typography variant="h6" sx={{ mt: 4 }} gutterBottom>
        Tablets
      </Typography>
      <Typography variant="body2" color="text.secondary" gutterBottom>
        Each netthings tablet that checked for an update, with or without a
        token. A tablet checks 2 minutes after its start and then each 15
        minutes. "Up", "Panel restarts" and "Last restart" are from the last
        check: the time since the tablet started, the restarts of the screen
        program since then, and the reason of the last one.
      </Typography>
      {error && (
        <Alert severity="error" sx={{ mb: 2 }}>
          {error}
        </Alert>
      )}
      <DataGrid
        rows={data?.tablets ?? []}
        columns={columns}
        density="compact"
        disableRowSelectionOnClick
        disableColumnMenu
        autoHeight
        initialState={{
          sorting: { sortModel: [{ field: 'lastSeen', sort: 'desc' }] },
          pagination: { paginationModel: { pageSize: 25 } },
        }}
        pageSizeOptions={[25, 50, 100]}
      />
      {editing && (
        <EditTablet
          tablet={editing}
          known={known}
          onClose={() => setEditing(null)}
          onSaved={() => {
            setEditing(null);
            void reload();
          }}
        />
      )}
    </>
  );
};

/** The label and the flags of one tablet. */
const EditTablet = ({
  tablet,
  known,
  onClose,
  onSaved,
}: {
  tablet: Tablet;
  known: KnownFlag[];
  onClose: () => void;
  onSaved: () => void;
}) => {
  const knownNames = known.map((f) => f.name);
  const [label, setLabel] = useState(tablet.label);
  const [on, setOn] = useState(
    () => new Set(tablet.flags.filter((f) => knownNames.includes(f))),
  );
  // Flags that this page does not know: a newer image can know them.
  const [other, setOther] = useState(
    tablet.flags.filter((f) => !knownNames.includes(f)).join(' '),
  );
  const [error, setError] = useState<string | null>(null);

  const save = async (e: React.FormEvent) => {
    e.preventDefault();
    const flags = [...on, ...other.split(/[\s,]+/).filter(Boolean)];
    try {
      await admin(`/tablets/${tablet.id}`, { label, flags });
      onSaved();
    } catch (err) {
      setError(message(err));
    }
  };

  const toggle = (name: string) =>
    setOn((s) => {
      const next = new Set(s);
      if (next.has(name)) next.delete(name);
      else next.add(name);
      return next;
    });

  return (
    <Dialog open onClose={onClose} fullWidth maxWidth="sm">
      <Box component="form" onSubmit={save}>
        <DialogTitle>Tablet {tablet.id}</DialogTitle>
        <DialogContent
          sx={{ display: 'flex', flexDirection: 'column', gap: 2 }}
        >
          {error && <Alert severity="error">{error}</Alert>}
          <TextField
            size="small"
            label="Label"
            value={label}
            onChange={(e) => setLabel(e.target.value)}
            slotProps={{ htmlInput: { maxLength: 60 } }}
            sx={{ mt: 1 }}
          />
          {known.map((f) => (
            <FormControlLabel
              key={f.name}
              control={
                <Checkbox
                  checked={on.has(f.name)}
                  onChange={() => toggle(f.name)}
                />
              }
              label={
                <>
                  <code>{f.name}</code>: {f.about}
                </>
              }
            />
          ))}
          <TextField
            size="small"
            label="Other flags"
            value={other}
            onChange={(e) => setOther(e.target.value)}
            helperText="Names with a space between them. A flag that the tablet's image does not know does nothing."
          />
        </DialogContent>
        <DialogActions>
          <Button onClick={onClose}>Cancel</Button>
          <Button type="submit" variant="contained">
            Save
          </Button>
        </DialogActions>
      </Box>
    </Dialog>
  );
};

export { Tablets };
