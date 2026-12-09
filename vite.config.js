import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// https://vite.dev/config/
export default defineConfig({
  plugins: [react()],
  server: {
    // En desarrollo, redirige /api a la API local (backend/)
    proxy: { '/api': 'http://localhost:3000' },
  },
})
