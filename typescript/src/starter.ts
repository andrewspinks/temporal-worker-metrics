import { Client, Connection } from '@temporalio/client';
import { randomUUID } from 'crypto';

// Mirror the Go starter (golang/prometheus/starter): fire a burst of workflows on the `metrics`
// task queue to generate load (and thus schedule_to_start latency) for the workers.
async function main(): Promise<void> {
  const address = process.env.TEMPORAL_ADDRESS ?? 'temporal:7233';
  const namespace = process.env.TEMPORAL_NAMESPACE ?? 'default';
  const taskQueue = process.env.TEMPORAL_TASK_QUEUE ?? 'metrics';
  const count = Number(process.env.STARTER_COUNT ?? 100);

  const connection = await Connection.connect({ address });
  const client = new Client({ connection, namespace });

  console.log(`[starter] starting ${count} MetricsWorkflow executions on taskQueue=${taskQueue}`);
  await Promise.all(
    Array.from({ length: count }, (_, i) =>
      client.workflow
        .start('MetricsWorkflow', {
          taskQueue,
          workflowId: `metrics_ts_${randomUUID().slice(0, 8)}`,
          args: [`req-${i}`],
        })
        .catch((e) => console.error('[starter] start failed:', e))
    )
  );
  console.log('[starter] all workflows started');
  await connection.close();
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
