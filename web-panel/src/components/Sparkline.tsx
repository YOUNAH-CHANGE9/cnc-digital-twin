interface Props {
  label: string;
  unit: string;
  values: number[];
  min?: number;
  max?: number;
  digits?: number;
  warnAt?: number;
}

const W = 300;
const H = 70;

export function Sparkline({ label, unit, values, min, max, digits = 1, warnAt }: Props) {
  const last = values.length ? values[values.length - 1] : null;
  const lo = min ?? Math.min(...values, 0);
  const hi = Math.max(max ?? Math.max(...values, 1), lo + 1e-6);
  const y = (v: number) => H - ((v - lo) / (hi - lo)) * H;
  const step = values.length > 1 ? W / (values.length - 1) : 0;
  const points = values.map((v, i) => `${(i * step).toFixed(1)},${y(v).toFixed(1)}`).join(" ");
  const warn = warnAt !== undefined && last !== null && last >= warnAt;

  return (
    <div className={`spark ${warn ? "warn" : ""}`}>
      <div className="spark-head">
        <span className="spark-label">{label}</span>
        <span className="spark-value">
          {last === null ? "—" : last.toFixed(digits)}
          <small> {unit}</small>
        </span>
      </div>
      <svg viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="none" className="spark-svg">
        {warnAt !== undefined && warnAt <= hi && (
          <line x1={0} x2={W} y1={y(warnAt)} y2={y(warnAt)} className="spark-warn-line" />
        )}
        {values.length > 1 && <polyline points={points} className="spark-line" />}
      </svg>
    </div>
  );
}
