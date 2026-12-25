import tailwindcss from '@tailwindcss/vite';
import react from '@vitejs/plugin-react';
import path from 'path';
import { defineConfig } from 'vite';

export default defineConfig(() => ({
  plugins: [react(), tailwindcss()],
  resolve: {
    alias: {
      '@': path.resolve(__dirname, '.'),
    },
  },
  build: {
    // Modern browser baseline; avoids unnecessary legacy down-transforms.
    target: 'es2022',
  },
  server: {
    hmr: process.env.DISABLE_HMR !== 'true',
  },
}));
