package io.temporal.examples.signalaggregator;

import io.temporal.workflow.Workflow;
import java.util.ArrayList;
import java.util.List;
import org.slf4j.Logger;

/**
 * Implementation of the signal aggregator workflow.
 *
 * <p>Key memory/resource considerations demonstrated here:
 * <ul>
 *   <li>Each signal creates a {@code WorkflowExecutionSignaled} history event, so history grows
 *       with every signal. At scale this inflates memory usage on the Temporal server and on the
 *       worker (which replays history to restore workflow state).</li>
 *   <li>The in-memory {@code values} list also grows unbounded if left unchecked, consuming
 *       Java heap on the worker for every open workflow execution.</li>
 *   <li>{@code continue-as-new} starts a fresh history while forwarding logical state (the
 *       cumulative count), keeping both history size and heap usage bounded per run.</li>
 * </ul>
 *
 * Tune {@code MAX_SIGNALS_PER_RUN} to explore the trade-off: smaller values = more frequent
 * continues (lower peak memory, higher overhead); larger values = bigger history per run.
 */
public class SignalAggregatorWorkflowImpl implements SignalAggregatorWorkflow {

    /**
     * Maximum number of signals to accumulate before triggering a continue-as-new.
     * Configurable via the {@code MAX_SIGNALS_PER_RUN} environment variable to allow
     * tuning without redeployment.
     */
    private static final int MAX_SIGNALS_PER_RUN = parseEnvInt(
        "MAX_SIGNALS_PER_RUN",
        50
    );

    private static final Logger log = Workflow.getLogger(
        SignalAggregatorWorkflowImpl.class
    );

    private final List<String> values = new ArrayList<>();
    private boolean done = false;
    private String workflowId;

    @Override
    public AggregationResult run(int previousTotal, int generation) {
        workflowId = Workflow.getInfo().getWorkflowId();
        log.info(
            "Signal aggregator starting: generation={}, previousTotal={}, maxPerRun={}",
            generation,
            previousTotal,
            MAX_SIGNALS_PER_RUN
        );

        // Wait until either the 'complete' signal arrives or we hit the per-run cap.
        Workflow.await(() -> done || values.size() >= MAX_SIGNALS_PER_RUN);

        int currentTotal = previousTotal + values.size();

        if (!done) {
            // History cap reached — continue as new.
            // The new execution picks up where we left off with an empty history but
            // the same cumulative total, making this transparent to callers.
            log.info(
                "Reached {} signals this run (total {}); continuing as new (generation {})",
                values.size(),
                currentTotal,
                generation + 1
            );
            Workflow.continueAsNew(currentTotal, generation + 1);
        }

        log.info(
            "Signal aggregator complete: totalCount={}, generation={}",
            currentTotal,
            generation
        );
        return new AggregationResult(
            currentTotal,
            new ArrayList<>(values),
            workflowId,
            generation
        );
    }

    @Override
    public void addValue(String value) {
        values.add(value);
        log.debug(
            "Signal received: '{}' (this-run count={})",
            value,
            values.size()
        );
    }

    @Override
    public void complete() {
        log.info(
            "Complete signal received; workflow will finish after current await"
        );
        done = true;
    }

    @Override
    public AggregationResult getState() {
        return new AggregationResult(
            values.size(), // count for this run only in queries (totalCount not tracked mid-run)
            new ArrayList<>(values),
            workflowId,
            0 // generation not tracked in query for simplicity
        );
    }

    private static int parseEnvInt(String name, int defaultValue) {
        String val = System.getenv(name);
        if (val != null && !val.isBlank()) {
            try {
                return Integer.parseInt(val.trim());
            } catch (NumberFormatException ignored) {}
        }
        return defaultValue;
    }
}
