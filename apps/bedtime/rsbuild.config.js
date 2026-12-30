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
    port: 4150,
    // The dev server sends /api to the backend (bedtime-be). In production,
    // cloudflared and the edge do this. Docker dev sets API_PROXY_TARGET.
    proxy: {
      '/api': process.env.API_PROXY_TARGET || 'http://localhost:4151',
    },
  },
});
