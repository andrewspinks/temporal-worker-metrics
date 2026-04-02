import { proxyActivities, proxyLocalActivities } from '@temporalio/workflow';
import type * as activities from './activities';
import type { StressConfig } from './config';

const { greet, stressActivity } = proxyActivities<typeof activities>({
  startToCloseTimeout: '10 minutes',
});

const { stressActivity: stressLocalActivity } = proxyLocalActivities<typeof activities>({
  scheduleToCloseTimeout: '10 minutes',
});

export async function stressWorkflow(name: string, stressConfig: StressConfig): Promise<string> {
  const greeting = await greet(name);

  if (stressConfig.target === 'activity') {
    const result = await stressActivity(stressConfig);
    return `${greeting} | ${result}`;
  } else if (stressConfig.target === 'local_activity') {
    const result = await stressLocalActivity(stressConfig);
    return `${greeting} | ${result}`;
  } else if (stressConfig.target === 'workflow') {
    const result = inlineWorkflowStress(stressConfig);
    return `${greeting} | ${result}`;
  }

  return greeting;
}

function inlineWorkflowStress(stressConfig: StressConfig): string {
  if (stressConfig.type === 'cpu') {
    // Fixed iteration count derived from durationMs for determinism (not wall-clock time)
    const iterations = stressConfig.durationMs * 1000;
    let result = 0;
    for (let i = 0; i < iterations; i++) {
      result += i * 1.000001;
    }
    return `Workflow CPU stress complete: ${result.toFixed(2)}`;
  } else if (stressConfig.type === 'memory') {
    // Plain JS typed array — Buffer is not available in the workflow sandbox
    const bytesPerElement = 8; // Float64Array
    const totalElements = (stressConfig.memoryMb * 1024 * 1024) / bytesPerElement;
    const arr = new Float64Array(totalElements);
    arr.fill(1.0);
    return `Workflow memory stress complete: allocated ~${stressConfig.memoryMb}MB`;
  }
  return 'No workflow stress applied';
}
