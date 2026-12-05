import { readFile, writeFile } from 'node:fs/promises';
import { basename } from 'node:path';
import { parseArgs } from 'node:util';
import { readSide } from '../src/pose/poseRecord.ts';
import { convertPoseCsv, encodeTrial } from '../src/imu/trial.ts';

try {
  const { positionals, values } = parseArgs({
    allowPositionals: true,
    options: { id: { type: 'string' }, side: { type: 'string', default: 'right' }, help: { type: 'boolean' } },
  });
  if (values.help) {
    console.log('Usage: npm run convert -- pose_metrics.csv output.json [--id trial-id] [--side left|right]');
  } else {
    if (positionals.length !== 2) throw new Error('Provide input CSV and output JSON paths. Use --help for options.');
    const [input, output] = positionals;
    const side = readSide(values.side);
    const { record, metadata } = convertPoseCsv(await readFile(input, 'utf8'), values.id ?? basename(input, '.csv'), side);
    await writeFile(output, encodeTrial(record, metadata) + '\n', { flag: 'wx' });
    console.log('Exported ' + record.samples.length + ' frames (' + metadata.origin + ') to ' + output);
  }
} catch (error) {
  console.error((error as Error).message);
  process.exitCode = 1;
}
