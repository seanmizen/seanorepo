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
        token. A tablet checks at the start and then each 6 to 7 hours.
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
