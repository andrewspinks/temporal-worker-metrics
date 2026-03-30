package metrics

import (
	"crypto/tls"
	"flag"
	"fmt"
	"os"

	"go.temporal.io/sdk/client"
)

// ParseClientOptionFlags parses the given arguments into client options. In
// some cases a failure will be returned as an error, in others the process may
// exit with help info.
func ParseClientOptionFlags(args []string) (client.Options, error) {
	// Parse args
	set := flag.NewFlagSet("hello-world-api-key", flag.ExitOnError)
	targetHost := set.String("target-host", "localhost:7233", "Host:port for the server")
	namespace := set.String("namespace", "default", "Namespace for the server")
	apiKey := set.String("api-key", "", "Optional API key, mutually exclusive with cert/key")

	if err := set.Parse(args); err != nil {
		return client.Options{}, fmt.Errorf("failed parsing args: %w", err)
	}

	// Env vars override defaults (but not explicit flags)
	if *targetHost == "localhost:7233" {
		if envHost := os.Getenv("TEMPORAL_HOST"); envHost != "" {
			*targetHost = envHost
		}
	}
	if *namespace == "default" {
		if envNs := os.Getenv("TEMPORAL_NAMESPACE"); envNs != "" {
			*namespace = envNs
		}
	}
	if *apiKey == "" {
		*apiKey = os.Getenv("TEMPORAL_CLIENT_API_KEY")
	}
	//if *apiKey == "" {
	//	return client.Options{}, fmt.Errorf("-api-key or TEMPORAL_CLIENT_API_KEY env is required required")
	//}

	var opts client.ConnectionOptions

	println("Hello")
	println(*targetHost)
	useTls := !(*targetHost == "localhost:7233" || *targetHost == "temporal:7233")
	if useTls {
		opts = client.ConnectionOptions{TLS: &tls.Config{}}
	}

	return client.Options{
		HostPort:          *targetHost,
		Namespace:         *namespace,
		ConnectionOptions: opts,
		Credentials:       client.NewAPIKeyStaticCredentials(*apiKey),
	}, nil
}
