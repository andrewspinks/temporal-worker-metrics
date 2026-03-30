package io.temporal.examples.signalaggregator;

public class Main {
    public static void main(String[] args) throws Exception {
        String mode = args.length > 0 ? args[0] : System.getenv().getOrDefault("MODE", "worker");
        switch (mode) {
            case "worker"  -> WorkerMain.run();
            case "starter" -> StarterMain.run();
            default        -> {
                System.err.println("Unknown mode: " + mode + ". Use 'worker' or 'starter'.");
                System.exit(1);
            }
        }
    }
}
