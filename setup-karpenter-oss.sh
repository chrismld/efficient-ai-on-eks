#!/bin/bash

# Setup script for Ray on Karpenter OSS with Bottlerocket image caching
# Assumes the cluster already has Karpenter OSS installed
# Sets up KubeRay operator, Karpenter NodePools, and pre-caches Ray images

set -e

# Parse command line arguments
INSTANCE_PROFILE_NAME=""
SKIP_IMAGE_CACHE=false
FORCE_NEW_SNAPSHOT=false
while [[ $# -gt 0 ]]; do
  case $1 in
    --instance-profile)
      INSTANCE_PROFILE_NAME="$2"
      shift 2
      ;;
    --skip-image-cache)
      SKIP_IMAGE_CACHE=true
      shift
      ;;
    --force-new-snapshot)
      FORCE_NEW_SNAPSHOT=true
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--instance-profile PROFILE_NAME] [--skip-image-cache] [--force-new-snapshot]"
      echo ""
      echo "Options:"
      echo "  --instance-profile PROFILE_NAME  Specify instance profile for Karpenter OSS"
      echo "  --skip-image-cache               Skip Bottlerocket image caching setup"
      echo "  --force-new-snapshot             Force creation of new snapshot (ignore existing)"
      echo "  -h, --help                       Show this help message"
      echo ""
      echo "This script sets up Ray on Karpenter OSS with Bottlerocket image caching"
      echo "for faster container startup times. By default, it will reuse existing"
      echo "Ray image snapshots if found."
      echo ""
      echo "Prerequisites:"
      echo "- Karpenter OSS must already be installed and configured"
      echo "- kubectl must be configured to access the cluster"
      exit 0
      ;;
    *)
      echo "Unknown option $1"
      echo "Use --help for usage information"
      exit 1
      ;;
  esac
done

echo "🚀 Setting up Ray on Karpenter OSS with Bottlerocket Image Caching"
echo "=================================================================="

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

if ! command -v aws &> /dev/null; then
    echo "❌ aws cli not found. Please install AWS CLI first."
    exit 1
fi

if ! command -v git &> /dev/null; then
    echo "❌ git not found. Please install git first."
    exit 1
fi

echo "✅ Prerequisites check passed"

echo "� Setting up Ray on Karpenter OSS with Bottlerocket Image Caching"
echo "=================================================================="

# Get cluster name
CLUSTER_NAME=$(kubectl config current-context | cut -d'/' -f2 2>/dev/null || echo "unknown")
echo "📡 Current cluster: $CLUSTER_NAME"

# Get instance profile name
if [ -n "$INSTANCE_PROFILE_NAME" ]; then
    # Use provided instance profile name
    INSTANCE_PROFILE="$INSTANCE_PROFILE_NAME"
    echo "📝 Using provided instance profile: $INSTANCE_PROFILE"
else
    # Try to get instance profile from existing default EC2NodeClass
    echo "🔍 Looking for existing default EC2NodeClass..."
    DEFAULT_INSTANCE_PROFILE=$(kubectl get ec2nodeclass default -o jsonpath='{.spec.role}' 2>/dev/null || echo "")
    
    if [ -n "$DEFAULT_INSTANCE_PROFILE" ]; then
        INSTANCE_PROFILE="$DEFAULT_INSTANCE_PROFILE"
        echo "✅ Found instance profile from default EC2NodeClass: $INSTANCE_PROFILE"
    else
        echo "❌ Could not find instance profile"
        echo "   Please provide instance profile name using: --instance-profile <name>"
        echo "   Or ensure a default EC2NodeClass exists with role set"
        echo "   Example: ./setup-karpenter-oss.sh --instance-profile KarpenterNodeInstanceProfile"
        exit 1
    fi
fi

