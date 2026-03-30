package io.temporal.examples.signalaggregator;

import com.sun.net.httpserver.HttpServer;
import io.grpc.Metadata;
import io.micrometer.prometheus.PrometheusConfig;
import io.micrometer.prometheus.PrometheusMeterRegistry;
import io.temporal.client.WorkflowClient;
import io.temporal.client.WorkflowClientOptions;
import io.temporal.common.reporter.MicrometerClientStatsReporter;
import io.temporal.serviceclient.SimpleSslContextBuilder;
import io.temporal.serviceclient.WorkflowServiceStubs;
import io.temporal.serviceclient.WorkflowServiceStubsOptions;
import io.temporal.worker.Worker;
import io.temporal.worker.WorkerFactory;
import io.temporal.worker.WorkerOptions;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import com.uber.m3.tally.RootScopeBuilder;
import com.uber.m3.tally.Scope;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import com.uber.m3.util.Duration;

public class WorkerMain {

    static final String TASK_QUEUE = "signal-aggregator";

    private static final Logger log = LoggerFactory.getLogger(WorkerMain.class);

    public static void run() throws Exception {
        String host = env("TEMPORAL_HOST", "localhost:7233");
        String namespace = env("TEMPORAL_NAMESPACE", "default");
        String apiKey = env("TEMPORAL_CLIENT_API_KEY", "");
        int metricsPort = Integer.parseInt(env("METRICS_PORT", "8080"));
        int maxWorkflowTasks = Integer.parseInt(env("MAX_CONCURRENT_WORKFLOW_TASKS", "20"));
        int maxActivityTasks = Integer.parseInt(env("MAX_CONCURRENT_ACTIVITY_TASKS", "10"));
        int workflowCacheSize = Integer.parseInt(env("WORKFLOW_CACHE_SIZE", "10"));

        // --- Prometheus metrics ---
        PrometheusMeterRegistry registry = new PrometheusMeterRegistry(PrometheusConfig.DEFAULT);
        startMetricsServer(registry, metricsPort);

        // Bridge Micrometer -> Temporal's tally-based metrics system
        MicrometerClientStatsReporter statsReporter = new MicrometerClientStatsReporter(registry);
        Scope metricsScope = new RootScopeBuilder()
                .reporter(statsReporter)
                .reportEvery(Duration.ofMillis(1000));

        // --- Temporal service connection ---
        WorkflowServiceStubsOptions.Builder stubsBuilder = WorkflowServiceStubsOptions.newBuilder()
                .setTarget(host)
                .setMetricsScope(metricsScope);

        boolean useTls = !host.startsWith("localhost") && !host.startsWith("127.0.0.1")
                && !host.equals("temporal:7233");
        if (useTls) {
            log.info("Enabling TLS for host: {}", host);
            stubsBuilder.setSslContext(SimpleSslContextBuilder.noKeyOrCertChain().build());
        }
        if (!apiKey.isBlank()) {
            final String bearerToken = "Bearer " + apiKey;
            stubsBuilder.addGrpcMetadataProvider(() -> {
                Metadata metadata = new Metadata();
                metadata.put(
                        Metadata.Key.of("Authorization", Metadata.ASCII_STRING_MARSHALLER),
                        bearerToken);
                return metadata;
            });
        }

        WorkflowServiceStubs service = WorkflowServiceStubs.newServiceStubs(stubsBuilder.build());

        WorkflowClient client = WorkflowClient.newInstance(service,
                WorkflowClientOptions.newBuilder()
                        .setNamespace(namespace)
                        .build());

        // --- Worker ---
        WorkerFactory factory = WorkerFactory.newInstance(client);

        WorkerOptions workerOptions = WorkerOptions.newBuilder()
//                .setMaxConcurrentWorkflowTaskExecutionSize(maxWorkflowTasks) //same as slots?
//                .setMaxConcurrentActivityExecutionSize(maxActivityTasks)
//                .setWorkflowCacheSize(myWorkflowCacheSize)
                .build();

        Worker worker = factory.newWorker(TASK_QUEUE, workerOptions);
        worker.registerWorkflowImplementationTypes(SignalAggregatorWorkflowImpl.class);

        log.info("Starting Java signal-aggregator worker on task queue '{}' "
                        + "(maxWorkflowTasks={}, maxActivityTasks={}, metricsPort={})",
                TASK_QUEUE, maxWorkflowTasks, maxActivityTasks, metricsPort);

        factory.start();
        log.info("Worker running. Waiting for workflows...");

        // Block until shutdown
        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            log.info("Shutting down worker...");
            factory.shutdown();
        }));
        Thread.currentThread().join();
    }

    private static void startMetricsServer(PrometheusMeterRegistry registry, int port) throws IOException {
        HttpServer server = HttpServer.create(new InetSocketAddress(port), 0);
        server.createContext("/metrics", exchange -> {
            String response = registry.scrape();
            byte[] bytes = response.getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().set("Content-Type",
                    "text/plain; version=0.0.4; charset=utf-8");
            exchange.sendResponseHeaders(200, bytes.length);
            try (OutputStream out = exchange.getResponseBody()) {
                out.write(bytes);
            }
        });
        server.start();
        log.info("Prometheus metrics available at http://0.0.0.0:{}/metrics", port);
    }

    private static String env(String name, String defaultValue) {
        String val = System.getenv(name);
        return (val != null && !val.isBlank()) ? val : defaultValue;
    }
}
