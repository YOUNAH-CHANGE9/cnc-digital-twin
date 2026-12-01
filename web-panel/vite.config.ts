import react from "@vitejs/plugin-react";
import { defineConfig } from "vitest/config";

export default defineConfig({
  plugins: [react()],
  // 저장소 루트의 .env (VITE_MQTT_URL, VITE_MACHINE_ID) 를 함께 사용
  envDir: "..",
  server: {
    host: "127.0.0.1", // 로컬 전용 - 외부 네트워크에 노출하지 않음
    port: 5173,
  },
  preview: {
    host: "127.0.0.1",
    port: 4173,
  },
  test: {
    environment: "node",
    include: ["src/**/*.test.ts"],
  },
});
