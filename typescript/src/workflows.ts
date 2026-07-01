import { proxyActivities } from '@temporalio/workflow';
import type * as activities from './activities';

const { processMetrics } = proxyActivities<typeof activities>({
  startToCloseTimeout: '100 seconds',
});

/** Mirror of the Go `Workflow`: run a single activity. */
export async function MetricsWorkflow(name: string): Promise<string> {
  return await processMetrics(name);
}
