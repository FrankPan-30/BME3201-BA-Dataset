import { memo } from 'react';
import { clippedEmg, countsToUv, type EmgSample } from '../imu/acquisition.ts';
const modeName = { T: 'Internal test', N: 'Input short', E: 'External input · bench only' };
type ChartProps = { samples: readonly EmgSample[]; end: number; cursor?: number };
function ChannelChart({ samples, end, cursor, channel }: ChartProps & { channel: number }) {
  const start = end - 5;
  const rows = samples.filter((s) => s.t >= start && s.t <= end && (channel === 0 || s.channelCounts))
    .map(s => channel === 0 ? s : ({ ...s, counts: s.channelCounts![channel] }));
  const mean = rows.length ? rows.reduce((v, s) => v + countsToUv(s.counts), 0) / rows.length : 0;
  const scale = rows.reduce((max, s) => Math.max(max, Math.abs(countsToUv(s.counts) - mean)), 5) * 1.08;
  const x = (t: number) => 48 + (t - start) / 5 * 420;
  const y = (count: number) => 67 - (countsToUv(count) - mean) / scale * 46;
  const paths: string[] = [];
  let begin = 0;
  for (let i = 1; i <= rows.length; i++) {
    if (i < rows.length && rows[i].segment === rows[i - 1].segment && rows[i].mode === rows[i - 1].mode &&
        ((rows[i].adcIndex - rows[i - 1].adcIndex) >>> 0) === 1) continue;
    const run = rows.slice(begin, i); const step = Math.max(1, Math.ceil(run.length / 420));
    const points: EmgSample[] = [];
    for (let k = 0; k < run.length; k += step) {
      const bin = run.slice(k, k + step);
      let low = 0, high = 0;
      for (let j = 1; j < bin.length; j++) { if (bin[j].counts < bin[low].counts) low = j; if (bin[j].counts > bin[high].counts) high = j; }
      for (const j of [...new Set([0, low, high, bin.length - 1])].sort((a, b) => a - b)) points.push(bin[j]);
    }
    paths.push(points.map((s, k) => (k ? 'L' : 'M') + x(s.t).toFixed(2) + ',' + y(s.counts).toFixed(2)).join(''));
    begin = i;
  }
  const last = rows.at(-1);
  return <div className="emg-view">
    <div className="emg-heading"><strong>CH{channel + 1}</strong><span>{last ? modeName[last.mode] : 'Waiting for EMG packets'}</span>
      <span className={rows.some((s) => clippedEmg(s.counts)) ? 'emg-clipped' : 'quiet'}>{rows.some((s) => clippedEmg(s.counts)) ? 'CLIPPING' : 'Raw µV · display DC removed'}</span></div>
    <svg viewBox="0 0 490 140" className="emg-chart" aria-label={`EMG CH${channel + 1} waveform on shared device time`}>
      {[21, 67, 113].map((v) => <line key={v} x1="48" x2="468" y1={v} y2={v} />)}
      <text x="4" y="24">{scale.toFixed(0)}</text><text x="18" y="70">0</text><text x="1" y="116">-{scale.toFixed(0)}</text>
      {paths.map((d, k) => <path key={k} d={d} fill="none" stroke="#0764d9" strokeWidth="1" />)}
      {[0, 1, 2, 3, 4, 5].map((v) => <text key={v} x={x(start + v)} y="136" textAnchor="middle">{(start + v).toFixed(1)} s</text>)}
      {cursor !== undefined && cursor >= start && cursor <= end && <line x1={x(cursor)} x2={x(cursor)} y1="14" y2="115" className="playhead" />}
      {!rows.length && <text x="245" y="70" textAnchor="middle">No EMG samples in this time window</text>}
    </svg>
  </div>;
}
export default memo(function EmgChart(props: ChartProps) {
  const six = props.samples.at(-1)?.channelCounts?.length === 6;
  return <div className={six ? 'emg-grid' : ''}>
    {(six ? [0, 1, 2, 3, 4, 5] : [0]).map(channel => <ChannelChart key={channel} {...props} channel={channel} />)}
    {!six && <div className="emg-reserved">{[2, 3, 4, 5, 6].map(ch => <span key={ch}>CH{ch} <small>Reserved</small></span>)}</div>}
  </div>;
});
