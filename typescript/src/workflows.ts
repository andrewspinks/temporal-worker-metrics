import { proxyActivities, defineSignal, defineQuery, setHandler, condition } from '@temporalio/workflow';
import type * as activities from './activities';

const { processMetrics } = proxyActivities<typeof activities>({
  startToCloseTimeout: '100 seconds',
});

/** Signal to release a paused workflow so it completes. */
export const proceedSignal = defineSignal('proceed');
/** Query whether the workflow is currently paused (true) or done pausing (false). */
export const pausedQuery = defineQuery<boolean>('paused');

export interface MetricsWorkflowInput {
  name: string;
  /**
   * Seconds to stay open (waiting for the `proceed` signal) after the activity finishes.
   * 0 = don't pause (original behaviour). Use a large value to keep workflows OPEN across a
   * worker-version rollout so you can observe pinned-vs-new version routing.
   */
  pauseSeconds?: number;
}

/**
 * Mirror of the Go `Workflow`: run a single activity. Optionally then pause (until a `proceed`
 * signal or `pauseSeconds` elapses) so the execution stays open long enough to span a version
 * rollout — useful for testing Worker Deployment versioning (Pinned) behaviour.
 */
export async function MetricsWorkflow(input: MetricsWorkflowInput | string): Promise<string> {
  // Accept a bare string for backwards-compatibility with existing starters.
  const { name, pauseSeconds = 0 } = typeof input === 'string' ? { name: input, pauseSeconds: 0 } : input;

  const result = await processMetrics(name);

  if (pauseSeconds > 0) {
    let proceed = false;
    setHandler(proceedSignal, () => {
      proceed = true;
    });
    setHandler(pausedQuery, () => !proceed);
    // Stay open until signaled (`proceed`) or the pause window elapses, whichever comes first.
    await condition(() => proceed, `${pauseSeconds} seconds`);
  }

  return result;
}
