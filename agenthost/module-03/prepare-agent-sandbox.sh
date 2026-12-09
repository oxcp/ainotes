#!/usr/bin/env bash
# prepare-agent-sandbox.sh — Prepare Module 3 AKS + agent-sandbox environment
#
# Retrieves the deployment suffix (SN) from the Module 1 resource group tag,
# reuses the ACR / UAMI / Storage / APIM that Module 1 already created,
# provisions AKS (aks.bicep), installs the kubernetes-sigs/agent-sandbox
# controller (release manifest), and prepares the agent Sandbox manifest.
#
# agent-sandbox: https://github.com/kubernetes-sigs/agent-sandbox
#   (replaces the earlier self-built E2B Sandbox Manager, which does not run on Azure.)
#
# Usage: ./prepare-agent-sandbox.sh
# Env overrides: RESOURCE_GROUP, LOCATION, NAMESPACE, SERVICE_ACCOUNT, IMAGE_TAG,
#                KATA_NODEPOOL_NAME, KATA_NODE_VM_SIZE, AGENT_SANDBOX_VERSION
# Prerequisites: Module 1 deployed; build-container-image.sh run; kubectl and az installed.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

RESOURCE_GROUP="${RESOURCE_GROUP:-rg-agenthost-workshop}"
NAMESPACE="${NAMESPACE:-agent}"
SERVICE_ACCOUNT="${SERVICE_ACCOUNT:-agent-sa}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
KATA_NODEPOOL_NAME="${KATA_NODEPOOL_NAME:-kata}"
KATA_NODE_VM_SIZE="${KATA_NODE_VM_SIZE:-Standard_D4s_v7}"
# Model inference routes through the Module 1 APIM AI gateway.
LLM_MODEL="${LLM_MODEL:-gpt-5.4-mini}"
# Pick a released version from https://github.com/kubernetes-sigs/agent-sandbox/releases
AGENT_SANDBOX_VERSION="${AGENT_SANDBOX_VERSION:-v0.5.2}"

echo "==> [1/7] Retrieving deployment suffix (SN) from Module 1 resource group"
SN=$(az group show --resource-group "$RESOURCE_GROUP" --query "tags.deploymentSN" --output tsv 2>/dev/null | tr -d "\r\n" || echo "")
if [ -z "$SN" ]; then
  echo "ERROR: deploymentSN tag not found on $RESOURCE_GROUP. Deploy Module 1 first."
  exit 1
fi
echo "    SN=$SN"

# ── Module 1 resource names (reused, never recreated) ─────────────────────────
ACR_NAME="acragenthost${SN}"
IDENTITY_NAME="id-agenthost-${SN}"
STORAGE_ACCOUNT="stcagenthost${SN}"
APIM_NAME="apim-agenthost-${SN}"
AKS_NAME="aks-agenthost-${SN}"
LOCATION="${LOCATION:-$(az group show -g "$RESOURCE_GROUP" --query location -o tsv | tr -d "\r\n")}"
# Region for the AKS cluster + its node resource group. The AKS resource is still
# created INTO the Module 1 resource group ($RESOURCE_GROUP); only its region
# differs. Override with AKS_LOCATION=<region>.
AKS_LOCATION="$LOCATION"
echo "    ACR=$ACR_NAME  UAMI=$IDENTITY_NAME  Storage=$STORAGE_ACCOUNT  APIM=$APIM_NAME"

echo "==> [2/7] Deploying baseline AKS (reusing ACR/UAMI/Storage/VNet) via Bicep"
az deployment group create \
  --resource-group "$RESOURCE_GROUP" \
  --template-file aks.bicep \
  --parameters \
      location="$AKS_LOCATION" \
      deploymentSN="$SN" \
      aksName="$AKS_NAME" \
      acrName="$ACR_NAME" \
      identityName="$IDENTITY_NAME" \
      storageAccountName="$STORAGE_ACCOUNT" \
      namespace="$NAMESPACE" \
      serviceAccountName="$SERVICE_ACCOUNT" \
  --output none

AKS_SUBNET_ID=$(az network vnet subnet show \
  --resource-group "$RESOURCE_GROUP" \
  --vnet-name "sboxvnet-${SN}" \
  --name aks-subnet \
  --query id \
  --output tsv | tr -d '\r\n')

echo "==> [3/7] Enabling AKS Pod Sandboxing on an Azure Linux node pool"
if az aks nodepool show --resource-group "$RESOURCE_GROUP" --cluster-name "$AKS_NAME" --name "$KATA_NODEPOOL_NAME" --output none 2>/dev/null; then
  echo "    Node pool $KATA_NODEPOOL_NAME already exists; reusing it"
