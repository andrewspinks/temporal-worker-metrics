package io.temporal.examples.signalaggregator;

import io.grpc.Metadata;
import io.temporal.client.WorkflowClient;
import io.temporal.client.WorkflowClientOptions;
import io.temporal.client.WorkflowOptions;
import io.temporal.client.WorkflowStub;
import io.temporal.serviceclient.SimpleSslContextBuilder;
import io.temporal.serviceclient.WorkflowServiceStubs;
import io.temporal.serviceclient.WorkflowServiceStubsOptions;
import java.time.Duration;
import java.util.UUID;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

/**
 * Starts a signal-aggregator workflow and sends signals to it.
 *
 * <p>Environment variables:
 * <ul>
 *   <li>{@code WORKFLOW_ID_PREFIX} — prefix for workflow IDs (default: "signal-aggregator")</li>
 *   <li>{@code JOB_COMPLETION_INDEX} — set automatically by K8s Indexed Jobs; produces deterministic IDs like prefix-0, prefix-1, etc.</li>
 *   <li>{@code SIGNAL_COUNT} — how many addValue signals to send (default: 20)</li>
 *   <li>{@code SEND_COMPLETE} — if "true", send the complete signal after all addValue signals</li>
 *   <li>{@code SIGNAL_PREFIX} — prefix for each signal value (default: "signal")</li>
 * </ul>
 */
public class StarterMain {

    private static final Logger log = LoggerFactory.getLogger(
        StarterMain.class
    );

    public static void run() throws Exception {
        String host = env("TEMPORAL_HOST", "localhost:7233");
        String namespace = env("TEMPORAL_NAMESPACE", "default");
        String apiKey = env("TEMPORAL_CLIENT_API_KEY", "");
        String workflowIdPrefix = env(
            "WORKFLOW_ID_PREFIX",
            "signal-aggregator"
        );
        String completionIndex = env("JOB_COMPLETION_INDEX", "");
        String workflowId = completionIndex.isEmpty()
            ? workflowIdPrefix +
              "-" +
              UUID.randomUUID().toString().substring(0, 8)
            : workflowIdPrefix + "-" + completionIndex;
        int signalCount = Integer.parseInt(env("SIGNAL_COUNT", "20"));
        boolean sendComplete = "true".equalsIgnoreCase(
            env("SEND_COMPLETE", "false")
        );
        String signalPrefix = env("SIGNAL_PREFIX", "signal");

        // --- Service connection (same TLS/auth logic as worker) ---
        WorkflowServiceStubsOptions.Builder stubsBuilder =
            WorkflowServiceStubsOptions.newBuilder().setTarget(host);

        boolean useTls =
            !host.startsWith("localhost") &&
            !host.startsWith("127.0.0.1") &&
            !host.equals("temporal:7233");
        if (useTls) {
            stubsBuilder.setSslContext(
                SimpleSslContextBuilder.noKeyOrCertChain().build()
            );
        }
        if (!apiKey.isBlank()) {
            final String bearerToken = "Bearer " + apiKey;
            stubsBuilder.addGrpcMetadataProvider(() -> {
                Metadata metadata = new Metadata();
                metadata.put(
                    Metadata.Key.of(
                        "Authorization",
                        Metadata.ASCII_STRING_MARSHALLER
                    ),
                    bearerToken
                );
                return metadata;
            });
        }

        WorkflowServiceStubs service = WorkflowServiceStubs.newServiceStubs(
            stubsBuilder.build()
        );
        WorkflowClient client = WorkflowClient.newInstance(
            service,
            WorkflowClientOptions.newBuilder().setNamespace(namespace).build()
        );

        // --- Start workflow (idempotent via WORKFLOW_ALREADY_STARTED) ---
        WorkflowOptions options = WorkflowOptions.newBuilder()
            .setWorkflowId(workflowId)
            .setTaskQueue(WorkerMain.TASK_QUEUE)
            // No execution timeout — this is intended to be long-lived
            .setWorkflowExecutionTimeout(Duration.ZERO)
            .build();

        SignalAggregatorWorkflow workflow = client.newWorkflowStub(
            SignalAggregatorWorkflow.class,
            options
        );

        log.info(
            "Starting workflow '{}' on task queue '{}'",
            workflowId,
            WorkerMain.TASK_QUEUE
        );
        try {
            WorkflowClient.start(workflow::run, 0, 0);
            log.info("Workflow started");
        } catch (io.temporal.client.WorkflowExecutionAlreadyStarted e) {
            log.info(
                "Workflow '{}' already running — will send signals to existing execution",
                workflowId
            );
        }

        // --- Send signals ---
        // Get a stub connected to the running execution (no options needed for signal-only stub)
        WorkflowStub stub = client.newUntypedWorkflowStub(workflowId);

        log.info(
            "Sending {} '{}' signals to workflow '{}'",
            signalCount,
            signalPrefix,
            workflowId
        );
        for (int i = 1; i <= signalCount; i++) {
            String value = signalPrefix + "-" + i;
            stub.signal("addValue", value);
            log.info("  Sent signal {}/{}: '{}'", i, signalCount, value);
        }

        // --- Query current state (best-effort) ---
        try {
            AggregationResult state = stub.query(
                "getState",
                AggregationResult.class
            );
            log.info("Current state after signals: {}", state);
        } catch (Exception e) {
            log.warn("Could not query workflow state: {}", e.getMessage());
        }

        // --- Optionally complete the workflow ---
        if (sendComplete) {
            log.info("Sending 'complete' signal to workflow '{}'", workflowId);
            stub.signal("complete");
        } else {
            log.info(
                "Workflow '{}' left running. To complete it, re-run with SEND_COMPLETE=true " +
                    "and WORKFLOW_ID={}",
                workflowId,
                workflowId
            );
        }

        service.shutdown();
    }

    private static String env(String name, String defaultValue) {
        String val = System.getenv(name);
        return (val != null && !val.isBlank()) ? val : defaultValue;
    }
}
