# Configuration for autoscale Kind cluster (temporal-worker-controller)
# Uses NodePort 31030 for Grafana, kube-prometheus-stack Prometheus service
grafana_url    = "http://localhost:31030"
grafana_auth   = "admin:admin"
prometheus_url = "http://prometheus-kube-prometheus-prometheus.monitoring.svc:9090"
