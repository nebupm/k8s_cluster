#!/bin/bash
set -e
set -o pipefail

# Script to remove a node or an entire cluster from Multipass.
# Usage: ./infra/delete_nodes.sh -c <cluster_name> [-n <node_id>] [-h]

# --- Resolve Project Root ---
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# --- Define Absolute Paths ---
MANAGE_CLUSTER_SCRIPT="$PROJECT_ROOT/infra/manage_cluster.sh"

show_help() {
    echo "Usage: $0 -c <cluster_name> [-n <node_id>] [-h]"
    echo ""
    echo "Deletes a specific node or all nodes associated with a cluster."
    echo ""
    echo "Options:"
    echo "  -c <name>      Name of the cluster (must match infra/config/k8config-<name>.json)."
    echo "  -n <id>        Specific node to delete (e.g., m1, w2). If omitted, deletes all nodes."
    echo "  -h, --help     Show this help message and exit."
    echo ""
    echo "Example:"
    echo "  $0 -c k8slab                 # Delete all nodes in 'k8slab'"
    echo "  $0 -c k8slab -n w3           # Delete worker node 3 in 'k8slab'"
}

while getopts "c:n:h" opt; do
  case $opt in
    c) CLUSTER_NAME="$OPTARG" ;;
    n) NODE_NAME="$OPTARG" ;;
    h) show_help; exit 0 ;;
    *) show_help; exit 1 ;;
  esac
done

if [ -z "$CLUSTER_NAME" ]; then echo "Error: -c required."; show_help; exit 1; fi

# --- Define Cluster-Specific Paths ---
KUBECONFIG_PATH="$PROJECT_ROOT/${CLUSTER_NAME}.kubeconfig"
INFRA_CONFIG="$PROJECT_ROOT/infra/config/k8config-${CLUSTER_NAME}.json"
INVENTORY_FILE="$PROJECT_ROOT/ansible/inventory-${CLUSTER_NAME}.ini"

if [ ! -f "$INFRA_CONFIG" ]; then echo "ERROR: $INFRA_CONFIG not found."; exit 1; fi

# --- Full Cluster Deletion ---
if [ -z "$NODE_NAME" ]; then
    echo "Deleting full cluster VMs: $CLUSTER_NAME..."
    
    # Process Managers
    MANAGERS=$(jq -r '.manager | keys[]' "$INFRA_CONFIG" 2>/dev/null || echo "")
    for id in $MANAGERS; do
        vm_name="${CLUSTER_NAME}-m${id}"
        echo "Deleting VM $vm_name..."
        multipass delete "$vm_name" --purge || true
    done

    # Process Workers
    WORKERS=$(jq -r '.worker | keys[]' "$INFRA_CONFIG" 2>/dev/null || echo "")
    for id in $WORKERS; do
        vm_name="${CLUSTER_NAME}-w${id}"
        echo "Deleting VM $vm_name..."
        multipass delete "$vm_name" --purge || true
    done

    echo "Cluster $CLUSTER_NAME VMs deleted. Configuration files preserved."
    exit 0
fi

# --- Targeted Node Deletion ---
FULL_NODE_NAME="${CLUSTER_NAME}-${NODE_NAME}"
ROLE_PREFIX="${NODE_NAME:0:1}"
ID="${NODE_NAME:1}"

if [ "$ROLE_PREFIX" == "m" ]; then ROLE="manager"; elif [ "$ROLE_PREFIX" == "w" ]; then ROLE="worker"; else echo "Error: Node name must start with 'm' or 'w'."; exit 1; fi

echo "Draining node $FULL_NODE_NAME..."
export KUBECONFIG="$KUBECONFIG_PATH"
kubectl drain "$FULL_NODE_NAME" --ignore-daemonsets --delete-emptydir-data || true
kubectl delete node "$FULL_NODE_NAME" --ignore-not-found || true

echo "Deleting VM $FULL_NODE_NAME..."
multipass delete "$FULL_NODE_NAME" --purge || true

echo "Updating $INFRA_CONFIG..."
if jq --arg role "$ROLE" --arg id "$ID" '.[$role] |= (del(.[$id]))' "$INFRA_CONFIG" > "${INFRA_CONFIG}.tmp"; then
    mv "${INFRA_CONFIG}.tmp" "$INFRA_CONFIG"
fi

echo "Regenerating inventory..."
"$MANAGE_CLUSTER_SCRIPT" -c "$CLUSTER_NAME" -i

echo "--- Node $FULL_NODE_NAME removed successfully. ---"
