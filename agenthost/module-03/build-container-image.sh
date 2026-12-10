#!/usr/bin/env bash
# Build the shared Module 3 / Module 4 agent image without provisioning AKS.
# Usage: bash build-container-image.sh
# Overrides: RESOURCE_GROUP, IMAGE_TAG

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RESOURCE_GROUP="${RESOURCE_GROUP:-rg-agenthost-workshop}"
IMAGE_TAG="${IMAGE_TAG:-latest}"

echo "==> Retrieving Module 1 deployment suffix"
SN=$(az group show \
  --resource-group "$RESOURCE_GROUP" \
  --query tags.deploymentSN \
  --output tsv | tr -d '\r\n')
if [ -z "$SN" ] || [ "$SN" = "null" ] || [ "$SN" = "None" ]; then
  echo "ERROR: deploymentSN tag not found on $RESOURCE_GROUP. Deploy Module 1 first." >&2
  exit 1
fi

ACR_NAME="acragenthost${SN}"

# Remote ACR builds do not need a local container runtime. Runtime settings
# come from Kubernetes secrets or Sandbox environment variables, not the image.
echo "==> Building ${ACR_NAME}.azurecr.io/agent-host:${IMAGE_TAG}"
cp agent-src/app/.env.example agent-src/app/.env
sed -i "s|<SN>|${SN}|g" agent-src/app/.env
az acr build \
  --registry "$ACR_NAME" \
  --image "agent-host:${IMAGE_TAG}" \
  "$SCRIPT_DIR/agent-src"

echo "==> Shared agent image is ready for Module 3 or Module 4."
