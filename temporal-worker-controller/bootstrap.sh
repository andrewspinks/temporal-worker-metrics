#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "🚀 Starting autoscale cluster bootstrap"

# Load env vars
if [ ! -f "$REPO_ROOT/.env" ]; then
    echo "❌ Error: .env file not found at $REPO_ROOT/.env"
    echo "Please create .env with TEMPORAL_HOST, TEMPORAL_NAMESPACE, and TEMPORAL_API_KEY"
    exit 1
fi
source "$REPO_ROOT/.env"
echo "✅ Environment loaded from .env"

# ── Step 1: Create kind cluster ────────────────────────────────────────────────
echo "📦 Creating kind cluster 'autoscale-workers'..."
kind create cluster --name autoscale-workers --config "$SCRIPT_DIR/kind-config.yaml"
echo "✅ Kind cluster created (context: kind-autoscale-workers)"

KUBECTL="kubectl --context kind-autoscale-workers"
HELM="helm --kube-context kind-autoscale-workers"

# ── Step 2: Build & load the TS worker image ───────────────────────────────────
echo "🔨 Building TypeScript worker image..."
docker build -t ts-stress-worker:latest "$REPO_ROOT/typescript/stress-worker/"
kind load docker-image ts-stress-worker:latest --name autoscale-workers
echo "✅ TS worker image loaded into kind-autoscale-workers"

# ── Step 3: Create secrets ─────────────────────────────────────────────────────
echo "🔑 Creating secrets..."
$KUBECTL create namespace monitoring --dry-run=client -o yaml | $KUBECTL apply -f -

$KUBECTL delete secret temporal-api-key -n default --ignore-not-found
$KUBECTL create secret generic temporal-api-key \
    --from-literal=api-key="$TEMPORAL_API_KEY" \
    -n default

$KUBECTL delete secret temporal-cloud-api-key -n monitoring --ignore-not-found
$KUBECTL create secret generic temporal-cloud-api-key \
    --from-file=api-key-metrics="$REPO_ROOT/temporal-certs/api_key_metrics" \
    -n monitoring
echo "✅ Secrets created"

# ── Step 4: Install cert-manager ───────────────────────────────────────────────
echo "🔐 Installing cert-manager..."
$HELM repo add jetstack https://charts.jetstack.io --force-update
$HELM upgrade --install cert-manager jetstack/cert-manager \
    --namespace cert-manager \
    --create-namespace \
    --set installCRDs=true \
    --wait --timeout 120s
echo "✅ cert-manager ready"

# ── Step 5: Install temporal-worker-controller ─────────────────────────────────
echo "⚙️  Installing temporal-worker-controller CRDs..."
$HELM upgrade --install temporal-worker-controller-crds \
    oci://docker.io/temporalio/temporal-worker-controller-crds \
    --namespace temporal-system \
    --create-namespace \
    --wait --timeout 120s
echo "✅ temporal-worker-controller CRDs ready"

echo "⚙️  Installing temporal-worker-controller..."
$HELM upgrade --install temporal-worker-controller \
    oci://docker.io/temporalio/temporal-worker-controller \
    --namespace temporal-system \
    --wait --timeout 120s
echo "✅ temporal-worker-controller ready"

# ── Step 6: Install kube-prometheus-stack ──────────────────────────────────────
echo "📈 Installing kube-prometheus-stack..."
$HELM repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update
$HELM upgrade --install prometheus prometheus-community/kube-prometheus-stack \
    --namespace monitoring \
    --create-namespace \
    -f "$SCRIPT_DIR/k8s/prometheus-stack-values.yaml" \
    --wait --timeout 300s
echo "✅ kube-prometheus-stack ready"

# Expose Prometheus on NodePort 31090
$KUBECTL patch svc prometheus-kube-prometheus-prometheus -n monitoring \
    --type='json' \
    -p='[{"op":"replace","path":"/spec/type","value":"NodePort"},{"op":"add","path":"/spec/ports/0/nodePort","value":31090}]'

# ── Step 7: (Already done in Step 3) temporal-cloud-api-key in monitoring ns ───

# ── Step 8: Install prometheus-adapter ────────────────────────────────────────
echo "🔌 Installing prometheus-adapter..."
$HELM upgrade --install prometheus-adapter prometheus-community/prometheus-adapter \
    --namespace monitoring \
    -f "$SCRIPT_DIR/k8s/prometheus-adapter-values.yaml" \
    --wait --timeout 120s
echo "✅ prometheus-adapter ready"

# ── Step 9: Apply ServiceMonitor ───────────────────────────────────────────────
echo "🔭 Applying ServiceMonitor..."
$KUBECTL apply -f "$SCRIPT_DIR/k8s/servicemonitor.yaml"
echo "✅ ServiceMonitor applied"

# ── Step 10: Deploy worker via Helm ────────────────────────────────────────────
echo "🚢 Deploying ts-autoscale-worker..."
$HELM upgrade --install ts-autoscale-worker "$SCRIPT_DIR/helm/ts-autoscale-worker" \
    --namespace default \
    --set temporal.host="$TEMPORAL_HOST" \
    --set temporal.namespace="$TEMPORAL_NAMESPACE" \
    --set starter.enabled=false
echo "✅ ts-autoscale-worker deployed"

# ── Step 11: Wait for readiness ───────────────────────────────────────────────
echo "⏳ Waiting for Grafana to be ready..."
$KUBECTL rollout status deployment/grafana -n default --timeout=120s

# ── Step 12: Provision Grafana dashboards via Terraform ──────────────────────
echo "📊 Provisioning Grafana dashboards..."
pushd "$REPO_ROOT/auto" > /dev/null
terraform init -input=false
terraform workspace new autoscale 2>/dev/null || terraform workspace select autoscale
terraform apply -var-file=autoscale-k8s.tfvars -auto-approve -input=false
popd > /dev/null
echo "✅ Grafana dashboards provisioned"

echo ""
echo "✅ Bootstrap complete!"
echo ""
echo "🌐 Access URLs:"
echo "  - Grafana:    http://localhost:31030 (admin/admin)"
echo "  - Prometheus: http://localhost:31090"
echo ""
echo "🔍 Verify deployment:"
echo "  kubectl --context kind-autoscale-workers get twd"
echo "  kubectl --context kind-autoscale-workers get hpa"
echo "  kubectl --context kind-autoscale-workers get --raw /apis/external.metrics.k8s.io/v1beta1"
echo ""
echo "🚦 Generate load (scales workers up):"
echo "  helm --kube-context kind-autoscale-workers upgrade ts-autoscale-worker \\"
echo "    $SCRIPT_DIR/helm/ts-autoscale-worker \\"
echo "    --set starter.enabled=true \\"
echo "    --set temporal.host=\"\$TEMPORAL_HOST\" \\"
echo "    --set temporal.namespace=\"\$TEMPORAL_NAMESPACE\""
echo ""
echo "🗑  Tear down:"
echo "  kind delete cluster --name autoscale-workers"
