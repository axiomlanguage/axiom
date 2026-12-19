// A dial for a number of a range. Drag around it, or use the arrow keys.
//
// The editor draws this component for a value whose type a function draws
// with it, `dial: Angle -> Dial ! {}` (shown.axiom). It is given the value, what the value is (`name`, `type`,
// `bounds`: the ends and the step of its set) and `change`. What it changes
// is written into the text only if the set holds it.
import { useRef } from "preact/hooks";

const SIZE = 132, RADIUS = 50, SWEEP = 270, START = 135;

export default function Dial({ value, name, bounds, change }) {
  const low = bounds?.low ?? 0, high = bounds?.high ?? 100;
  const step = bounds?.step ?? (high - low <= 10 ? 0.1 : 1);
  const dial = useRef(null);
  const share = Math.min(1, Math.max(0, (value - low) / (high - low)));

  const point = part => {
    const angle = (START + part * SWEEP) * Math.PI / 180;
    return [SIZE / 2 + RADIUS * Math.cos(angle), SIZE / 2 + RADIUS * Math.sin(angle)];
  };
  const arc = part => {
    const [x0, y0] = point(0), [x1, y1] = point(part);
    return `M${x0},${y0} A${RADIUS},${RADIUS} 0 ${part * SWEEP > 180 ? 1 : 0} 1 ${x1},${y1}`;
  };
  // The number of the set that is nearest to any number.
  const near = n => Math.min(high, Math.max(low, low + Math.round((n - low) / step) * step));

  const turned = event => {
    const box = dial.current.getBoundingClientRect();
    const angle = Math.atan2(event.clientY - box.top - box.height / 2, event.clientX - box.left - box.width / 2) * 180 / Math.PI;
    // Clockwise from where the arc starts; the open part under it belongs to the nearer end.
    const around = (angle - START + 720) % 360;
    const part = around <= SWEEP ? around / SWEEP : around > (SWEEP + 360) / 2 ? 0 : 1;
    change(near(low + part * (high - low)));
  };
  const keyed = event => {
    const by = { ArrowUp: 1, ArrowRight: 1, ArrowDown: -1, ArrowLeft: -1 }[event.key];
    if (!by) return;
    event.preventDefault();
    change(near(value + by * step));
  };

  const [x, y] = point(share);
  return (
    <div style="display:flex;align-items:center;gap:16px;padding:4px 0">
      <svg ref={dial} width={SIZE} height={SIZE} viewBox={`0 0 ${SIZE} ${SIZE}`} tabindex="0"
        role="slider" aria-label={name} aria-valuemin={low} aria-valuemax={high} aria-valuenow={value}
        style="cursor:grab;touch-action:none;outline:none"
        onPointerDown={event => { event.currentTarget.setPointerCapture(event.pointerId); turned(event); }}
        onPointerMove={event => event.buttons && turned(event)}
        onKeyDown={keyed}>
        <path d={arc(1)} fill="none" stroke="var(--line)" stroke-width="8" stroke-linecap="round" />
        {share > 0 && <path d={arc(share)} fill="none" stroke="var(--accent)" stroke-width="8" stroke-linecap="round" />}
        <circle cx={x} cy={y} r="7" fill="var(--ground)" stroke="var(--accent)" stroke-width="3" />
        <text x={SIZE / 2} y={SIZE / 2 + 7} text-anchor="middle" fill="var(--fg)" font-size="22">{value}</text>
      </svg>
      <div style="color:var(--muted)">
        <div style="color:var(--fg)">{name}</div>
        <div>{low} to {high}, in steps of {step}</div>
      </div>
    </div>
  );
}
