# Git short SHA, with -dirty suffix if there are uncommitted changes
git_tag := `git describe --always --dirty`

# ── Build ─────────────────────────────────────────────────────────────────────

# Build Go worker + starter images and load into main kind cluster
build-go:
    docker build -t worker:latest -f golang/Dockerfile.worker golang/
    docker build -t starter:latest -f golang/Dockerfile.starter golang/
    kind load docker-image worker:latest
    kind load docker-image starter:latest

# Build Java signal-aggregator image and load into main kind cluster
build-java:
    docker build -t java-signal-aggregator:latest -f java/signal-aggregator/Dockerfile java/signal-aggregator/
    kind load docker-image java-signal-aggregator:latest

# Build TypeScript stress-worker image tagged with git SHA
_build-ts:
    docker build -t ts-stress-worker:{{git_tag}} -t ts-stress-worker:latest typescript/stress-worker/

# Build TypeScript stress-worker image and load into main kind cluster
build-ts: _build-ts
    kind load docker-image ts-stress-worker:{{git_tag}}

# Build all worker images
build-all: build-go build-java build-ts

# ── Shared helpers (hidden from --list) ───────────────────────────────────────

_sync-secrets:
    kubectl delete secret temporal-api-key -n default --ignore-not-found
    kubectl create secret generic temporal-api-key --from-literal=api-key="$TEMPORAL_API_KEY" -n default
    kubectl delete secret temporal-metrics-api-key -n default --ignore-not-found
    kubectl create secret generic temporal-metrics-api-key \
        --from-file=api-key-metrics=temporal-certs/api_key_metrics -n default

_helm-upgrade *flags:
    helm upgrade --install temporal-worker-metrics ./helm/temporal-worker-metrics \
        --namespace default \
        --set temporal.host="$TEMPORAL_HOST" \
        --set temporal.namespace="$TEMPORAL_NAMESPACE" \
        {{flags}}

# ── Deploy workers (main cluster) ─────────────────────────────────────────────

# Rebuild Go worker and redeploy to main cluster
deploy-go: build-go _sync-secrets
    just _helm-upgrade
    kubectl rollout restart deployment/worker -n default
    kubectl rollout status deployment/worker -n default --timeout=120s

# Rebuild Java worker and redeploy to main cluster
deploy-java: build-java _sync-secrets
    just _helm-upgrade
    kubectl rollout restart deployment/java-worker -n default
    kubectl rollout status deployment/java-worker -n default --timeout=120s

# Rebuild TypeScript worker and redeploy to main cluster
deploy-ts: build-ts _sync-secrets
    just _helm-upgrade
    kubectl rollout restart deployment/ts-worker -n default
    kubectl rollout status deployment/ts-worker -n default --timeout=120s

# ── Starters (main cluster) ───────────────────────────────────────────────────

# Rebuild Go starter image and launch starter job
run-go-starter: build-go _sync-secrets
    kubectl delete job starter -n default --ignore-not-found
    just _helm-upgrade --set starter.enabled=true

# Stop the Go starter job
stop-go-starter:
    kubectl delete job starter -n default --ignore-not-found

# Rebuild Java worker image and launch Java starter job
run-java-starter: build-java _sync-secrets
    kubectl delete job java-starter -n default --ignore-not-found
    just _helm-upgrade --set javaStarter.enabled=true --set javaStarter.signalCount=1 --set javaWorker.maxSignalsPerRun=1000

# Stop the Java starter job
stop-java-starter:
    kubectl delete job java-starter -n default --ignore-not-found

# Rebuild TypeScript worker image and launch TypeScript starter job
run-ts-starter: build-ts _sync-secrets
    kubectl delete job ts-starter -n default --ignore-not-found
    just _helm-upgrade --set tsStarter.enabled=true

# Stop the TypeScript starter job
stop-ts-starter:
    kubectl delete job ts-starter -n default --ignore-not-found

# ── Status ────────────────────────────────────────────────────────────────────

# Show pod and job status on the main cluster
status:
    kubectl get pods,jobs -n default

# ── Autoscale cluster (temporal-worker-controller, TypeScript only) ────────────

# Bootstrap the autoscale kind cluster from scratch (one-time setup)
autoscale-bootstrap:
    cd temporal-worker-controller && ./bootstrap.sh

# Rebuild TypeScript worker and deploy to autoscale cluster (new git SHA triggers new worker version)
autoscale-deploy-worker-ts: _build-ts
    kind load docker-image ts-stress-worker:{{git_tag}} --name autoscale-workers
    helm --kube-context kind-autoscale-workers upgrade --install ts-autoscale-worker \
        temporal-worker-controller/helm/ts-autoscale-worker \
        --namespace default \
        --set temporal.host="$TEMPORAL_HOST" \
        --set temporal.namespace="$TEMPORAL_NAMESPACE" \
        --set worker.tag="{{git_tag}}"

# Launch starter job on autoscale cluster (triggers HPA scale-up)
autoscale-run-starter:
    kubectl --context kind-autoscale-workers delete job ts-starter -n default --ignore-not-found
    helm --kube-context kind-autoscale-workers upgrade ts-autoscale-worker \
        temporal-worker-controller/helm/ts-autoscale-worker \
        --namespace default \
        --set temporal.host="$TEMPORAL_HOST" \
        --set temporal.namespace="$TEMPORAL_NAMESPACE" \
        --set starter.enabled=true

# Stop the starter job on the autoscale cluster
autoscale-stop-starter:
    kubectl --context kind-autoscale-workers delete job ts-starter -n default --ignore-not-found

# Show TemporalWorkerDeployments, HPAs, and pods on the autoscale cluster
autoscale-status:
    kubectl --context kind-autoscale-workers get twd,hpa,pods -n default

# Tear down the autoscale cluster entirely
autoscale-teardown:
    kind delete cluster --name autoscale-workers
