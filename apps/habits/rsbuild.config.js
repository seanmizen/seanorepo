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
    port: 4140,
    // The dev server sends /api to the backend (habits-be). In production,
    // cloudflared does this. Docker dev sets API_PROXY_TARGET.
    proxy: {
      '/api': process.env.API_PROXY_TARGET || 'http://localhost:4141',
    },
    historyApiFallback: true,
  },
});
