export interface StressConfig {
  target: 'activity' | 'local_activity' | 'workflow' | 'none';
  type: 'cpu' | 'memory' | 'none';
  durationMs: number;
  memoryMb: number;
}

function isRemoteHost(host: string): boolean {
  return (
    !host.startsWith('localhost') &&
    !host.startsWith('127.0.0.1') &&
    host !== 'temporal:7233'
  );
}

const temporalHost = process.env.TEMPORAL_ADDRESS ?? process.env.TEMPORAL_HOST ?? 'localhost:7233';

export const config = {
  temporalHost,
  temporalNamespace: process.env.TEMPORAL_NAMESPACE ?? 'default',
  temporalApiKey: process.env.TEMPORAL_CLIENT_API_KEY ?? '',
  metricsPort: parseInt(process.env.METRICS_PORT ?? '9464', 10),
  taskQueue: process.env.TASK_QUEUE ?? 'stress-worker',
  useTls: isRemoteHost(temporalHost),
  // Injected by the temporal-worker-controller into each versioned pod.
  deploymentName: process.env.TEMPORAL_DEPLOYMENT_NAME ?? '',
  buildId: process.env.TEMPORAL_WORKER_BUILD_ID ?? '',
  stress: {
    target: (process.env.STRESS_TARGET ?? 'none') as StressConfig['target'],
    type: (process.env.STRESS_TYPE ?? 'none') as StressConfig['type'],
    durationMs: parseInt(process.env.STRESS_DURATION_MS ?? '5000', 10),
    memoryMb: parseInt(process.env.STRESS_MEMORY_MB ?? '100', 10),
  } as StressConfig,
};