# Setup Bottlerocket image caching
if [ "$SKIP_IMAGE_CACHE" = false ]; then
    echo "🖼️  Setting up Bottlerocket image caching for Ray images..."
    echo "   This will create EBS snapshots with pre-cached Ray images for faster startup"
    
    # Get current region
    AWS_REGION=$(aws configure get region || echo "us-west-2")
    echo "   🌍 Using AWS region: $AWS_REGION"
    
    # Check if a Ray images snapshot already exists
    echo "   � Checking for existing Ray images snapshot..."
    EXISTING_SNAPSHOT=$(aws ec2 describe-snapshots \
        --region $AWS_REGION \
        --owner-ids self \
        --filters "Name=description,Values=*rayproject/ray*" \
        --query 'Snapshots | sort_by(@, &StartTime) | [-1].SnapshotId' \
        --output text 2>/dev/null || echo "None")
    
    if [ "$FORCE_NEW_SNAPSHOT" = true ]; then
        echo "   🔄 Forcing creation of new snapshot (--force-new-snapshot specified)"
        
        # Clone bottlerocket-images-cache if not exists
        if [ ! -d "/tmp/bottlerocket-images-cache" ]; then
            echo "   📥 Cloning bottlerocket-images-cache repository..."
            git clone https://github.com/aws-samples/bottlerocket-images-cache.git /tmp/bottlerocket-images-cache
        else
            echo "   📁 Using existing bottlerocket-images-cache repository"
            cd /tmp/bottlerocket-images-cache && git pull origin main
        fi
        
        cd /tmp/bottlerocket-images-cache
        
        # Create EBS snapshot with Ray images (quiet mode outputs only snapshot ID)
        echo "   📸 Creating EBS snapshot with Ray images (this may take 5-10 minutes)..."
        set +e  # Temporarily disable exit on error to capture output
        SNAPSHOT_OUTPUT=$(./snapshot.sh \
            --region $AWS_REGION \
            --instance-type c5.large \
            --snapshot-size 50 \
            --encrypt \
            --quiet \
            "docker.io/rayproject/ray:2.46.0-py310,docker.io/rayproject/ray:2.46.0-py310-gpu" 2>&1)
        SNAPSHOT_EXIT_CODE=$?
        set -e  # Re-enable exit on error
        
        # Extract the snapshot ID from the last line of output
        SNAPSHOT_ID=$(echo "$SNAPSHOT_OUTPUT" | tail -n 1 | grep -o 'snap-[0-9a-f]*' || echo "")
        
        if [ $SNAPSHOT_EXIT_CODE -eq 0 ] && [ -n "$SNAPSHOT_ID" ] && [[ "$SNAPSHOT_ID" =~ ^snap-[0-9a-f]+$ ]]; then
            echo "   ✅ Created EBS snapshot: $SNAPSHOT_ID"
            USE_SNAPSHOT=true
        else
            echo "   ⚠️  Could not create EBS snapshot, proceeding without image caching"
            if [ $SNAPSHOT_EXIT_CODE -ne 0 ]; then
                echo "   Snapshot script failed with exit code: $SNAPSHOT_EXIT_CODE"
            fi
            if [ -n "$SNAPSHOT_OUTPUT" ]; then
                echo "   Output: $SNAPSHOT_OUTPUT"
            fi
            USE_SNAPSHOT=false
        fi
    elif [ "$EXISTING_SNAPSHOT" != "None" ] && [ -n "$EXISTING_SNAPSHOT" ] && [[ "$EXISTING_SNAPSHOT" =~ ^snap-[0-9a-f]+$ ]]; then
        echo "   ✅ Found existing Ray images snapshot: $EXISTING_SNAPSHOT"
        echo "   ⏭️  Reusing existing snapshot instead of creating new one"
        SNAPSHOT_ID="$EXISTING_SNAPSHOT"
        USE_SNAPSHOT=true
    else
        echo "   📸 No existing Ray images snapshot found, creating new one..."
        
        # Clone bottlerocket-images-cache if not exists
        if [ ! -d "/tmp/bottlerocket-images-cache" ]; then
            echo "   📥 Cloning bottlerocket-images-cache repository..."
            git clone https://github.com/aws-samples/bottlerocket-images-cache.git /tmp/bottlerocket-images-cache
        else
            echo "   📁 Using existing bottlerocket-images-cache repository"
            cd /tmp/bottlerocket-images-cache && git pull origin main
        fi
        
        cd /tmp/bottlerocket-images-cache
        
        # Create EBS snapshot with Ray images (quiet mode outputs only snapshot ID)
        echo "   📸 Creating EBS snapshot with Ray images (this may take 5-10 minutes)..."
        set +e  # Temporarily disable exit on error to capture output
        SNAPSHOT_OUTPUT=$(./snapshot.sh \
            --region $AWS_REGION \
            --instance-type c5.large \
            --snapshot-size 50 \
            --encrypt \
            --quiet \
            "docker.io/rayproject/ray:2.46.0-py310,docker.io/rayproject/ray:2.46.0-py310-gpu" 2>&1)
        SNAPSHOT_EXIT_CODE=$?
        set -e  # Re-enable exit on error
        
        # Extract the snapshot ID from the last line of output
        SNAPSHOT_ID=$(echo "$SNAPSHOT_OUTPUT" | tail -n 1 | grep -o 'snap-[0-9a-f]*' || echo "")
        
        if [ $SNAPSHOT_EXIT_CODE -eq 0 ] && [ -n "$SNAPSHOT_ID" ] && [[ "$SNAPSHOT_ID" =~ ^snap-[0-9a-f]+$ ]]; then
            echo "   ✅ Created EBS snapshot: $SNAPSHOT_ID"
            USE_SNAPSHOT=true
        else
            echo "   ⚠️  Could not create EBS snapshot, proceeding without image caching"
            if [ $SNAPSHOT_EXIT_CODE -ne 0 ]; then
                echo "   Snapshot script failed with exit code: $SNAPSHOT_EXIT_CODE"
            fi
            if [ -n "$SNAPSHOT_OUTPUT" ]; then
                echo "   Output: $SNAPSHOT_OUTPUT"
            fi
            USE_SNAPSHOT=false
        fi
    fi
    
    # Cleanup repository if we cloned it for snapshot creation
    if [ "$CREATE_NEW_SNAPSHOT" = true ] && [ -d "/tmp/bottlerocket-images-cache" ]; then
        cd - > /dev/null 2>&1 || true
        rm -rf /tmp/bottlerocket-images-cache
    fi
