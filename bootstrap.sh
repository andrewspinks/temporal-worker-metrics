#!/bin/bash
set -e

echo "🚀 Starting Temporal Worker Metrics Bootstrap"

# Ask which language stack to deploy
echo ""
echo "Which worker stack would you like to deploy?"
echo "  1) Go          (skaffold.yaml)"
echo "  2) Java        (skaffold-java.yaml)"
echo "  3) TypeScript  (skaffold-ts.yaml)"
read -p "Choice [1/2/3]: " -n 1 -r LANG_CHOICE
echo ""
case "$LANG_CHOICE" in
    1|g|G)
        SKAFFOLD_FILE="skaffold.yaml"
        LANG_LABEL="Go"
        ;;
    2|j|J)
        SKAFFOLD_FILE="skaffold-java.yaml"
        LANG_LABEL="Java"
        ;;
    3|t|T)
        SKAFFOLD_FILE="skaffold-ts.yaml"
        LANG_LABEL="TypeScript"
        ;;
    *)
        echo "❌ Invalid choice '$LANG_CHOICE'. Expected 1, 2, or 3."
        exit 1
        ;;
esac
echo "✅ Selected $LANG_LABEL stack ($SKAFFOLD_FILE)"
echo ""
source .env

# --- Temporal Cloud + Datadog configuration (required) ---
# Metrics API key: Prometheus scrape of the Cloud OpenMetrics endpoint (observability).
METRICS_KEY_FILE="temporal-certs/api_key_metrics"
# Connection API key: workers + controller connect to the Cloud namespace (namespace-scoped key).
CONN_KEY_FILE="temporal-certs/api_key_connection"
for f in "$METRICS_KEY_FILE" "$CONN_KEY_FILE"; do
    [ -f "$f" ] || { echo "❌ Missing $f (create it with the corresponding Temporal Cloud API key)"; exit 1; }
done
: "${TEMPORAL_CLOUD_ADDRESS:?Set TEMPORAL_CLOUD_ADDRESS to your regional endpoint, e.g. us-east-1.aws.api.temporal.io:7233}"
: "${TEMPORAL_CLOUD_NAMESPACE:?Set TEMPORAL_CLOUD_NAMESPACE to your <namespace>.<account>}"
: "${DD_API_KEY:?Set DD_API_KEY to your Datadog API key}"
: "${DD_APP_KEY:?Set DD_APP_KEY to your Datadog application key}"
DD_SITE="${DD_SITE:-datadoghq.com}"
METRICS_KEY=$(cat "$METRICS_KEY_FILE")
CONN_KEY=$(cat "$CONN_KEY_FILE")
export TEMPORAL_CLOUD_ADDRESS TEMPORAL_CLOUD_NAMESPACE
echo "✅ Cloud + Datadog config loaded (address=$TEMPORAL_CLOUD_ADDRESS namespace=$TEMPORAL_CLOUD_NAMESPACE site=$DD_SITE)"

# Start local pull-through registry (persists across kind restarts)
if ! docker inspect kind-registry &>/dev/null; then
    echo "📦 Starting local registry cache..."
    docker run -d --restart=always -p 5001:5000 \
        -e REGISTRY_PROXY_REMOTEURL=https://registry-1.docker.io \
        --name kind-registry registry:2
    echo "✅ Registry started"
else
    echo "✅ Registry already running"
fi

# Create kind cluster
echo "📦 Creating kind cluster..."
kind create cluster --config kind-config.yaml
echo "✅ Kind cluster created"

# Connect registry to kind network so nodes can reach it
docker network connect kind kind-registry 2>/dev/null || true
echo "✅ Registry connected to kind network"

# Point each node's containerd at the pull-through registry via certs.d/hosts.toml.
# (containerd v2 in kind v0.31+ no longer accepts inline registry.mirrors.)
for node in $(kind get nodes); do
    docker exec "$node" mkdir -p /etc/containerd/certs.d/docker.io
    cat <<EOF | docker exec -i "$node" cp /dev/stdin /etc/containerd/certs.d/docker.io/hosts.toml
[host."http://kind-registry:5000"]
EOF
done
echo "✅ Registry mirror configured on cluster nodes"

# Pre-pull helm charts if not cached
mkdir -p charts
[ -f charts/cert-manager-1.20.3.tgz ] || \
    helm pull oci://quay.io/jetstack/charts/cert-manager --version 1.20.3 -d charts/
[ -f charts/temporal-worker-controller-crds-0.27.0.tgz ] || \
    helm pull oci://docker.io/temporalio/temporal-worker-controller-crds --version 0.27.0 -d charts/

# Install cert-manager
echo "🔐 Installing cert-manager..."
helm install cert-manager charts/cert-manager-1.20.3.tgz \
    --namespace cert-manager \
    --create-namespace \
    --set crds.enabled=true \
    --wait
echo "✅ cert-manager installed"

