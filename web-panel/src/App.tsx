import { useMemo, useState } from "react";
import { ControlPanel } from "./components/ControlPanel";
import { RpmGauge } from "./components/RpmGauge";
import { Sparkline } from "./components/Sparkline";
import { ALARM_LABEL, STATUS_LABEL, describeError } from "./mqtt/protocol";
import { type ConnectionStatus, useCncMqtt } from "./mqtt/useCncMqtt";

const DEFAULT_URL = import.meta.env.VITE_MQTT_URL || "ws://127.0.0.1:9001";
const DEFAULT_MACHINE = import.meta.env.VITE_MACHINE_ID || "cnc-01";

function stored(key: string, fallback: string) {
  try {
    return localStorage.getItem(key) || fallback;
  } catch {
    return fallback;
  }
}
function store(key: string, value: string) {
  try {
    localStorage.setItem(key, value);
  } catch {
    /* 저장 불가 환경은 무시 */
  }
}

const CONNECTION_LABEL: Record<ConnectionStatus, string> = {
  connecting: "연결 중",
  connected: "연결됨",
  reconnecting: "재연결 중",
  disconnected: "연결 끊김",
};

export default function App() {
  const [url, setUrl] = useState(() => stored("cnc.url", DEFAULT_URL));
  const [machineId, setMachineId] = useState(() => stored("cnc.machine", DEFAULT_MACHINE));
  const [urlDraft, setUrlDraft] = useState(url);
  const [machineDraft, setMachineDraft] = useState(machineId);

  const { connection, lastError, online, state, telemetry, history, log, sendCommand } =
    useCncMqtt(url, machineId);

  const status = state?.status ?? telemetry?.status ?? null;
  const enabled = connection === "connected" && online === true;

  const series = useMemo(
    () => ({
      rpm: history.map((t) => t.rpm),
      temperature: history.map((t) => t.temperature),
      vibration: history.map((t) => t.vibration),
      load: history.map((t) => t.spindleLoad),
    }),
    [history],
  );

  function applyConnection() {
    const nextUrl = urlDraft.trim();
    const nextMachine = machineDraft.trim();
    if (!/^wss?:\/\//.test(nextUrl) || !/^[A-Za-z0-9_-]{1,64}$/.test(nextMachine)) return;
    store("cnc.url", nextUrl);
    store("cnc.machine", nextMachine);
    setUrl(nextUrl);
    setMachineId(nextMachine);
  }

  return (
    <div className="app">
      <header className="topbar">
        <div>
          <h1>CNC 가상 설비 조작 보드</h1>
          <p className="sim-only">시뮬레이션 전용 · 실제 산업용 설비와 연결되지 않습니다</p>
        </div>
        <form
          className="conn"
          onSubmit={(e) => {
            e.preventDefault();
            applyConnection();
          }}
        >
          <label>
            브로커
            <input value={urlDraft} onChange={(e) => setUrlDraft(e.target.value)} spellCheck={false} />
          </label>
          <label>
            설비 ID
            <input
              value={machineDraft}
              onChange={(e) => setMachineDraft(e.target.value)}
              spellCheck={false}
              className="short"
            />
          </label>
          <button className="btn small" type="submit">
            연결
          </button>
          <span className={`pill conn-${connection}`} data-testid="connection">
            브로커 {CONNECTION_LABEL[connection]}
          </span>
          <span
            className={`pill ${online === true ? "pill-ok" : online === false ? "pill-bad" : "pill-unknown"}`}
            data-testid="online"
          >
            설비 {online === true ? "온라인" : online === false ? "오프라인" : "정보 없음"}
          </span>
        </form>
      </header>
      {lastError && connection !== "connected" && <div className="banner bad">MQTT 오류: {lastError}</div>}

      <main className="grid">
        <section className="card status-card">
          <h2>{machineId}</h2>
          <div className={`status status-${status ?? "NONE"}`} data-testid="status">
            <span className="lamp" />
            {status ? STATUS_LABEL[status] : "—"}
            <small>{status ?? ""}</small>
          </div>
          {state?.alarm && (
            <p className="alarm-text">⚠ {ALARM_LABEL[state.alarm] ?? state.alarm}</p>
          )}
          <RpmGauge rpm={telemetry?.rpm ?? null} targetRpm={state?.targetRpm ?? telemetry?.targetRpm ?? null} />
        </section>

        <ControlPanel
          enabled={enabled}
          status={status}
          targetRpm={state?.targetRpm ?? null}
          onCommand={sendCommand}
        />

        <section className="card sensors">
          <h2>센서 (최근 30초)</h2>
          <Sparkline label="주축 회전수" unit="rpm" values={series.rpm} min={0} max={12000} digits={0} />
          <Sparkline label="주축 온도" unit="℃" values={series.temperature} min={20} max={100} warnAt={80} />
          <Sparkline label="진동" unit="mm/s" values={series.vibration} min={0} max={5} digits={2} />
          <Sparkline label="주축 부하" unit="%" values={series.load} min={0} max={100} />
        </section>

        <section className="card log">
          <h2>명령 기록</h2>
          {log.length === 0 ? (
            <p className="hint">아직 보낸 명령이 없습니다.</p>
          ) : (
            <ul>
              {log.map((e) => (
                <li key={e.id} className={e.ack ? (e.ack.ok ? "ok" : "bad") : "wait"}>
                  <time>{new Date(e.sentAt).toLocaleTimeString()}</time>
                  <code>
                    {e.action}
                    {e.value !== undefined ? ` ${e.value}` : ""}
                  </code>
                  <span>
                    {!e.ack ? "응답 대기" : e.ack.ok ? "OK" : (e.ack.message ?? describeError(e.ack.error))}
                  </span>
                </li>
              ))}
            </ul>
          )}
        </section>
      </main>
    </div>
  );
}