else
    echo "⏭️  Skipping Bottlerocket image caching (--skip-image-cache specified)"
    USE_SNAPSHOT=false
fi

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

# Deploy Karpenter NodeClasses and NodePools
echo "🏗️  Deploying Karpenter OSS manifests..."

# Create temporary manifests with substitutions
mkdir -p /tmp/karpenter-manifests

# Substitute snapshot ID in NodeClass if using snapshot
if [ "$USE_SNAPSHOT" = true ]; then
    # Use NodeClass with EBS snapshot
    echo "   📸 Using NodeClass with EBS snapshot for faster image pulls"
    sed -e "s/SNAPSHOT_ID/$SNAPSHOT_ID/g" \
        karpenter/karpenter-oss/nodeclasses.yaml > /tmp/karpenter-manifests/nodeclasses.yaml
else
    # Use NodeClass without snapshot (just copy as-is since cluster name and role are already correct)
    echo "   📦 Using standard NodeClass without image caching"
    cp karpenter/karpenter-oss/nodeclasses.yaml /tmp/karpenter-manifests/nodeclasses.yaml
    # Remove the snapshot configuration
    sed -i '/snapshotID:/d' /tmp/karpenter-manifests/nodeclasses.yaml
fi

# Copy NodePools (no substitution needed)
cp karpenter/karpenter-oss/nodepools.yaml /tmp/karpenter-manifests/nodepools.yaml

# Apply manifests
kubectl apply -f /tmp/karpenter-manifests/

# Cleanup
rm -rf /tmp/karpenter-manifests

echo "   ✅ Karpenter OSS manifests deployed:"
echo "      - ray-bottlerocket-nodeclass (Bottlerocket EC2NodeClass)"
if [ "$USE_SNAPSHOT" = true ]; then
    echo "      - EBS snapshot: $SNAPSHOT_ID (pre-cached Ray images)"
fi
echo "      - ray-head-pool (on-demand, stable head nodes)"
echo "      - ray-gpu-workers (spot/on-demand GPU workers)"
echo "      - ray-cpu-workers (spot/on-demand CPU workers)"

echo ""
echo "🎉 Karpenter OSS setup complete!"
echo ""
echo "📊 Cluster Status:"
kubectl get nodes
echo ""
echo "🚀 Next steps:"
echo "1. Run the demo: ./demo.sh"
echo "2. The demo will create a RayJob that uses GPU workers"
if [ "$USE_SNAPSHOT" = true ]; then
    echo "3. Nodes will start faster thanks to pre-cached Ray images"
fi
echo "4. During the 5+ minute simulation, trigger spot interruptions to test fault tolerance"
echo "5. Monitor Ray dashboard: kubectl port-forward -n ray svc/rayjob-portfolio-*-head-svc 8265:8265"