// MQTT 토픽/페이로드 정의. 명세: docs/mqtt-topics.md (Python cnc_sim 과 동일해야 함)

export const TOPIC_PREFIX = "sim/cnc";
export const MAX_RPM = 12000;
export const MIN_RPM = 0;

export type MachineStatus = "IDLE" | "STARTING" | "RUNNING" | "STOPPING" | "ALARM";
export const MACHINE_STATUSES: readonly MachineStatus[] = [
  "IDLE",
  "STARTING",
  "RUNNING",
  "STOPPING",
  "ALARM",
];

export type CommandAction = "start" | "stop" | "set_rpm" | "reset";

export interface CommandPayload {
  id: string;
  action: CommandAction;
  value?: number;
}

export interface Telemetry {
  rpm: number;
  targetRpm: number;
  spindleLoad: number;
  temperature: number;
  vibration: number;
  status: MachineStatus;
  ts: number;
}

export interface MachineState {
  status: MachineStatus;
  targetRpm: number;
  alarm: string | null;
  ts: number;
}

export interface Ack {
  id: string | null;
  action: string | null;
  ok: boolean;
  error?: string;
  message?: string;
  ts?: number;
}

export interface Topics {
  base: string;
  cmd: string;
  ack: string;
  state: string;
  telemetry: string;
  online: string;
}

const VALID_ID = /^[A-Za-z0-9_-]{1,64}$/;

export function topicsFor(machineId: string): Topics {
  if (!VALID_ID.test(machineId)) {
    throw new Error(`machineId 는 영문/숫자/_/- 1~64자여야 합니다: ${machineId}`);
  }
  const base = `${TOPIC_PREFIX}/${machineId}`;
  return {
    base,
    cmd: `${base}/cmd`,
    ack: `${base}/ack`,
    state: `${base}/state`,
    telemetry: `${base}/telemetry`,
    online: `${base}/online`,
  };
}

/** RPM 입력 검증. 정상이면 null, 아니면 사용자에게 보여줄 메시지. */
export function validateRpm(value: number): string | null {
  if (!Number.isFinite(value)) return "숫자를 입력하세요";
  if (value < MIN_RPM || value > MAX_RPM) return `${MIN_RPM} ~ ${MAX_RPM} 범위로 입력하세요`;
  return null;
}

let counter = 0;
export function newCommandId(): string {
  counter = (counter + 1) % 1_000_000;
  return `web-${Date.now().toString(36)}-${counter.toString(36)}`;
}

export function buildCommand(
  action: CommandAction,
  value?: number,
  id: string = newCommandId(),
): CommandPayload {
  if (action === "set_rpm") {
    if (value === undefined) throw new Error("set_rpm 에는 value 가 필요합니다");
    const err = validateRpm(value);
    if (err) throw new Error(err);
    return { id, action, value: Math.round(value) };
  }
  return { id, action };
}

// ---------------------------------------------------------------- 파싱
type Json = Record<string, unknown>;

function parseObject(raw: string): Json | null {
  try {
    const v: unknown = JSON.parse(raw);
    return v !== null && typeof v === "object" && !Array.isArray(v) ? (v as Json) : null;
  } catch {
    return null;
  }
}

const isNum = (v: unknown): v is number => typeof v === "number" && Number.isFinite(v);
const isStatus = (v: unknown): v is MachineStatus =>
  typeof v === "string" && (MACHINE_STATUSES as readonly string[]).includes(v);

export function parseTelemetry(raw: string): Telemetry | null {
  const o = parseObject(raw);
  if (!o) return null;
  const { rpm, targetRpm, spindleLoad, temperature, vibration, status, ts } = o;
  if (
    !isNum(rpm) || !isNum(targetRpm) || !isNum(spindleLoad) || !isNum(temperature) ||
    !isNum(vibration) || !isStatus(status) || !isNum(ts)
  ) {
    return null;
  }
  return { rpm, targetRpm, spindleLoad, temperature, vibration, status, ts };
}

export function parseState(raw: string): MachineState | null {
  const o = parseObject(raw);
  if (!o) return null;
  const { status, targetRpm, alarm, ts } = o;
  if (!isStatus(status) || !isNum(targetRpm) || !isNum(ts)) return null;
  if (alarm !== null && typeof alarm !== "string") return null;
  return { status, targetRpm, alarm, ts };
}

export function parseAck(raw: string): Ack | null {
  const o = parseObject(raw);
  if (!o || typeof o.ok !== "boolean") return null;
  return {
    id: typeof o.id === "string" ? o.id : null,
    action: typeof o.action === "string" ? o.action : null,
    ok: o.ok,
    error: typeof o.error === "string" ? o.error : undefined,
    message: typeof o.message === "string" ? o.message : undefined,
    ts: isNum(o.ts) ? o.ts : undefined,
  };
}

export function parseOnline(raw: string): boolean | null {
  if (raw === "online") return true;
  if (raw === "offline") return false;
  return null; // 빈 페이로드(retained 삭제) 등
}

// ---------------------------------------------------------------- 표시용
export const STATUS_LABEL: Record<MachineStatus, string> = {
  IDLE: "대기",
  STARTING: "가속 중",
  RUNNING: "가동",
  STOPPING: "감속 중",
  ALARM: "알람",
};

const ERROR_LABEL: Record<string, string> = {
  RPM_OUT_OF_RANGE: "RPM 범위를 벗어났습니다",
  ALARM_ACTIVE: "알람 상태입니다. 알람 해제 후 가동하세요",
  TARGET_RPM_ZERO: "목표 RPM 이 0 입니다",
  RPM_NOT_ZERO: "주축이 완전히 정지한 뒤 해제하세요",
  TEMPERATURE_HIGH: "온도가 충분히 내려간 뒤 해제하세요",
  INVALID_JSON: "잘못된 명령 형식",
  INVALID_PAYLOAD: "잘못된 명령 형식",
  INVALID_VALUE: "잘못된 값",
  UNKNOWN_ACTION: "알 수 없는 명령",
  TIMEOUT: "설비 응답 없음 (시뮬레이터 실행 여부 확인)",
  NOT_CONNECTED: "브로커에 연결되지 않았습니다",
};

export const ALARM_LABEL: Record<string, string> = {
  OVER_TEMPERATURE: "주축 과열",
};

export function describeError(code: string | undefined): string {
  if (!code) return "알 수 없는 오류";
  return ERROR_LABEL[code] ?? code;
}

// ---------------------------------------------------------------- 히스토리
export function appendHistory<T>(history: readonly T[], item: T, max: number): T[] {
  const next = history.length >= max ? history.slice(history.length - max + 1) : history.slice();
  next.push(item);
  return next;
}
