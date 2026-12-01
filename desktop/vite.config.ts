import { svelte } from '@sveltejs/vite-plugin-svelte'
import { defineConfig } from 'vite'
import { readFileSync } from 'node:fs'

// The desktop app's Content-Security-Policy, from tauri.conf.json, enforced by
// `vite preview` too. A policy that would stop MuJoCo's wasm or onnxruntime in
// the desktop app then fails the browser check on this machine first.
const csp = JSON.parse(readFileSync(new URL('./src-tauri/tauri.conf.json', import.meta.url), 'utf8')).app.security.csp
const cspHeader = Object.entries(csp).map(([k, v]) => `${k} ${v}`).join('; ')

// Relative base: the same build runs from a web origin, a sub-path, and Tauri's
// own scheme. The practice duck is served from ./bench/ (vendored, pinned).
export default defineConfig({
  base: './',
  plugins: [svelte()],
  clearScreen: false,
  server: { port: 5181, strictPort: true, host: '127.0.0.1' },
  preview: { headers: { 'Content-Security-Policy': cspHeader } },
  build: { target: 'es2022', chunkSizeWarningLimit: 900 },
  test: { environment: 'node' },
})
