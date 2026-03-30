#!/bin/bash
set -e

echo "🚀 Starting Temporal Worker Metrics Bootstrap"

# Load env vars
if [ ! -f ".env" ]; then
    echo "❌ Error: .env file not found"
    echo "Please create .env with TEMPORAL_HOST, TEMPORAL_NAMESPACE, and TEMPORAL_API_KEY"
    exit 1
fi
source .env
echo "✅ Environment loaded from .env"

# Create kind cluster
echo "📦 Creating kind cluster..."
kind create cluster --config kind-config.yaml
echo "✅ Kind cluster created"

# Build Docker images
echo "🔨 Building Docker images..."
docker build -t worker:latest -f golang/Dockerfile.worker golang/
docker build -t starter:latest -f golang/Dockerfile.starter golang/
docker build -t java-signal-aggregator:latest -f java/signal-aggregator/Dockerfile java/signal-aggregator/
echo "✅ Docker images built"

# Load images into kind
echo "📤 Loading images into kind cluster..."
kind load docker-image worker:latest
kind load docker-image starter:latest
kind load docker-image java-signal-aggregator:latest
echo "✅ Images loaded into kind"

# Create secrets
kubectl delete secret temporal-api-key -n default --ignore-not-found
kubectl create secret generic temporal-api-key --from-literal=api-key="$TEMPORAL_API_KEY" -n default
kubectl delete secret temporal-metrics-api-key -n default --ignore-not-found
kubectl create secret generic temporal-metrics-api-key --from-file=api-key-metrics=temporal-certs/api_key_metrics -n default
echo "✅ Secrets created"

# Deploy with Helm (without starters initially)
echo "⚙️  Deploying with Helm..."
helm upgrade --install temporal-worker-metrics ./helm/temporal-worker-metrics \
    --namespace default \
    --set temporal.host="$TEMPORAL_HOST" \
    --set temporal.namespace="$TEMPORAL_NAMESPACE" \
    --set starter.enabled=false
echo "✅ Helm deployment complete"

# Wait for prometheus to be ready
echo "⏳ Waiting for Prometheus to be ready..."
kubectl rollout status deployment/prometheus -n default --timeout=120s
echo "✅ Prometheus is ready"

# Wait for Grafana to be ready
echo "⏳ Waiting for Grafana to be ready..."
kubectl rollout status deployment/grafana -n default --timeout=120s
echo "✅ Grafana is ready"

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
echo ""

# Ask user if they want to launch starters
echo "🚦 Should we launch 100 starters? This will create workflow load."
read -p "Launch starters? (y/n): " -n 1 -r
echo ""
if [[ $REPLY =~ ^[Yy]$ ]]; then
    echo "🚀 Launching starters..."
    helm upgrade --install temporal-worker-metrics ./helm/temporal-worker-metrics \
        --namespace default \
        --set temporal.host="$TEMPORAL_HOST" \
        --set temporal.namespace="$TEMPORAL_NAMESPACE" \
        --set starter.enabled=true
    echo "✅ Starters launched"
else
    echo "⏸️  Starters not launched. You can manually start them later with:"
    echo "   ./redeploy-and-run-starter.sh"
fi

echo ""
echo "✨ Bootstrap complete!"
