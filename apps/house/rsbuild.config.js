import { defineConfig } from '@rsbuild/core';
import { pluginReact } from '@rsbuild/plugin-react';

export default defineConfig({
  plugins: [pluginReact()],
  source: {
    entry: { index: './src/index.tsx' },
  },
  html: {
    template: './public/index.html',
  },
  server: {
    port: 4130,
    // The dev server sends /api to the backend (house-be). In production,
    // cloudflared does this. Docker dev sets API_PROXY_TARGET.
    proxy: {
      '/api': process.env.API_PROXY_TARGET || 'http://localhost:4131',
    },
    // /admin, /admin/rooms/..., /admin/devices and /panel are pages of the
    // same app.
    historyApiFallback: true,
  },
});
