import { Runtime, Worker, NativeConnection } from "@temporalio/worker";
import { VersioningBehavior } from "@temporalio/common";
import * as activities from "./activities";

/**
 * TypeScript worker mirroring the Go stack (golang/prometheus/worker), used to reproduce the
 */
async function main(): Promise<void> {
  // Install the Core telemetry runtime BEFORE creating any Worker/Connection.
  const address = process.env.TEMPORAL_ADDRESS ?? "temporal:7233";
  const namespace = process.env.TEMPORAL_NAMESPACE ?? "default";
  const taskQueue = process.env.TEMPORAL_TASK_QUEUE ?? "metrics";

  // The worker-controller injects these on managed pods. When absent (local dev), run unversioned.
  const deploymentName = process.env.TEMPORAL_DEPLOYMENT_NAME; // e.g. "default/worker"
  const buildId = process.env.TEMPORAL_WORKER_BUILD_ID;
  const versioned = Boolean(deploymentName && buildId);

  // Stamp the per-version identity onto EVERY metric at the source (globalTags), so the build id is
  // available to any metrics backend (Prometheus, Datadog, OTel) without pipeline-side relabeling.
  // Values must match what the WorkerResourceTemplate injects into the HPA selector, notably
  // temporal_worker_deployment_name = "<namespace>_<name>" (the SDK env uses "<namespace>/<name>").
  const identityTags: Record<string, string> = versioned
    ? {
        temporal_worker_build_id: buildId as string,
        temporal_worker_deployment_name: (deploymentName as string).replace(
          "/",
          "_",
        ), // default/worker -> default_worker
        temporal_namespace: namespace,
      }
    : {};

  Runtime.install({
    telemetryOptions: {
      metrics: {
        metricPrefix: "temporal_",
        globalTags: identityTags,
        prometheus: {
          bindAddress: process.env.PROMETHEUS_BIND_ADDRESS ?? "0.0.0.0:8079",
        },
      },
    },
  });

  // Temporal Cloud with an API key: TLS is required and the key is sent as credentials.
  // (Local dev server: no apiKey => plain connection.)
  const apiKey = process.env.TEMPORAL_CLIENT_API_KEY || undefined;
  const connection = await NativeConnection.connect({ address, apiKey, tls: apiKey ? true : undefined });

  const worker = await Worker.create({
    connection,
    namespace,
    taskQueue,
    workflowsPath: require.resolve("./workflows"),
    activities,
    tuner: {
      tunerOptions: {
        targetCpuUsage: Number(process.env.TUNER_TARGET_CPU ?? 0.5),
        targetMemoryUsage: Number(process.env.TUNER_TARGET_MEM ?? 0.7),
      },
      workflowTaskSlotOptions: { minimumSlots: 2, maximumSlots: 1000 },
      // DEMO: cap activity slots low so a single pod can't keep up under load and a task-queue
      // backlog (temporal_cloud_v1_approximate_backlog_count) actually forms — that's what the
      // Datadog backlog HPA scales on. Raise MAX_ACTIVITY_SLOTS (or remove the cap) in production.
      activityTaskSlotOptions: { minimumSlots: 1, maximumSlots: Number(process.env.MAX_ACTIVITY_SLOTS ?? 5) },
    },
    ...(versioned
      ? {
          workerDeploymentOptions: {
            useWorkerVersioning: true as const,
            version: {
              deploymentName: deploymentName as string,
              buildId: buildId as string,
            },
            defaultVersioningBehavior: VersioningBehavior.PINNED,
          },
        }
      : {}),
  });

  console.log(
    `[worker] taskQueue=${taskQueue} namespace=${namespace} address=${address} versioned=${versioned}` +
      (versioned ? ` deployment=${deploymentName} buildId=${buildId}` : ""),
  );
  await worker.run();
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
