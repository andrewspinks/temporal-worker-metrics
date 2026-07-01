import { Runtime, Worker, NativeConnection } from '@temporalio/worker';
import { VersioningBehavior } from '@temporalio/common';
import * as activities from './activities';

/**
 * TypeScript worker mirroring the Go stack (golang/prometheus/worker), used to reproduce the
 * customer's autoscaling setup:
 *  - Core SDK Prometheus exporter on :8079 (durations in ms, metric prefix `temporal_`), so it
 *    emits temporal_activity_schedule_to_start_latency / temporal_workflow_task_schedule_to_start_latency.
 *  - Resource-based tuner, so it ALSO emits temporal_resource_slots_cpu_usage / _mem_usage gauges
 *    (these are the always-present signals; note the tuner suppresses worker_task_slots_available).
 *  - Worker Deployment versioning, so the temporal-worker-controller manages one Deployment per
 *    Build ID (DeploymentName/BuildID are injected by the controller via env).
 */
async function main(): Promise<void> {
  // Install the Core telemetry runtime BEFORE creating any Worker/Connection.
  Runtime.install({
    telemetryOptions: {
      metrics: {
        metricPrefix: 'temporal_',
        prometheus: { bindAddress: process.env.PROMETHEUS_BIND_ADDRESS ?? '0.0.0.0:8079' },
      },
    },
  });

  const address = process.env.TEMPORAL_ADDRESS ?? 'temporal:7233';
  const namespace = process.env.TEMPORAL_NAMESPACE ?? 'default';
  const taskQueue = process.env.TEMPORAL_TASK_QUEUE ?? 'metrics';

  const connection = await NativeConnection.connect({ address });

  // The worker-controller injects these on managed pods. When absent (local dev), run unversioned.
  const deploymentName = process.env.TEMPORAL_DEPLOYMENT_NAME;
  const buildId = process.env.TEMPORAL_WORKER_BUILD_ID;
  const versioned = Boolean(deploymentName && buildId);

  const worker = await Worker.create({
    connection,
    namespace,
    taskQueue,
    workflowsPath: require.resolve('./workflows'),
    activities,
    tuner: {
      tunerOptions: {
        targetCpuUsage: Number(process.env.TUNER_TARGET_CPU ?? 0.5),
        targetMemoryUsage: Number(process.env.TUNER_TARGET_MEM ?? 0.7),
      },
      workflowTaskSlotOptions: { minimumSlots: 2, maximumSlots: 1000 },
      activityTaskSlotOptions: { minimumSlots: 1, maximumSlots: 1000 },
    },
    ...(versioned
      ? {
          workerDeploymentOptions: {
            useWorkerVersioning: true as const,
            version: { deploymentName: deploymentName as string, buildId: buildId as string },
            defaultVersioningBehavior: VersioningBehavior.PINNED,
          },
        }
      : {}),
  });

  console.log(
    `[worker] taskQueue=${taskQueue} namespace=${namespace} address=${address} versioned=${versioned}` +
      (versioned ? ` deployment=${deploymentName} buildId=${buildId}` : '')
  );
  await worker.run();
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
