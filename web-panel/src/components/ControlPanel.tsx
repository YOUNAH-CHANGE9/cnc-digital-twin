import { type FormEvent, useEffect, useState } from "react";
import type { Ack, CommandAction, MachineStatus } from "../mqtt/protocol";
import { MAX_RPM, describeError, validateRpm } from "../mqtt/protocol";

interface Props {
  enabled: boolean;
  status: MachineStatus | null;
  targetRpm: number | null;
  onCommand: (action: CommandAction, value?: number) => Promise<Ack>;
}

const PRESETS = [3000, 6000, 9000, 12000];

export function ControlPanel({ enabled, status, targetRpm, onCommand }: Props) {
  const [rpmInput, setRpmInput] = useState("3000");
  const [touched, setTouched] = useState(false);
  const [busy, setBusy] = useState<CommandAction | null>(null);
  const [feedback, setFeedback] = useState<{ ok: boolean; text: string } | null>(null);

  // 사용자가 입력하기 전에는 설비의 목표 RPM 을 따라감
  useEffect(() => {
    if (!touched && targetRpm !== null) setRpmInput(String(Math.round(targetRpm)));
  }, [targetRpm, touched]);

  const rpmValue = Number(rpmInput);
  const rpmError = rpmInput.trim() === "" ? "값을 입력하세요" : validateRpm(rpmValue);

  async function run(action: CommandAction, value?: number) {
    setBusy(action);
    setFeedback(null);
    try {
      const ack = await onCommand(action, value);
      setFeedback(
        ack.ok
          ? { ok: true, text: `${labelOf(action, value)} 완료` }
          : { ok: false, text: `${labelOf(action, value)} 실패: ${ack.message ?? describeError(ack.error)}` },
      );
      if (ack.ok && action === "set_rpm") setTouched(false);
    } catch (e) {
      setFeedback({ ok: false, text: (e as Error).message });
    } finally {
      setBusy(null);
    }
  }

  function submitRpm(e: FormEvent) {
    e.preventDefault();
    if (!rpmError) void run("set_rpm", rpmValue);
  }

  const isAlarm = status === "ALARM";
  const isMoving = status === "STARTING" || status === "RUNNING";

  return (
    <section className="card controls">
      <h2>설비 조작</h2>
      <div className="btn-row">
        <button
          className="btn btn-start"
          disabled={!enabled || busy !== null || isAlarm || isMoving}
          onClick={() => run("start")}
        >
          ▶ 가동
        </button>
        <button
          className="btn btn-stop"
          disabled={!enabled || busy !== null || !isMoving}
          onClick={() => run("stop")}
        >
          ■ 정지
        </button>
        <button
          className="btn btn-reset"
          disabled={!enabled || busy !== null || !isAlarm}
          onClick={() => run("reset")}
        >
          ⟲ 알람 해제
        </button>
      </div>

      <form className="rpm-form" onSubmit={submitRpm}>
        <label htmlFor="rpm">목표 RPM</label>
        <div className="rpm-input-row">
          <input
            id="rpm"
            type="number"
            min={0}
            max={MAX_RPM}
            step={100}
            value={rpmInput}
            onChange={(e) => {
              setTouched(true);
              setRpmInput(e.target.value);
            }}
            aria-invalid={rpmError !== null}
          />
          <button className="btn" type="submit" disabled={!enabled || busy !== null || rpmError !== null}>
            적용
          </button>
        </div>
        <input
          type="range"
          min={0}
          max={MAX_RPM}
          step={100}
          value={Number.isFinite(rpmValue) ? Math.min(MAX_RPM, Math.max(0, rpmValue)) : 0}
          onChange={(e) => {
            setTouched(true);
            setRpmInput(e.target.value);
          }}
          aria-label="목표 RPM 슬라이더"
        />
        <div className="preset-row">
          {PRESETS.map((p) => (
            <button
              key={p}
              type="button"
              className="chip"
              disabled={!enabled || busy !== null}
              onClick={() => {
                setRpmInput(String(p));
                void run("set_rpm", p);
              }}
            >
              {p.toLocaleString()}
            </button>
          ))}
        </div>
        {rpmError && touched && <p className="field-error">{rpmError}</p>}
      </form>

      {feedback && <p className={`feedback ${feedback.ok ? "ok" : "bad"}`}>{feedback.text}</p>}
      {!enabled && <p className="hint">브로커 연결과 설비 온라인 상태를 확인하세요.</p>}
    </section>
  );
}

function labelOf(action: CommandAction, value?: number) {
  switch (action) {
    case "start":
      return "가동";
    case "stop":
      return "정지";
    case "reset":
      return "알람 해제";
    case "set_rpm":
      return `RPM ${value?.toLocaleString()} 설정`;
  }
}
