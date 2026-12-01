import mqtt, { type MqttClient } from "mqtt";
import { useCallback, useEffect, useRef, useState } from "react";
import {
  type Ack,
  type CommandAction,
  type MachineState,
  type Telemetry,
  appendHistory,
  buildCommand,
  parseAck,
  parseOnline,
  parseState,
  parseTelemetry,
  topicsFor,
} from "./protocol";

export type ConnectionStatus = "connecting" | "connected" | "reconnecting" | "disconnected";

export interface CommandLogEntry {
  id: string;
  action: CommandAction;
  value?: number;
  sentAt: number;
  ack?: Ack;
}

const HISTORY_SIZE = 300; // 10Hz 기준 30초
const ACK_TIMEOUT_MS = 3000;
const LOG_SIZE = 12;

export function useCncMqtt(url: string, machineId: string) {
  const [connection, setConnection] = useState<ConnectionStatus>("connecting");
  const [lastError, setLastError] = useState<string | null>(null);
  const [online, setOnline] = useState<boolean | null>(null);
  const [state, setState] = useState<MachineState | null>(null);
  const [telemetry, setTelemetry] = useState<Telemetry | null>(null);
  const [history, setHistory] = useState<Telemetry[]>([]);
  const [log, setLog] = useState<CommandLogEntry[]>([]);

  const clientRef = useRef<MqttClient | null>(null);
  const pending = useRef(new Map<string, { resolve: (a: Ack) => void; timer: number }>());

  useEffect(() => {
    const topics = topicsFor(machineId);
    setConnection("connecting");
    setOnline(null);
    setState(null);
    setTelemetry(null);
    setHistory([]);

    const client = mqtt.connect(url, {
      clientId: `web-panel-${Math.random().toString(16).slice(2, 10)}`,
      reconnectPeriod: 2000,
      connectTimeout: 5000,
      clean: true,
    });
    clientRef.current = client;

    client.on("connect", () => {
      setConnection("connected");
      setLastError(null);
      client.subscribe([topics.state, topics.telemetry, topics.online, topics.ack], { qos: 1 });
    });
    client.on("reconnect", () => setConnection("reconnecting"));
    client.on("close", () => setConnection((c) => (c === "reconnecting" ? c : "disconnected")));
    client.on("offline", () => setConnection("disconnected"));
    client.on("error", (err) => setLastError(err.message));

    client.on("message", (topic, payload) => {
      const raw = payload.toString();
      switch (topic) {
        case topics.telemetry: {
          const t = parseTelemetry(raw);
          if (t) {
            setTelemetry(t);
            setHistory((h) => appendHistory(h, t, HISTORY_SIZE));
          }
          break;
        }
        case topics.state: {
          setState(parseState(raw));
          break;
        }
        case topics.online: {
          setOnline(parseOnline(raw));
          break;
        }
        case topics.ack: {
          const ack = parseAck(raw);
          if (!ack?.id) break;
          const p = pending.current.get(ack.id);
          if (p) {
            window.clearTimeout(p.timer);
            pending.current.delete(ack.id);
            p.resolve(ack);
          }
          break;
        }
      }
    });

    const pend = pending.current;
    return () => {
      for (const [id, p] of pend) {
        window.clearTimeout(p.timer);
        p.resolve({ id, action: null, ok: false, error: "NOT_CONNECTED" });
      }
      pend.clear();
      client.end(true);
      clientRef.current = null;
    };
  }, [url, machineId]);

  const sendCommand = useCallback(
    (action: CommandAction, value?: number): Promise<Ack> => {
      const cmd = buildCommand(action, value);
      const entry: CommandLogEntry = { id: cmd.id, action, value: cmd.value, sentAt: Date.now() };
      setLog((l) => [entry, ...l].slice(0, LOG_SIZE));

      const finish = (ack: Ack) => {
        setLog((l) => l.map((e) => (e.id === cmd.id ? { ...e, ack } : e)));
        return ack;
      };

      const client = clientRef.current;
      if (!client?.connected) {
        return Promise.resolve(finish({ id: cmd.id, action, ok: false, error: "NOT_CONNECTED" }));
      }

      return new Promise<Ack>((resolve) => {
        const timer = window.setTimeout(() => {
          pending.current.delete(cmd.id);
          resolve({ id: cmd.id, action, ok: false, error: "TIMEOUT" });
        }, ACK_TIMEOUT_MS);
        pending.current.set(cmd.id, { resolve, timer });
        client.publish(topicsFor(machineId).cmd, JSON.stringify(cmd), { qos: 1 });
      }).then(finish);
    },
    [machineId],
  );

  return { connection, lastError, online, state, telemetry, history, log, sendCommand };
}
