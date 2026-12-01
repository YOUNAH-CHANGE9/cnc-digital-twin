import { describe, expect, it } from "vitest";
import {
  appendHistory,
  buildCommand,
  describeError,
  newCommandId,
  parseAck,
  parseOnline,
  parseState,
  parseTelemetry,
  topicsFor,
  validateRpm,
} from "./protocol";

describe("topicsFor", () => {
  it("Python 시뮬레이터와 같은 토픽을 만든다", () => {
    expect(topicsFor("cnc-01")).toEqual({
      base: "sim/cnc/cnc-01",
      cmd: "sim/cnc/cnc-01/cmd",
      ack: "sim/cnc/cnc-01/ack",
      state: "sim/cnc/cnc-01/state",
      telemetry: "sim/cnc/cnc-01/telemetry",
      online: "sim/cnc/cnc-01/online",
    });
  });

  it.each(["", "a/b", "x+", "#", "x".repeat(65)])("잘못된 설비 ID 거부: %s", (id) => {
    expect(() => topicsFor(id)).toThrow();
  });
});

describe("validateRpm", () => {
  it.each([0, 1, 6000, 12000])("허용: %d", (v) => expect(validateRpm(v)).toBeNull());
  it.each([-1, 12001, NaN, Infinity])("거부: %d", (v) => expect(validateRpm(v)).not.toBeNull());
});

describe("buildCommand", () => {
  it("start/stop/reset 은 value 없이 생성", () => {
    expect(buildCommand("start", undefined, "a")).toEqual({ id: "a", action: "start" });
    expect(buildCommand("stop", undefined, "b")).toEqual({ id: "b", action: "stop" });
    expect(buildCommand("reset", undefined, "c")).toEqual({ id: "c", action: "reset" });
  });

  it("set_rpm 은 정수로 반올림된 value 포함", () => {
    expect(buildCommand("set_rpm", 8000.4, "d")).toEqual({ id: "d", action: "set_rpm", value: 8000 });
  });

  it("set_rpm 범위 밖/누락 시 예외", () => {
    expect(() => buildCommand("set_rpm", 13000)).toThrow();
    expect(() => buildCommand("set_rpm")).toThrow();
  });

  it("id 는 매번 다르다", () => {
    const ids = new Set(Array.from({ length: 100 }, () => newCommandId()));
    expect(ids.size).toBe(100);
  });
});

describe("parseTelemetry", () => {
  const valid = {
    rpm: 1500.5, targetRpm: 3000, spindleLoad: 30.1, temperature: 31.2,
    vibration: 0.8, status: "STARTING", ts: 1764580000000,
  };

  it("정상 페이로드", () => {
    expect(parseTelemetry(JSON.stringify(valid))).toEqual(valid);
  });

  it.each([
    ["JSON 아님", "nope"],
    ["빈 문자열", ""],
    ["배열", "[]"],
    ["rpm 누락", JSON.stringify({ ...valid, rpm: undefined })],
    ["rpm 문자열", JSON.stringify({ ...valid, rpm: "1500" })],
    ["알 수 없는 status", JSON.stringify({ ...valid, status: "FLYING" })],
  ])("거부: %s", (_, raw) => {
    expect(parseTelemetry(raw)).toBeNull();
  });
});

describe("parseState", () => {
  it("정상 / 알람 포함", () => {
    expect(parseState('{"status":"IDLE","targetRpm":3000,"alarm":null,"ts":1}')).toEqual({
      status: "IDLE", targetRpm: 3000, alarm: null, ts: 1,
    });
    expect(parseState('{"status":"ALARM","targetRpm":12000,"alarm":"OVER_TEMPERATURE","ts":2}')?.alarm).toBe(
      "OVER_TEMPERATURE",
    );
  });

  it("retained 삭제(빈 페이로드)와 잘못된 값은 null", () => {
    expect(parseState("")).toBeNull();
    expect(parseState('{"status":"IDLE","targetRpm":3000,"alarm":5,"ts":1}')).toBeNull();
  });
});

describe("parseAck", () => {
  it("성공/실패 ack", () => {
    expect(parseAck('{"id":"a","action":"start","ok":true,"ts":5}')).toEqual({
      id: "a", action: "start", ok: true, error: undefined, message: undefined, ts: 5,
    });
    const bad = parseAck('{"id":"b","action":"set_rpm","ok":false,"error":"RPM_OUT_OF_RANGE","message":"범위"}');
    expect(bad?.ok).toBe(false);
    expect(bad?.error).toBe("RPM_OUT_OF_RANGE");
  });

  it("id 가 null 인 ack (JSON 파싱 실패 명령)", () => {
    expect(parseAck('{"id":null,"action":null,"ok":false,"error":"INVALID_JSON"}')?.id).toBeNull();
  });

  it("ok 없으면 null", () => {
    expect(parseAck('{"id":"a"}')).toBeNull();
  });
});

describe("parseOnline / describeError / appendHistory", () => {
  it("online 페이로드", () => {
    expect(parseOnline("online")).toBe(true);
    expect(parseOnline("offline")).toBe(false);
    expect(parseOnline("")).toBeNull();
  });

  it("에러 코드를 한국어로", () => {
    expect(describeError("RPM_OUT_OF_RANGE")).toContain("범위");
    expect(describeError("SOMETHING_NEW")).toBe("SOMETHING_NEW");
    expect(describeError(undefined)).toBe("알 수 없는 오류");
  });

  it("히스토리는 최대 길이를 유지하고 원본을 바꾸지 않는다", () => {
    const h = [1, 2, 3];
    expect(appendHistory(h, 4, 3)).toEqual([2, 3, 4]);
    expect(appendHistory(h, 4, 5)).toEqual([1, 2, 3, 4]);
    expect(h).toEqual([1, 2, 3]);
  });
});
