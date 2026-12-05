import { segmentIds, toSample, type PoseSource, type Quat, type SegmentId, type Side, type Status } from './PoseSource.ts';
import { slerp } from './poseMath.ts';
import type { PoseRow } from './poseRecord.ts';

type Point = { t: number; q: Quat };
export function createSegmentTimeline() {
  const tracks: Record<SegmentId, Point[]> = { trunk: [], upperArm: [], forearm: [] };
  return {
    append(row: PoseRow) {
      for (const id of segmentIds) if (row.q[id]) tracks[id].push({ t: row.t, q: row.q[id] });
    },
    prune(cutoff: number) {
      for (const track of Object.values(tracks)) {
        if (!track.length || track[0].t >= cutoff) continue;
        let count = 1;
        while (count < track.length && track[count].t < cutoff) count++;
        track.splice(0, count);
      }
    },
    frame(t: number, gap: number, hold: boolean, status: Status) {
      const q: PoseRow['q'] = {};
      const nextStatus = { ...status };
      for (const id of segmentIds) {
        if (status[id] !== 'ok') continue;
        const points = tracks[id];
        let low = 0;
        let high = points.length;
        while (low < high) {
          const middle = (low + high) >>> 1;
          if (points[middle].t < t) low = middle + 1;
          else high = middle;
        }
        const before = points[low - 1];
        const after = points[low];
        if (after && Math.abs(t - after.t) < 1e-8) q[id] = after.q;
        else if (before && after && after.t - before.t <= gap + 1e-8) {
          q[id] = slerp(before.q, after.q, (t - before.t) / (after.t - before.t));
        } else if (hold && before && t - before.t < gap) q[id] = before.q;
        if (!q[id]) nextStatus[id] = points.length ? 'lost' : 'missing';
      }
      return { t, q, status: nextStatus };
    },
  };
}

export function createReplaySource(rows: readonly PoseRow[], side: Side, gap = .2): PoseSource {
  const timeline = createSegmentTimeline();
  rows.forEach(timeline.append);
  const status = Object.fromEntries(segmentIds.map((id) => [id, rows.some((row) => row.q[id]) ? 'ok' : 'missing'])) as Status;
  const getFrameAt = (t: number) => timeline.frame(t, gap, false, status);
  return { side, hasData: Object.values(status).includes('ok'), status, getFrameAt, getPoseAt: (t) => toSample(getFrameAt(t)) };
}
