#!/bin/bash

# Ray GPU fault tolerance demo using RayJob CRD
# GPU-accelerated Monte Carlo Portfolio Risk Simulation with spot interruption testing

set -e

echo "🎬 Ray GPU Portfolio Risk Analysis Demo"
echo "======================================"
echo "💰 GPU-accelerated Monte Carlo Portfolio Risk Simulation (100K paths)"
echo "📊 Financial risk metrics: VaR, CVaR, volatility analysis"
echo "⚡ 5+ minute runtime for spot interruption testing"
echo "🔄 Ray fault tolerance with automatic retries"
echo ""

# Check if namespace exists
if ! kubectl get namespace ray &> /dev/null; then
    echo "📦 Creating ray namespace..."
    kubectl create namespace ray
fi

# Check if Ray operator is installed
if ! kubectl get crd rayjobs.ray.io &> /dev/null; then
    echo "❌ Ray operator not found. Please run ./setup.sh first"
    exit 1
fi

# Clean up any existing job
echo "🧹 Cleaning up any existing RayJob..."
kubectl delete rayjob rayjob-portfolio -n ray --ignore-not-found=true
kubectl delete configmap ray-portfolio-code -n ray --ignore-not-found=true

# Wait a moment for cleanup
sleep 5

# Submit the GPU portfolio job
echo "🚀 Submitting GPU-accelerated Portfolio Risk Analysis job..."
kubectl apply -f k8s/ray-job-portfolio.yaml

echo "   ✅ RayJob submitted: rayjob-portfolio"
echo "   💰 Analyzing $10M portfolio with 100K Monte Carlo paths"
echo "   📊 Computing VaR, CVaR, and risk metrics across 5 assets"
echo "   ⏱️  Expected runtime: 5-8 minutes"
echo ""

# Wait for job to start
echo "⏳ Waiting for RayJob to initialize (45 seconds)..."
sleep 45

# Open Ray Dashboard in browser (fire and forget)
echo "🌐 Opening Ray Dashboard in browser..."
RAY_HEAD_SVC=$(kubectl get svc -n ray -l ray.io/cluster | grep head-svc | awk '{print $1}' | head -1)
if [ -n "$RAY_HEAD_SVC" ]; then
    # Start port-forward in background
    kubectl port-forward -n ray svc/$RAY_HEAD_SVC 8265:8265 > /dev/null 2>&1 &
    PORT_FORWARD_PID=$!
    sleep 3  # Give port-forward time to establish
    
    # Open in browser (Mac)
    if command -v open > /dev/null 2>&1; then
        open http://localhost:8265 > /dev/null 2>&1 &
        echo "   ✅ Ray Dashboard opened in browser at http://localhost:8265"
        echo "   🔗 Port-forward running in background (PID: $PORT_FORWARD_PID)"
    else
        echo "   🌐 Ray Dashboard available at: http://localhost:8265"
        echo "   🔗 Port-forward running in background (PID: $PORT_FORWARD_PID)"
    fi
else
    echo "   ⏳ Ray head service not found yet, will try again shortly..."
fi
echo ""

# Show cluster status
echo "📊 Ray cluster status:"
kubectl get rayjob rayjob-portfolio -n ray
echo ""

# Show pods and nodes
echo "🤖 Ray pods:"
kubectl get pods -n ray -l ray.io/cluster=rayjob-portfolio -o wide
echo ""

echo "🖥️  Cluster nodes:"
kubectl get nodes -o wide
echo ""

# Check for GPU nodes
GPU_NODES=$(kubectl get nodes -l nvidia.com/gpu.present=true --no-headers 2>/dev/null | wc -l || echo "0")
if [ "$GPU_NODES" -gt 0 ]; then
    echo "🎮 GPU nodes provisioned: $GPU_NODES"
    kubectl get nodes -l nvidia.com/gpu.present=true -o custom-columns="NAME:.metadata.name,INSTANCE:.metadata.labels.node\.kubernetes\.io/instance-type,ZONE:.metadata.labels.topology\.kubernetes\.io/zone,GPU:.status.allocatable.nvidia\.com/gpu" --no-headers | sed 's/^/   /'
else
    echo "⏳ GPU nodes still provisioning..."
fi

echo ""

# Try opening Ray Dashboard again if not opened yet
if [ -z "$RAY_HEAD_SVC" ]; then
    echo "🌐 Attempting to open Ray Dashboard..."
    RAY_HEAD_SVC=$(kubectl get svc -n ray -l ray.io/cluster | grep head-svc | awk '{print $1}' | head -1)
    if [ -n "$RAY_HEAD_SVC" ]; then
        # Check if port-forward is already running
        if ! pgrep -f "kubectl port-forward.*8265:8265" > /dev/null; then
            kubectl port-forward -n ray svc/$RAY_HEAD_SVC 8265:8265 > /dev/null 2>&1 &
            PORT_FORWARD_PID=$!
            sleep 2
        fi
        
        # Open in browser (Mac)
        if command -v open > /dev/null 2>&1; then
            open http://localhost:8265 > /dev/null 2>&1 &
            echo "   ✅ Ray Dashboard opened in browser at http://localhost:8265"
        else
            echo "   🌐 Ray Dashboard available at: http://localhost:8265"
        fi
    fi
