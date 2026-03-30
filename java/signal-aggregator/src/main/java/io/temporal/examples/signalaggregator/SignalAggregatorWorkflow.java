package io.temporal.examples.signalaggregator;

import io.temporal.workflow.QueryMethod;
import io.temporal.workflow.SignalMethod;
import io.temporal.workflow.WorkflowInterface;
import io.temporal.workflow.WorkflowMethod;

/**
 * Long-lived workflow that aggregates signals over time.
 *
 * <p>The workflow runs indefinitely, accumulating values sent via {@link #addValue(String)}.
 * To keep Temporal's event history bounded it automatically continues-as-new after
 * {@code MAX_SIGNALS_PER_RUN} signals, carrying the cumulative count forward into the
 * next run. This pattern is the recommended approach for long-lived workflows where
 * history size could otherwise become a memory and performance concern.
 *
 * <p>Send {@link #complete()} to finish the workflow and return the final result.
 */
@WorkflowInterface
public interface SignalAggregatorWorkflow {

    /**
     * Main entry point. {@code previousTotal} carries the count accumulated across
     * prior continue-as-new generations (0 for the first run).
     */
    @WorkflowMethod
    AggregationResult run(int previousTotal, int generation);

    /** Add a value to the running aggregate. */
    @SignalMethod
    void addValue(String value);

    /** Gracefully stop the workflow and return the final aggregate. */
    @SignalMethod
    void complete();

    /** Query current state without stopping the workflow. */
    @QueryMethod
    AggregationResult getState();
}
