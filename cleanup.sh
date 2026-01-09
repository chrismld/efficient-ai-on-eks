#!/bin/bash

# Simple cleanup script for Ray on EKS Auto Mode GPU demo
# Cleans up Ray jobs, port-forwards, and optionally scales down nodes

set -e

echo "🧹 Ray Demo Cleanup"
echo "=================="

# Clean up Ray jobs
echo "🗑️  Cleaning up Ray jobs..."
if kubectl get rayjob rayjob-portfolio -n ray &> /dev/null; then
    kubectl delete rayjob rayjob-portfolio -n ray
    echo "   ✅ RayJob 'rayjob-portfolio' deleted"
else
    echo "   ℹ️  No RayJob 'rayjob-portfolio' found"
fi

# Clean up ConfigMaps
echo "🗑️  Cleaning up ConfigMaps..."
if kubectl get configmap ray-portfolio-code -n ray &> /dev/null; then
    kubectl delete configmap ray-portfolio-code -n ray
    echo "   ✅ ConfigMap 'ray-portfolio-code' deleted"
else
    echo "   ℹ️  No ConfigMap 'ray-portfolio-code' found"
fi

# Stop Ray Dashboard port-forwards
echo "🌐 Stopping Ray Dashboard port-forwards..."
if pgrep -f "kubectl port-forward.*8265:8265" > /dev/null; then
    pkill -f "kubectl port-forward.*8265:8265"
    echo "   ✅ Ray Dashboard port-forward stopped"
else
    echo "   ℹ️  No Ray Dashboard port-forward running"
fi

# Show current cluster status
echo ""
echo "📊 Current cluster status:"
echo "   Nodes:"
kubectl get nodes --no-headers | wc -l | xargs echo "      Total nodes:"
kubectl get nodes -l workload-type=ray-gpu --no-headers 2>/dev/null | wc -l | xargs echo "      GPU nodes:"
kubectl get nodes -l workload-type=ray-head --no-headers 2>/dev/null | wc -l | xargs echo "      Head nodes:"

echo "   Ray resources:"
RAY_JOBS=$(kubectl get rayjob -n ray --no-headers 2>/dev/null | wc -l)
RAY_PODS=$(kubectl get pods -n ray --no-headers 2>/dev/null | wc -l)
echo "      RayJobs: $RAY_JOBS"
echo "      Ray pods: $RAY_PODS"

echo ""
echo "✅ Cleanup complete!"
echo ""
echo "💡 Notes:"
echo "   • EKS Auto Mode will automatically scale down unused nodes"
echo "   • This may take 5-10 minutes after workloads are removed"
echo "   • You can monitor with: kubectl get nodes -w"
echo ""
echo "🚀 To run the demo again: ./demo.sh"