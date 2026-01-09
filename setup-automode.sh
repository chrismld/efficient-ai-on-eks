#!/bin/bash

# Setup script for Ray on EKS Auto Mode GPU demo
# Assumes the cluster is running EKS Auto Mode with managed Karpenter
# Sets up KubeRay operator and Karpenter NodePools for EKS Auto Mode only
# For Karpenter OSS, use setup-karpenter-oss.sh instead

set -e

# Parse command line arguments
while [[ $# -gt 0 ]]; do
  case $1 in
    -h|--help)
      echo "Usage: $0"
      echo ""
      echo "This script sets up Ray on EKS Auto Mode with managed Karpenter."
      echo "For Karpenter OSS setup, use setup-karpenter-oss.sh instead."
      echo ""
      echo "Prerequisites:"
      echo "- EKS Auto Mode cluster must already be configured"
      echo "- kubectl must be configured to access the cluster"
      echo ""
      echo "Options:"
      echo "  -h, --help    Show this help message"
      exit 0
      ;;
    *)
      echo "Unknown option $1"
      echo "Use --help for usage information"
      exit 1
      ;;
  esac
done

echo "🚀 Setting up Ray on EKS Auto Mode GPU Demo"
echo "============================================"

# Check prerequisites
echo "📋 Checking prerequisites..."

if ! command -v kubectl &> /dev/null; then
    echo "❌ kubectl not found. Please install kubectl first."
    exit 1
fi

if ! command -v helm &> /dev/null; then
    echo "❌ helm not found. Please install helm first."
    exit 1
fi

echo "✅ Prerequisites check passed"

# Verify EKS Auto Mode
echo "🔍 Verifying EKS Auto Mode..."
if ! kubectl get nodeclass default &> /dev/null; then
    echo "❌ EKS Auto Mode not detected. Default NodeClass not found."
    echo "   This script is for EKS Auto Mode only."
    echo "   For Karpenter OSS, use setup-karpenter-oss.sh instead."
    exit 1
fi

if ! kubectl get nodes &> /dev/null; then
    echo "❌ Cannot connect to cluster. Please check your kubeconfig."
    exit 1
fi

echo "   ✅ Connected to EKS Auto Mode cluster"

# Get cluster info
CLUSTER_NAME=$(kubectl config current-context | cut -d'/' -f2 2>/dev/null || echo "unknown")
echo "📡 Current cluster: $CLUSTER_NAME"

# Install KubeRay operator
echo "⚙️  Installing KubeRay operator..."
helm repo add kuberay https://ray-project.github.io/kuberay-helm/ &> /dev/null || true
helm repo update &> /dev/null

if ! helm list -n kuberay-system | grep -q kuberay-operator; then
    helm install kuberay-operator kuberay/kuberay-operator \
        --namespace kuberay-system \
        --create-namespace \
        --version 1.0.0 \
        --wait
    echo "   ✅ KubeRay operator installed"
else
    echo "   ✅ KubeRay operator already installed"
fi

# Create ray namespace
echo "📁 Creating ray namespace..."
kubectl apply -f k8s/namespace.yaml

# Deploy EKS Auto Mode NodePools
echo "🏗️  Deploying EKS Auto Mode NodePools..."
kubectl apply -f karpenter/automode/nodepools.yaml

echo "   ✅ EKS Auto Mode NodePools deployed:"
echo "      - ray-head-pool (on-demand, stable head nodes)"
echo "      - ray-gpu-workers (spot/on-demand GPU workers)"
echo "      - ray-cpu-workers (spot/on-demand CPU workers)"
echo "      - Using default Bottlerocket NodeClass"

echo ""
echo "🎉 EKS Auto Mode setup complete!"
echo ""
echo "📊 Cluster Status:"
kubectl get nodes
echo ""
echo "🚀 Next steps:"
echo "1. Run the demo: ./demo.sh"
echo "2. The demo will create a RayJob that uses GPU workers"
echo "3. During the 5+ minute simulation, trigger spot interruptions to test fault tolerance"
echo "4. Monitor Ray dashboard: kubectl port-forward -n ray svc/rayjob-portfolio-*-head-svc 8265:8265"