package io.temporal.examples.signalaggregator;

import java.util.List;

/**
 * Result returned by the signal aggregator workflow, either via query or on completion.
 * Carries the total count across all continue-as-new generations plus the values
 * accumulated in the current run.
 */
public class AggregationResult {
    private int totalCount;
    private List<String> recentValues;
    private String workflowId;
    private int generation;

    // Required by Jackson for deserialization
    public AggregationResult() {}

    public AggregationResult(int totalCount, List<String> recentValues, String workflowId, int generation) {
        this.totalCount = totalCount;
        this.recentValues = recentValues;
        this.workflowId = workflowId;
        this.generation = generation;
    }

    public int getTotalCount() { return totalCount; }
    public void setTotalCount(int totalCount) { this.totalCount = totalCount; }

    public List<String> getRecentValues() { return recentValues; }
    public void setRecentValues(List<String> recentValues) { this.recentValues = recentValues; }

    public String getWorkflowId() { return workflowId; }
    public void setWorkflowId(String workflowId) { this.workflowId = workflowId; }

    public int getGeneration() { return generation; }
    public void setGeneration(int generation) { this.generation = generation; }

    @Override
    public String toString() {
        return "AggregationResult{totalCount=" + totalCount
                + ", generation=" + generation
                + ", recentValues=" + recentValues
                + ", workflowId='" + workflowId + "'}";
    }
}
