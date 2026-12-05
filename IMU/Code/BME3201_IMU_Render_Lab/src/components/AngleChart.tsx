import { memo, useMemo } from 'react';
import { angleKeys, angleStyle, type AnglePoint, type AngleKey } from '../imu/imuAssessment.ts';

const layout = { w: 880, h: 160, x: 48, y: 11, plotW: 817, plotH: 117 };
const ticks = [-30, 0, 30, 60, 90, 120, 150, 180];
const y = (degrees: number) => layout.y + (180 - degrees) / 210 * layout.plotH;

function Trace({ points, start, end, highlight }: {
  points: readonly AnglePoint[]; start: number; end: number; highlight: AngleKey | null;
}) {
  const paths = useMemo(() => angleKeys.map((key) => {
    let drawing = false;
    let previous = -Infinity;
    let path = '';
    const spacing = Math.max(1, Math.floor(points.length / (layout.plotW * 2)));
    points.forEach(({ t, angles }, index) => {
      const value = angles[key];
      if (value === null || t - previous > .21) drawing = false;
      previous = t;
      if (value === null || (index % spacing && index !== points.length - 1 && drawing)) return;
      const px = layout.x + (t - start) / (end - start) * layout.plotW;
      path += (drawing ? 'L' : 'M') + px.toFixed(2) + ' ' + y(value).toFixed(2);
      drawing = true;
    });
    return path;
  }), [points, start, end]);
  return angleKeys.map((key, i) => <path key={key} d={paths[i]} stroke={angleStyle[key].color} fill="none"
    strokeWidth={highlight === key ? 3.2 : 2.1} opacity={!highlight || highlight === key ? 1 : .28}
    vectorEffect="non-scaling-stroke" />);
}

const MemoTrace = memo(Trace);
export default function AngleChart({ points, start, end, cursor, highlight, seek }: {
  points: readonly AnglePoint[]; start: number; end: number; cursor?: number; highlight: AngleKey | null; seek?: (t: number) => void;
}) {
  const last = Math.max(start + .01, end);
  const x = (time: number) => layout.x + (time - start) / (last - start) * layout.plotW;
  const t = Array.from({ length: 9 }, (_, i) => start + (last - start) * i / 8);
  return <svg className="angle-chart" viewBox={'0 0 ' + layout.w + ' ' + layout.h} role="img" aria-label="Joint angles in degrees over time"
    onClick={seek && ((event) => {
      const bounds = event.currentTarget.getBoundingClientRect();
      const fraction = ((event.clientX - bounds.left) / bounds.width * layout.w - layout.x) / layout.plotW;
      seek(start + (last - start) * Math.max(0, Math.min(1, fraction)));
    })}>
    <defs><clipPath id="plot"><rect x={layout.x} y={layout.y} width={layout.plotW} height={layout.plotH} /></clipPath></defs>
    {ticks.map((value) => <g key={value}><line className={value === 0 ? 'zero' : ''} x1={layout.x} x2={layout.x + layout.plotW} y1={y(value)} y2={y(value)} />
      <text x={layout.x - 8} y={y(value) + 4} textAnchor="end">{value}°</text></g>)}
    {t.map((value, i) => <g key={i}><line x1={x(value)} x2={x(value)} y1={layout.y} y2={layout.y + layout.plotH} />
      <text x={x(value)} y="145" textAnchor="middle">{value.toFixed(1)}s</text></g>)}
    <g clipPath="url(#plot)">
      <MemoTrace points={points} start={start} end={last} highlight={highlight} />
      {cursor !== undefined && <line className="playhead" x1={x(cursor)} x2={x(cursor)} y1={layout.y} y2={layout.y + layout.plotH} />}
    </g>
  </svg>;
}
