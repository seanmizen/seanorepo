import { useCallback, useEffect, useState } from 'react';

type Device = {
  id: number;
  role: 'sensor' | 'kiosk';
  room: string | null;
  name: string;
  createdAt: number;
  lastSeen: number | null;
  lastIp: string | null;
  revokedAt: number | null;
};

type Room = { id: string; name: string };

type Pairing = {
  code: string;
  role: string;
  name: string;
  room: string | null;
  expiresAt: number;
};

const when = (t: number | null) =>
  t
    ? new Date(t).toLocaleString('en-GB', {
        dateStyle: 'medium',
        timeStyle: 'short',
      })
    : 'never';

/** Sends a request to an admin route. Cloudflare Access adds the JWT. */
const admin = async (path: string, body?: unknown) => {
  const res = await fetch(`/api/house/admin${path}`, {
    method: body === undefined ? 'GET' : 'POST',
    headers: body === undefined ? {} : { 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
    cache: 'no-store',
  });
  const json = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(json.error ?? `HTTP ${res.status}`);
  return json;
};

/** Pair a device, list the devices, revoke a device. */
const Devices = () => {
  const [devices, setDevices] = useState<Device[]>([]);
  const [rooms, setRooms] = useState<Room[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [role, setRole] = useState<'kiosk' | 'sensor'>('kiosk');
  const [room, setRoom] = useState('');
  const [name, setName] = useState('');
  const [pairing, setPairing] = useState<Pairing | null>(null);

  const load = useCallback(async () => {
    try {
      const j = await admin('/devices');
      setDevices(j.devices);
      setRooms(j.rooms);
      setRoom((r) => r || j.rooms[0]?.id || '');
      setError(null);
    } catch (e) {
      setError(String(e instanceof Error ? e.message : e));
    }
  }, []);

  useEffect(() => {
    void load();
    const t = setInterval(() => void load(), 30_000);
    return () => clearInterval(t);
  }, [load]);

  const create = async (e: React.FormEvent) => {
    e.preventDefault();
    try {
      setPairing(
        await admin('/pairing-codes', {
          role,
          name,
          room: role === 'sensor' ? room : undefined,
        }),
      );
      setName('');
      setError(null);
    } catch (err) {
      setError(String(err instanceof Error ? err.message : err));
    }
  };

  const revoke = async (d: Device) => {
    if (!window.confirm(`Revoke "${d.name}"? Its token stops at once.`)) return;
    try {
      await admin(`/devices/${d.id}/revoke`, {});
      await load();
    } catch (err) {
      setError(String(err instanceof Error ? err.message : err));
    }
  };

  return (
    <main className="devices">
      <h1>Devices</h1>
      {error && <p className="error">{error}</p>}

      <form onSubmit={create} className="pair-form">
        <h2>Pair a device</h2>
        <label>
          Role{' '}
          <select
            value={role}
            onChange={(e) => setRole(e.target.value as 'kiosk' | 'sensor')}
          >
            <option value="kiosk">kiosk (reads the dashboard)</option>
            <option value="sensor">sensor (posts readings)</option>
          </select>
        </label>
        {role === 'sensor' && (
          <label>
            Room{' '}
            <select value={room} onChange={(e) => setRoom(e.target.value)}>
              {rooms.map((r) => (
                <option key={r.id} value={r.id}>
                  {r.name}
                </option>
              ))}
            </select>
          </label>
        )}
        <label>
          Name{' '}
          <input
            value={name}
            onChange={(e) => setName(e.target.value)}
            maxLength={60}
            required
            placeholder="Hall tablet"
          />
        </label>
        <button type="submit">Make a pairing code</button>
      </form>

      {pairing && (
        <div className="code">
          <p>
            Pairing code for {pairing.role} "{pairing.name}"
            {pairing.room ? ` in ${pairing.room}` : ''}:
          </p>
          <p className="code-value">{pairing.code}</p>
          <p>
            It works once, until {when(pairing.expiresAt)}. The device sends it
            to <code>POST /api/house/pair</code> as{' '}
            <code>{`{"code":"${pairing.code}"}`}</code>.
          </p>
        </div>
      )}

      <table>
        <thead>
          <tr>
            <th>ID</th>
            <th>Name</th>
            <th>Role</th>
            <th>Room</th>
            <th>Paired</th>
            <th>Last seen</th>
            <th>LAN address</th>
            <th />
          </tr>
        </thead>
        <tbody>
          {devices.map((d) => (
            <tr key={d.id} className={d.revokedAt ? 'revoked' : undefined}>
              <td>{d.id}</td>
              <td>{d.name}</td>
              <td>{d.role}</td>
              <td>{d.room ?? ''}</td>
              <td>{when(d.createdAt)}</td>
              <td>{when(d.lastSeen)}</td>
              <td>{d.lastIp ?? ''}</td>
              <td>
                {d.revokedAt ? (
                  `revoked ${when(d.revokedAt)}`
                ) : (
                  <button type="button" onClick={() => void revoke(d)}>
                    Revoke
                  </button>
                )}
              </td>
            </tr>
          ))}
          {devices.length === 0 && (
            <tr>
              <td colSpan={8}>No devices yet.</td>
            </tr>
          )}
        </tbody>
      </table>
    </main>
  );
};

export { Devices };
