import { promises as fs } from 'fs';
import * as path from 'path';

// Mirror the Go activity (golang/prometheus/workflow.go): read a small payload file, then sleep
// ~8s so tasks dwell on slots long enough to drive schedule_to_start latency and resource usage.
const RESOURCE_FILE = process.env.RESOURCE_FILE ?? path.join(__dirname, '..', 'resources', 'payload.txt');
const SLEEP_MS = Number(process.env.ACTIVITY_SLEEP_MS ?? 8000);

export async function processMetrics(name: string): Promise<string> {
  let size = 0;
  try {
    const data = await fs.readFile(RESOURCE_FILE);
    size = data.byteLength;
  } catch {
    // payload file is optional; the sleep is what matters for the demo
  }
  await new Promise((resolve) => setTimeout(resolve, SLEEP_MS));
  return `processed ${name} (read ${size} bytes)`;
}