# Install temporal-worker-controller CRDs
echo "⚙️  Installing temporal-worker-controller CRDs..."
helm install temporal-worker-controller-crds \
    charts/temporal-worker-controller-crds-0.27.0.tgz \
    --namespace default
echo "✅ temporal-worker-controller CRDs installed"

# Create secrets: metrics key (Prometheus scrape) + connection key (worker/controller → Cloud)
echo "🔑 Creating secrets..."
kubectl create secret generic temporal-api-key \
    --from-literal=api_key="$METRICS_KEY" \
    --namespace default \
    --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic temporal-cloud-api-key \
    --from-literal=api-key="$CONN_KEY" \
    --namespace default \
    --dry-run=client -o yaml | kubectl apply -f -
echo "✅ Secrets created"

# Fetch helm chart dependencies (must be run from helm/temporal/)
echo "📦 Fetching helm chart dependencies..."
(cd helm/temporal && helm dependency build)
echo "✅ Helm dependencies fetched"

# Install infra chart (Cloud connection, prometheus, grafana, temporal-worker-controller).
# localDevServer.enabled defaults to false → creates a `cloud` Connection (no local dev server).
echo "📦 Installing infra chart..."
helm install temporal helm/temporal \
    --namespace default \
    --set cloud.address="$TEMPORAL_CLOUD_ADDRESS" \
    --wait
echo "✅ Infra chart installed"

echo "⏳ Waiting for Prometheus to be ready..."
kubectl rollout status deployment/prometheus -n default --timeout=120s
echo "✅ Prometheus is ready"

echo "⏳ Waiting for Grafana to be ready..."
kubectl rollout status deployment/grafana -n default --timeout=120s
echo "✅ Grafana is ready"

# Install Datadog:
#  - Cluster Agent = external.metrics.k8s.io provider (backlog HPA reads the DatadogMetric CR).
#    Only ONE external-metrics provider per cluster — this REPLACES prometheus-adapter.
#  - node Agent (DaemonSet) = scrapes the worker SDK metrics off :8079 via OpenMetrics
#    autodiscovery (see the ad.datadoghq.com annotation on the worker pod) and ships them to Datadog.
#    kubelet.tlsVerify=false is needed for the node Agent to talk to kind's kubelet.
echo "🐕 Installing Datadog (Cluster Agent + node Agent)..."
helm repo add datadog https://helm.datadoghq.com >/dev/null 2>&1 || true
helm repo update datadog >/dev/null 2>&1 || true
helm upgrade --install datadog datadog/datadog \
    --namespace datadog --create-namespace \
    --set datadog.apiKey="$DD_API_KEY" \
    --set datadog.appKey="$DD_APP_KEY" \
    --set datadog.site="$DD_SITE" \
    --set datadog.kubelet.tlsVerify=false \
    --set clusterAgent.metricsProvider.enabled=true \
    --set clusterAgent.metricsProvider.useDatadogMetrics=true \
    --set agents.enabled=true \
    --wait
kubectl rollout status deployment/datadog-cluster-agent -n datadog --timeout=180s
echo "✅ Datadog installed (Cluster Agent external metrics + node Agent scraping SDK metrics)"

# Deploy app with Skaffold (builds images, deploys temporal-worker-metrics chart)
# BUILD_ID feeds the WorkerDeployment's unsafeCustomBuildID (consumed by skaffold's
# setValueTemplates). Default to the git short SHA so each commit is a new worker
# version; without it skaffold expands {{.BUILD_ID}} to "<no value>".
export BUILD_ID="${BUILD_ID:-$(git rev-parse --short HEAD)}"
echo "⚙️  Deploying $LANG_LABEL worker with Skaffold ($SKAFFOLD_FILE), buildID=$BUILD_ID..."
skaffold run -f "$SKAFFOLD_FILE"
echo "✅ Skaffold deployment complete"

# Deploy Grafana dashboards with Terraform
echo "📊 Deploying Grafana dashboards..."
cd auto
terraform apply -var-file=k8s.tfvars -auto-approve
cd ..
echo "✅ Dashboards deployed"

# Show deployment status
echo ""
echo "📊 Deployment Status:"
kubectl get pods -n default
echo ""
echo "🌐 Access URLs:"
echo "  - Grafana:    http://localhost:30030 (admin/admin)"
echo "  - Prometheus: http://localhost:30090"
echo "  - Temporal:   Temporal Cloud UI (workers connect to $TEMPORAL_CLOUD_ADDRESS)"
echo ""

# Ask user if they want to launch starters
echo "🚦 Should we launch starters? This will create workflow load."
read -p "Launch starters? (y/n): " -n 1 -r
echo ""
if [[ $REPLY =~ ^[Yy]$ ]]; then
    echo "🚀 Launching $LANG_LABEL starters..."
    skaffold run -f "$SKAFFOLD_FILE" -p starters
    echo "✅ Starters launched"
else
    echo "⏸️  Starters not launched. You can manually start them later with:"
    echo "   skaffold run -f $SKAFFOLD_FILE -p starters"
fi

echo ""
echo "✨ Bootstrap complete!"
