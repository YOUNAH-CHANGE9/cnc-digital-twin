/**
 * E2E: mqtt.js(WebSocket, 브라우저와 동일 라이브러리) ↔ Mosquitto ↔ Python 시뮬레이터(실제 프로세스)
 * 브로커(ws://127.0.0.1:9001)나 simulator/.venv 가 없으면 skip 됩니다.
 */
import { type ChildProcess, spawn } from "node:child_process";
import { existsSync } from "node:fs";
import net from "node:net";
import path from "node:path";
import { fileURLToPath } from "node:url";
import mqtt, { type MqttClient } from "mqtt";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { type Ack, buildCommand, parseAck, parseState, parseTelemetry, topicsFor } from "./protocol";

const SIM_DIR = path.resolve(fileURLToPath(new URL(".", import.meta.url)), "../../../simulator");
const PY = path.join(SIM_DIR, ".venv", process.platform === "win32" ? "Scripts/python.exe" : "bin/python");
const WS_URL = process.env.E2E_MQTT_URL ?? "ws://127.0.0.1:9001";

function portOpen(port: number): Promise<boolean> {
  return new Promise((resolve) => {
    const s = net.connect({ host: "127.0.0.1", port }, () => {
      s.destroy();
      resolve(true);
    });
    s.on("error", () => resolve(false));
    s.setTimeout(1000, () => {
      s.destroy();
      resolve(false);
    });
  });
}

const available = (await portOpen(1883)) && (await portOpen(9001)) && existsSync(PY);
const machineId = `e2e-${Math.random().toString(16).slice(2, 10)}`;
const topics = topicsFor(machineId);

type Msg = { topic: string; payload: string };

describe.skipIf(!available)("E2E: 웹 프로토콜 ↔ Python 시뮬레이터", () => {
  let sim: ChildProcess;
  let client: MqttClient;
  const received: Msg[] = [];
  const waiters: Array<() => void> = [];

  function waitFor<T>(topic: string, parse: (raw: string) => T | null, pred: (v: T) => boolean, timeout = 8000) {
    return new Promise<T>((resolve, reject) => {
      let seen = 0;
      const check = () => {
        for (; seen < received.length; seen++) {
          const m = received[seen];
          if (m.topic !== topic) continue;
          const v = parse(m.payload);
          if (v !== null && pred(v)) {
            clearTimeout(timer);
            waiters.splice(waiters.indexOf(check), 1);
            resolve(v);
            return;
          }
        }
      };
      const timer = setTimeout(() => {
        waiters.splice(waiters.indexOf(check), 1);
        reject(new Error(`${topic} 대기 시간 초과`));
      }, timeout);
      waiters.push(check);
      check();
    });
  }

  function send(action: Parameters<typeof buildCommand>[0], value?: number): Promise<Ack> {
    const cmd = buildCommand(action, value);
    const p = waitFor(topics.ack, parseAck, (a) => a.id === cmd.id);
    client.publish(topics.cmd, JSON.stringify(cmd), { qos: 1 });
    return p;
  }

  beforeAll(async () => {
    client = mqtt.connect(WS_URL, { clientId: `e2e-${machineId}`, reconnectPeriod: 0 });
    await new Promise<void>((res, rej) => {
      client.once("connect", () => res());
      client.once("error", rej);
    });
    client.on("message", (topic, payload) => {
      received.push({ topic, payload: payload.toString() });
      for (const w of [...waiters]) w();
    });
    await client.subscribeAsync(`${topics.base}/#`, { qos: 1 });

    sim = spawn(PY, ["-m", "cnc_sim", "--machine-id", machineId, "--accel", "6000", "--log-level", "WARNING"], {
      cwd: SIM_DIR,
      stdio: "inherit",
    });
    await waitFor(topics.online, (r) => r, (r) => r === "online", 15000);
  }, 20000);

  afterAll(async () => {
    sim?.kill();
    if (client?.connected) {
      await client.publishAsync(topics.state, "", { qos: 1, retain: true });
      await client.publishAsync(topics.online, "", { qos: 1, retain: true });
      await client.endAsync();
    }
  });

  it("초기 상태 IDLE 수신", async () => {
    const s = await waitFor(topics.state, parseState, () => true);
    expect(s.status).toBe("IDLE");
  });

  it("RPM 변경 → 가동 → RUNNING, 텔레메트리 rpm 도달", async () => {
    expect((await send("set_rpm", 4500)).ok).toBe(true);
    expect((await send("start")).ok).toBe(true);
    await waitFor(topics.state, parseState, (s) => s.status === "RUNNING" && s.targetRpm === 4500);
    const t = await waitFor(topics.telemetry, parseTelemetry, (t) => t.rpm === 4500);
    expect(t.status).toBe("RUNNING");
  });

  it("범위 밖 RPM 은 RPM_OUT_OF_RANGE 로 거부 (서버측 검증)", async () => {
    // 웹은 buildCommand 에서 막으므로 직접 페이로드를 만들어 서버 검증 확인
    const p = waitFor(topics.ack, parseAck, (a) => a.id === "raw-oor");
    client.publish(topics.cmd, JSON.stringify({ id: "raw-oor", action: "set_rpm", value: 50000 }), { qos: 1 });
    const ack = await p;
    expect(ack.ok).toBe(false);
    expect(ack.error).toBe("RPM_OUT_OF_RANGE");
  });

  it("정지 → IDLE, rpm 0", async () => {
    expect((await send("stop")).ok).toBe(true);
    await waitFor(topics.state, parseState, (s) => s.status === "IDLE");
    await waitFor(topics.telemetry, parseTelemetry, (t) => t.rpm === 0);
  });

  it("시뮬레이터 프로세스 종료 시 offline", async () => {
    sim.kill("SIGKILL");
    await waitFor(topics.online, (r) => r, (r) => r === "offline", 20000);
  }, 25000);
});