else
  az aks nodepool add \
    --resource-group "$RESOURCE_GROUP" \
    --cluster-name "$AKS_NAME" \
    --name "$KATA_NODEPOOL_NAME" \
    --mode User \
    --vnet-subnet-id "$AKS_SUBNET_ID" \
    --node-vm-size "$KATA_NODE_VM_SIZE" \
    --node-count 1 \
    --enable-cluster-autoscaler \
    --min-count 1 \
    --max-count 10 \
    --os-sku AzureLinux \
    --workload-runtime KataVmIsolation \
    --node-taints "kata=true:NoSchedule" \
    --labels "kata-containers=true" \
    --output none
fi
# az aks update --resource-group "$RESOURCE_GROUP" --name "$AKS_NAME" --output none
az aks get-credentials --resource-group "$RESOURCE_GROUP" --name "$AKS_NAME" --overwrite-existing
# kubectl get runtimeclass kata-vm-isolation >/dev/null

echo "==> [4/7] Installing the agent-sandbox controller from release manifest ($AGENT_SANDBOX_VERSION)"
# Install core + extensions in one collision-free manifest, as recommended by
# the upstream project README/docs.
AGENT_SANDBOX_MANIFEST_URL="https://github.com/kubernetes-sigs/agent-sandbox/releases/download/${AGENT_SANDBOX_VERSION}/sandbox-with-extensions.yaml"
echo "Installing Kubernetes Agent-Sandbox. Release manifest URL: $AGENT_SANDBOX_MANIFEST_URL"
kubectl apply -f "$AGENT_SANDBOX_MANIFEST_URL"
kubectl wait --for=condition=Established crd/sandboxes.agents.x-k8s.io --timeout=2m
kubectl wait --for=condition=Ready pod -l app=agent-sandbox-controller -n agent-sandbox-system --timeout=5m

echo "==> [5/7] Creating namespace"
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

echo "==> [6/7] Creating runtime secrets for APIM and the model"
APIM_GATEWAY_URL="https://${APIM_NAME}.azure-api.net/foundry"

kubectl create secret generic agent-config \
  --namespace "$NAMESPACE" \
  --from-literal=storage-account="$STORAGE_ACCOUNT" \
  --from-literal=blob-container="agent-state" \
  --from-literal=apim-endpoint="$APIM_GATEWAY_URL" \
  --from-literal=llm-model="$LLM_MODEL" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "==> [7/7] Configuring Blob CSI persistence and preparing the Sandbox manifest"
# The node-side Blob CSI driver authenticates with the kubelet identity. The
# application UAMI remains dedicated to Foundry/APIM access inside the pod.
KUBELET_CLIENT_ID=$(az aks show -g "$RESOURCE_GROUP" -n "$AKS_NAME" --query identityProfile.kubeletidentity.clientId -o tsv | tr -d "\r\n")
sed "s|<RESOURCE_GROUP>|${RESOURCE_GROUP}|g; s|<STORAGE_ACCOUNT>|${STORAGE_ACCOUNT}|g; s|<KUBELET_CLIENT_ID>|${KUBELET_CLIENT_ID}|g; s|<NAMESPACE>|${NAMESPACE}|g" \
  agent-storage.yaml.example > agent-storage.yaml
kubectl apply -f agent-storage.yaml
kubectl wait --for=jsonpath='{.status.phase}'=Bound pvc/agent-state --namespace "$NAMESPACE" --timeout=2m

# Replace the workload placeholders with the actual values for this deployment.
IDENTITY_CLIENT_ID=$(az identity show -g "$RESOURCE_GROUP" -n "$IDENTITY_NAME" --query clientId -o tsv | tr -d "\r\n")
cp agent-sandbox.yaml.example agent-sandbox.yaml
sed "s|<ACR_NAME>|${ACR_NAME}|g; s|<IMAGE_TAG>|${IMAGE_TAG}|g; s|<NAMESPACE>|${NAMESPACE}|g; s|<IDENTITY_CLIENT_ID>|${IDENTITY_CLIENT_ID}|g" \
  agent-sandbox.yaml > agent-sandbox.yaml.tmp && mv agent-sandbox.yaml.tmp agent-sandbox.yaml

echo ""
echo "==> Solution B infrastructure prepared. Continue with README: Deploy agent in Sandbox."
echo "    SN            : $SN"
echo "    AKS           : $AKS_NAME"
echo "    Namespace     : $NAMESPACE"
echo "    Kata pool     : $KATA_NODEPOOL_NAME ($KATA_NODE_VM_SIZE, AzureLinux, KataVmIsolation)"
echo "    agent-sandbox : $AGENT_SANDBOX_VERSION (ns agent-sandbox-system)"
echo "    ACR           : ${ACR_NAME}.azurecr.io"
echo "    APIM          : $APIM_GATEWAY_URL"
