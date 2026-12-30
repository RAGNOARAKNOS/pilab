import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

// Fonts stay as separate files so browsers fetch only the ones they need.
export default defineConfig({ plugins: [react()], build: { assetsInlineLimit: 0 } });
