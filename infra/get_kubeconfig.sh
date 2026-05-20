#!/bin/bash
set -e
set -o pipefail

# Script to extract the admin.conf from the first manager of a cluster and dump it to stdout.
# Usage: ./infra/get_kubeconfig.sh -c <cluster_name>

# --- Resolve Project Root ---
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

show_help() {
    echo "Usage: $0 -c <cluster_name> [-h]"
    echo ""
    echo "Extracts the Kubernetes admin.conf from the first manager node and dumps it to stdout."
    echo ""
    echo "Options:"
    echo "  -c <name>      Name of the cluster (must match infra/config/k8config-<name>.json)."
    echo "  -h, --help     Show this help message and exit."
    echo ""
    echo "Example:"
    echo "  $0 -c k8slab > k8slab.kubeconfig"
}

# --- Argument Parsing ---
CLUSTER_NAME=""

if [ $# -eq 0 ]; then
    show_help
    exit 0
fi

for arg in "$@"; do
  if [ "$arg" == "--help" ]; then
    show_help
    exit 0
  fi
done

while getopts "c:h" opt; do
  case $opt in
    c) CLUSTER_NAME="$OPTARG" ;;
    h) show_help; exit 0 ;;
    *) show_help; exit 1 ;;
  esac
done

# --- Validation ---
if [ -z "$CLUSTER_NAME" ]; then
    echo "ERROR: Cluster name must be provided via -c." >&2
    exit 1
fi

if [[ "$CLUSTER_NAME" == *"-"* ]]; then
    echo "ERROR: Cluster name cannot contain dashes (-)." >&2
    exit 1
fi

CONFIG_FILE="$PROJECT_ROOT/infra/config/k8config-${CLUSTER_NAME}.json"
if [ ! -f "$CONFIG_FILE" ]; then
    echo "ERROR: Configuration file for '$CLUSTER_NAME' not found at $CONFIG_FILE." >&2
    exit 1
fi

# The first manager is always {cluster_name}-m1
MANAGER_NODE="${CLUSTER_NAME}-m1"

# Check if the VM is running
if ! multipass info "$MANAGER_NODE" >/dev/null 2>&1; then
    echo "ERROR: Manager node '$MANAGER_NODE' does not exist or is not running." >&2
    exit 1
fi

# --- Extraction ---
# We use sudo to read the config and pipe to cat to avoid any multipass terminal noise.
if ! multipass exec "$MANAGER_NODE" -- sudo cat /etc/kubernetes/admin.conf 2>/dev/null; then
    echo "ERROR: Failed to extract config from $MANAGER_NODE. Ensure Ansible setup has run successfully." >&2
    exit 1
fi
