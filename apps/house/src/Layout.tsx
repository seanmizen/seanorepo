import {
  AppBar,
  Box,
  Button,
  Container,
  Link,
  Toolbar,
  Typography,
} from '@mui/material';
import type { ReactNode } from 'react';

/** The size of the tablet's screen (view.zig, W and H). */
const PANEL_W = 800;
const PANEL_H = 480;

/**
 * Opens the WASM panel view in a popup window of the tablet's size
 * (REQ-HOUSE-016). A second press brings the same window to the front.
 */
const openPanel = () => {
  const w = window.open(
    '/admin/panel',
    'house-panel',
    `popup,width=${PANEL_W},height=${PANEL_H}`,
  );
  w?.focus();
};

/** The pages of the dashboard. A new page is one more line here. */
const PAGES = [
  { href: '/admin', label: 'Rooms' },
  { href: '/admin/devices', label: 'Devices and tokens' },
];

const Layout = ({ children }: { children: ReactNode }) => {
  const path = window.location.pathname.replace(/\/+$/, '');
  return (
    <>
      <AppBar position="sticky" color="default" elevation={0}>
        <Toolbar variant="dense" sx={{ gap: 2 }}>
          <Typography variant="h6" component="a" href="/admin" color="inherit">
            house
          </Typography>
          {PAGES.map((p) => {
            const on =
              p.href === '/admin'
                ? path === '/admin' || path.startsWith('/admin/rooms')
                : path.startsWith(p.href);
            return (
              <Link
                key={p.href}
                href={p.href}
                underline={on ? 'always' : 'hover'}
                color={on ? 'primary' : 'inherit'}
              >
                {p.label}
              </Link>
            );
          })}
          <Box sx={{ flex: 1 }} />
          <Button variant="outlined" size="small" onClick={openPanel}>
            Open the panel
          </Button>
        </Toolbar>
      </AppBar>
      <Container maxWidth="lg" sx={{ py: 3 }}>
        {children}
      </Container>
    </>
  );
};

export { Layout };
