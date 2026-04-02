import { NativeConnection, Runtime, Worker } from "@temporalio/worker";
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

  const worker = await Worker.create({
    connection,
    namespace: config.temporalNamespace,
    workflowsPath: require.resolve("./workflows"),
    activities,
    taskQueue: config.taskQueue,
    maxConcurrentWorkflowTaskExecutions: 2,
  });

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
