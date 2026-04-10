import {
  NativeConnection,
  Runtime,
  Worker,
  ResourceBasedTunerOptions,
} from "@temporalio/worker";
import path from "path";
import * as activities from "./activities";
import { config } from "./config";

async function main() {
  const bindAddress = `0.0.0.0:${config.metricsPort}`;

  Runtime.install({
    telemetryOptions: {
      metrics: {
        prometheus: { bindAddress },
      },
    },
  });

  const connectionOptions: Parameters<typeof NativeConnection.connect>[0] = {
    address: config.temporalHost,
  };

  if (config.useTls) {
    connectionOptions.tls = {};
    if (config.temporalApiKey) {
      connectionOptions.apiKey = config.temporalApiKey;
    }
  }

  const connection = await NativeConnection.connect(connectionOptions);
  // const resourceBasedTunerOptions: ResourceBasedTunerOptions = {
  //   targetMemoryUsage: 0.8,
  //   targetCpuUsage: 0.5,
  // };

  const workerOptions: Parameters<typeof Worker.create>[0] = {
    connection,
    namespace: config.temporalNamespace,
    workflowsPath: require.resolve("./workflows"),
    activities,
    taskQueue: config.taskQueue,
    // tuner: { tunerOptions: resourceBasedTunerOptions },
    // maxConcurrentWorkflowTaskExecutions: 2,
  };

  // When the temporal-worker-controller injects deployment name and build ID,
  // register as a versioned worker so Temporal Cloud tracks per-version metrics.
  if (config.deploymentName && config.buildId) {
    workerOptions.workerDeploymentOptions = {
      version: {
        deploymentName: config.deploymentName,
        buildId: config.buildId,
      },
      useWorkerVersioning: true,
      defaultVersioningBehavior: "AUTO_UPGRADE",
    };
    console.log(
      `Worker versioning enabled: ${config.deploymentName}/${config.buildId}`,
    );
  }

  const worker = await Worker.create(workerOptions);

  console.log(`Worker started on task queue: ${config.taskQueue}`);
  console.log(
    `Metrics available at http://0.0.0.0:${config.metricsPort}/metrics`,
  );
  console.log(
    `Stress config: target=${config.stress.target}, type=${config.stress.type}, ` +
      `durationMs=${config.stress.durationMs}, memoryMb=${config.stress.memoryMb}`,
  );

  await worker.run();
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
