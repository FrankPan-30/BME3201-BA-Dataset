export const baPhases = ['REST', 'REACH', 'LIFT_TRANSFER', 'RETURN'] as const;
export type BaPhase = typeof baPhases[number];
export type BaEvent =
  | { kind: 'phase-start' | 'phase-end'; phase: BaPhase; atMs: number }
  | { kind: 'trial-end'; atMs: number };
