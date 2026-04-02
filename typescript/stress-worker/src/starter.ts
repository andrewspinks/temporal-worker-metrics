import { Client, Connection } from '@temporalio/client';
import { config } from './config';
import { stressWorkflow } from './workflows';

async function main() {
  const connectionOptions: Parameters<typeof Connection.connect>[0] = {
    address: config.temporalHost,
  };

  if (config.useTls) {
    connectionOptions.tls = {};
    if (config.temporalApiKey) {
      connectionOptions.apiKey = config.temporalApiKey;
    }
  }

  const connection = await Connection.connect(connectionOptions);
  const client = new Client({
    connection,
    namespace: config.temporalNamespace,
  });

  const workflowId = `stress-workflow-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;

  console.log(`Starting workflow: ${workflowId}`);
  console.log(
    `Stress config: target=${config.stress.target}, type=${config.stress.type}, ` +
      `durationMs=${config.stress.durationMs}, memoryMb=${config.stress.memoryMb}`,
  );

  const handle = await client.workflow.start(stressWorkflow, {
    taskQueue: config.taskQueue,
    workflowId,
    args: ['World', config.stress],
  });

  console.log(`Workflow started (id: ${handle.workflowId}), waiting for result...`);
  const result = await handle.result();
  console.log(`Workflow result: ${result}`);

  await connection.close();
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