fi

echo ""

# Monitor job progress with fault tolerance info
echo "📈 Portfolio Risk Analysis progress monitoring:"
echo "💡 This demo runs for 5+ minutes to allow spot interruption testing"
echo "🔄 Ray will automatically retry failed tasks on new nodes"
echo "⚡ Try triggering spot interruptions during execution!"
echo "💰 Computing risk metrics: VaR (95%, 99%), CVaR, volatility"
echo ""

# Wait for job to complete and show status
echo "   Monitoring job status (will check every 30 seconds)..."
for i in {1..20}; do  # Up to 10 minutes
    JOB_STATUS=$(kubectl get rayjob rayjob-portfolio -n ray -o jsonpath='{.status.jobStatus}' 2>/dev/null || echo "PENDING")
    CLUSTER_STATUS=$(kubectl get rayjob rayjob-portfolio -n ray -o jsonpath='{.status.rayClusterStatus.state}' 2>/dev/null || echo "unknown")
    
    echo "   [$(date +'%H:%M:%S')] Job: $JOB_STATUS | Cluster: $CLUSTER_STATUS"
    
    if [ "$JOB_STATUS" = "SUCCEEDED" ] || [ "$JOB_STATUS" = "FAILED" ]; then
        break
    fi
    
    # Show worker status every few iterations
    if [ $((i % 3)) -eq 0 ]; then
        WORKER_COUNT=$(kubectl get pods -n ray -l ray.io/group=gpu-workers --no-headers 2>/dev/null | wc -l)
        RUNNING_WORKERS=$(kubectl get pods -n ray -l ray.io/group=gpu-workers --field-selector=status.phase=Running --no-headers 2>/dev/null | wc -l)
        echo "      Workers: $RUNNING_WORKERS/$WORKER_COUNT running"
    fi
    
    sleep 30
done

# Try to get logs from the submitter job
echo ""
echo "📋 Getting portfolio risk analysis results..."
SUBMITTER_JOB=$(kubectl get jobs -n ray -l ray.io/rayjob=rayjob-portfolio -o name 2>/dev/null | head -1)
if [ -n "$SUBMITTER_JOB" ]; then
    echo "   Getting logs from $SUBMITTER_JOB"
    kubectl logs "$SUBMITTER_JOB" -n ray 2>/dev/null | tail -30 || echo "   Logs not available yet"
else
    echo "   Submitter job not found, checking RayJob events..."
    kubectl get events -n ray --field-selector involvedObject.name=rayjob-portfolio --sort-by='.lastTimestamp' | tail -5
fi

echo ""

# Check final status
echo "📋 Final RayJob status:"
kubectl get rayjob rayjob-portfolio -n ray -o wide

# Get job status
JOB_STATUS=$(kubectl get rayjob rayjob-portfolio -n ray -o jsonpath='{.status.jobStatus}' 2>/dev/null || echo "Unknown")
echo "   Job Status: $JOB_STATUS"

if [ "$JOB_STATUS" = "SUCCEEDED" ]; then
    echo ""
    echo "🎉 Portfolio Risk Analysis completed successfully!"
    echo ""
    echo "📊 Final risk metrics:"
    # Get the actual job logs to show the portfolio results
    kubectl logs job/rayjob-portfolio -n ray 2>/dev/null | grep -E "(Expected Return|Volatility|Value at Risk|Conditional VaR|GPU Accelerated|Total Paths)" | tail -10 || echo "   Results logged in Ray cluster"
else
    echo ""
    echo "🔄 Job status: $JOB_STATUS"
    echo ""
    echo "🔍 To monitor progress:"
    echo "   kubectl get rayjob rayjob-portfolio -n ray -w"
    echo ""
    echo "   To see logs:"
    echo "   kubectl logs -f job/rayjob-portfolio -n ray"
fi

echo ""
echo "🎯 What this demo shows:"
echo "   • GPU-accelerated Monte Carlo portfolio risk simulation (100K paths)"
echo "   • Financial risk metrics: VaR (95%, 99%), CVaR, volatility"
echo "   • Ray's fault tolerance with automatic task retries"
echo "   • EKS Auto Mode automatic GPU node provisioning"
echo "   • Spot instance cost optimization with resilience"
echo "   • Ray's distributed computing across multiple GPUs"
echo ""

echo "🧹 To clean up:"
echo "   kubectl delete rayjob rayjob-portfolio -n ray"
echo "   pkill -f \"kubectl port-forward.*8265:8265\"  # Stop Ray Dashboard port-forward"
echo "   (EKS Auto Mode will automatically scale down unused nodes)"
echo ""

echo "🔍 Additional commands:"
echo "   Ray Dashboard: kubectl get svc -n ray | grep head-svc"
echo "                  kubectl port-forward -n ray svc/<head-svc-name> 8265:8265"
echo "   Check GPU utilization: kubectl exec -n ray <gpu-worker-pod> -- nvidia-smi"
echo "   Monitor nodes: kubectl get nodes -w"
echo "   Trigger spot interruption: Use AWS console or CLI to interrupt spot instances"