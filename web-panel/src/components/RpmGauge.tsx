import { MAX_RPM } from "../mqtt/protocol";

const START = -225; // 각도(도): 왼쪽 아래
const SWEEP = 270;
const R = 80;
const CX = 100;
const CY = 100;

function polar(deg: number, r = R) {
  const rad = (deg * Math.PI) / 180;
  return { x: CX + r * Math.cos(rad), y: CY + r * Math.sin(rad) };
}

function arc(fromDeg: number, toDeg: number) {
  const a = polar(fromDeg);
  const b = polar(toDeg);
  const large = toDeg - fromDeg > 180 ? 1 : 0;
  return `M ${a.x} ${a.y} A ${R} ${R} 0 ${large} 1 ${b.x} ${b.y}`;
}

const clamp01 = (v: number) => Math.min(1, Math.max(0, v));

export function RpmGauge({ rpm, targetRpm }: { rpm: number | null; targetRpm: number | null }) {
  const ratio = clamp01((rpm ?? 0) / MAX_RPM);
  const end = START + SWEEP * ratio;
  const targetDeg = START + SWEEP * clamp01((targetRpm ?? 0) / MAX_RPM);
  const t1 = polar(targetDeg, R - 12);
  const t2 = polar(targetDeg, R + 12);

  return (
    <svg viewBox="0 0 200 175" className="gauge" role="img" aria-label={`현재 ${rpm ?? 0} rpm`}>
      <path d={arc(START, START + SWEEP)} className="gauge-track" />
      {ratio > 0.001 && <path d={arc(START, end)} className="gauge-value" />}
      {[0, 3000, 6000, 9000, 12000].map((v) => {
        const p = polar(START + (SWEEP * v) / MAX_RPM, R + 20);
        return (
          <text key={v} x={p.x} y={p.y} className="gauge-tick">
            {v / 1000}k
          </text>
        );
      })}
      {targetRpm !== null && (
        <line x1={t1.x} y1={t1.y} x2={t2.x} y2={t2.y} className="gauge-target" />
      )}
      <text x={CX} y={CY + 2} className="gauge-number">
        {rpm === null ? "—" : Math.round(rpm).toLocaleString()}
      </text>
      <text x={CX} y={CY + 24} className="gauge-unit">
        RPM
      </text>
      <text x={CX} y={CY + 62} className="gauge-sub">
        목표 {targetRpm === null ? "—" : Math.round(targetRpm).toLocaleString()}
      </text>
    </svg>
  );
}
