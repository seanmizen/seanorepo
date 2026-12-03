import { CssBaseline, createTheme, ThemeProvider } from '@mui/material';
import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { Devices } from './Devices';
import { Kiosk } from './Kiosk';
import { Layout } from './Layout';
import { PanelView } from './PanelView';
import { RoomPage } from './RoomPage';
import { Rooms } from './Rooms';
import './index.css';

const theme = createTheme({
  palette: {
    mode: 'dark',
    background: { default: '#000', paper: '#0d1115' },
    primary: { main: '#7cc4ff' },
  },
});

const adminSource = () => ({ url: '/api/house/admin/dashboard', headers: {} });

/**
 * The pages. /admin is behind Cloudflare Access (REQ-HOUSE-007), and so is
 * each page that reads the rooms. /panel needs no Access: a screen with a
 * kiosk token, or the public data.
 */
const App = () => {
  const path = window.location.pathname.replace(/\/+$/, '') || '/';
  // The dashboard is the home page (REQ-HOUSE-016).
  if (path === '/') {
    window.location.replace('/admin');
    return null;
  }
  if (path === '/panel') return <Kiosk />;
  if (path === '/admin/panel') {
    // The popup of "Open the panel": the panel at the tablet's size.
    return (
      <main className="screen">
        <PanelView source={adminSource} />
      </main>
    );
  }
  const room = /^\/admin\/rooms\/([a-z0-9_-]+)$/.exec(path);
  let page = <Rooms />;
  if (path === '/admin/devices') page = <Devices />;
  else if (room) page = <RoomPage id={room[1]} />;
  return (
    <ThemeProvider theme={theme}>
      <CssBaseline />
      <Layout>{page}</Layout>
    </ThemeProvider>
  );
};

const root = document.getElementById('root');
if (root) {
  createRoot(root).render(
    <StrictMode>
      <App />
    </StrictMode>,
  );
}
