#!/usr/bin/env bash
# Reapply Module 1 Blob Private Link using its existing shared VNet and subnet.
# Normal setup.sh provisioning already deploys these resources through Bicep.
# Usage: bash deploy-storage-private-link.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RESOURCE_GROUP="${RESOURCE_GROUP:-rg-agenthost-workshop}"
PRIVATE_ENDPOINT_SUBNET_NAME="${PRIVATE_ENDPOINT_SUBNET_NAME:-private-link-subnet}"

if [ "$#" -ne 0 ]; then
  echo "ERROR: This script takes no arguments; configure resource names with environment variables." >&2
  exit 1
fi

# Resolve only Module 1 resources; no AKS cluster is required.
SN=$(az group show \
  --resource-group "$RESOURCE_GROUP" \
  --query tags.deploymentSN \
  --output tsv | tr -d '\r\n')
if [ -z "$SN" ] || [ "$SN" = "null" ] || [ "$SN" = "None" ]; then
  echo "ERROR: deploymentSN tag not found on $RESOURCE_GROUP. Deploy Module 1 first." >&2
  exit 1
fi

VNET_NAME="${VNET_NAME:-sboxvnet-${SN}}"
STORAGE_ACCOUNT="${STORAGE_ACCOUNT:-stcagenthost${SN}}"
VNET_ID=$(az network vnet show \
  --resource-group "$RESOURCE_GROUP" \
  --name "$VNET_NAME" \
  --query id \
  --output tsv | tr -d '\r\n')
LOCATION=$(az network vnet show \
  --resource-group "$RESOURCE_GROUP" \
  --name "$VNET_NAME" \
  --query location \
  --output tsv | tr -d '\r\n')
PRIVATE_ENDPOINT_SUBNET_ID=$(az network vnet subnet show \
  --resource-group "$RESOURCE_GROUP" \
  --vnet-name "$VNET_NAME" \
  --name "$PRIVATE_ENDPOINT_SUBNET_NAME" \
  --query id \
  --output tsv | tr -d '\r\n')

echo "==> Reapplying shared Blob Private Link"
echo "    Resource group : $RESOURCE_GROUP"
echo "    VNet           : $VNET_NAME"
echo "    Storage        : $STORAGE_ACCOUNT"

az deployment group create \
  --resource-group "$RESOURCE_GROUP" \
  --name "storage-private-link-${SN}" \
  --template-file "$SCRIPT_DIR/storage-private-link.bicep" \
  --parameters \
    location="$LOCATION" \
    vnetId="$VNET_ID" \
    privateEndpointSubnetId="$PRIVATE_ENDPOINT_SUBNET_ID" \
    storageAccountName="$STORAGE_ACCOUNT" \
  --output table

echo "==> Blob Private Link deployed for workloads connected to $VNET_NAME."
