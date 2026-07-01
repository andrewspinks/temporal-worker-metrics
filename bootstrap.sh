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

# Check if API key file exists
API_KEY_FILE="temporal-certs/api_key_metrics"
if [ ! -f "$API_KEY_FILE" ]; then
    echo "❌ Error: API key file not found at $API_KEY_FILE"
    echo "Please create the file with your Temporal Cloud API key"
    exit 1
fi

# Read API key
API_KEY=$(cat "$API_KEY_FILE")
echo "✅ API key loaded from $API_KEY_FILE"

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

# Create Prometheus API key secret
echo "🔑 Creating Prometheus API key secret..."
kubectl create secret generic temporal-api-key \
    --from-literal=api_key="$API_KEY" \
    --namespace default \
    --dry-run=client -o yaml | kubectl apply -f -
echo "✅ Secret created"

# Fetch helm chart dependencies (must be run from helm/temporal/)
echo "📦 Fetching helm chart dependencies..."
(cd helm/temporal && helm dependency build)
echo "✅ Helm dependencies fetched"

# Install infra chart (temporal, prometheus, grafana, temporal-worker-controller)
echo "📦 Installing infra chart..."
helm install temporal helm/temporal \
    --namespace default \
    --wait
echo "✅ Infra chart installed"

echo "⏳ Waiting for Temporal to be ready..."
kubectl rollout status deployment/temporal -n default --timeout=120s
echo "✅ Temporal is ready"

echo "⏳ Waiting for Prometheus to be ready..."
kubectl rollout status deployment/prometheus -n default --timeout=120s
echo "✅ Prometheus is ready"

echo "⏳ Waiting for Grafana to be ready..."
kubectl rollout status deployment/grafana -n default --timeout=120s
echo "✅ Grafana is ready"

# Install prometheus-adapter so the WorkerResourceTemplate HPAs can read Temporal metrics
# (schedule_to_start latency + resource_slots usage) via the external.metrics.k8s.io API.
echo "📊 Installing prometheus-adapter (external metrics API)..."
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update prometheus-community >/dev/null 2>&1 || true
helm upgrade --install prometheus-adapter prometheus-community/prometheus-adapter \
    --namespace default \
    -f helm/prometheus-adapter-values.yaml \
    --wait
kubectl rollout status deployment/prometheus-adapter -n default --timeout=120s
echo "✅ prometheus-adapter installed"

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
echo "  - Temporal:   http://localhost:30233"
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
