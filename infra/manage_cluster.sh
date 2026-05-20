#!/bin/bash
set -e
set -o pipefail

# --- Resolve Project Root ---
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# --- Define Absolute Paths ---
SSH_PUB_KEY_PATH="$HOME/.ssh/mac_multipass_vms_id_ed25519.pub"
CLOUD_INIT_FILE="$PROJECT_ROOT/infra/cloud-init.yaml"

VM_LAUNCHED=false

# --- Functions ---
show_help() {
    echo "Usage: $0 [-c <cluster_name>] [-a <action>] [-i] [-n <node_id> -t <manager|worker>] [-h]"
    echo ""
    echo "Options:"
    echo "  -c <name>      Name of the cluster (must match infra/config/k8config-<name>.json)."
    echo "  -a <action>    Action to perform: 'provision' (default), 'start', 'stop', 'list'."
    echo "  -i             Inventory-only mode. Refresh ansible/inventory-<name>.ini without launching VMs."
    echo "  -n <id>        Target a specific node ID (requires -t)."
    echo "  -t <role>      Target role ('manager' or 'worker')."
    echo "  -h, --help     Show this help message and exit."
    echo ""
    echo "Example:"
    echo "  $0 -c k8slab                 # Provision full cluster"
    echo "  $0 -c k8slab -a stop         # Stop full cluster"
    echo "  $0 -a list                   # List all clusters and their status"
    echo "  $0 -c k8slab -a list         # Detailed node status for 'k8slab'"
}

command_exists() {
    command -v "$1" >/dev/null 2>&1
}

check_jq() {
    if ! command_exists jq; then
        echo "ERROR: jq is required but not installed." >&2
        exit 1
    fi
}

launch_vm() {
    local name=$1
    local cpu=$2
    local ram=$3
    local disk=$4
    
    if multipass info "$name" >/dev/null 2>&1; then
        echo "VM $name already exists, skipping launch."
    else
        echo "Launching $name ($cpu CPU, $ram RAM, $disk Disk)..."
        if multipass launch --name "$name" --cpus "$cpu" --memory "$ram" --disk "$disk" --cloud-init "$CLOUD_INIT_FILE"; then
            VM_LAUNCHED=true
        else
            echo "ERROR: Failed to launch VM $name." >&2
            exit 1
        fi
    fi
}

manage_vm_state() {
    local name=$1
    local action=$2
    
    if ! multipass info "$name" >/dev/null 2>&1; then
        echo "VM $name does not exist, skipping $action."
        return
    fi
    
    echo "Performing action '$action' on $name..."
    multipass "$action" "$name"
}

get_ip() {
    local vm_name="$1"
    multipass info "$vm_name" --format json | jq -r --arg vm "$vm_name" '.info[$vm].ipv4[0]'
}

list_clusters() {
    local target_cluster=$1
    local mp_json
    mp_json=$(multipass list --format json)
    
    printf "%-15s %-15s %-10s %-15s\n" "CLUSTER" "NODE" "STATE" "IP"
    echo "------------------------------------------------------------"

    for config in "$SCRIPT_DIR"/config/k8config-*.json; do
        [ -e "$config" ] || continue
        local cname=$(basename "$config" | sed 's/k8config-//; s/.json//')
        
        if [ -n "$target_cluster" ] && [ "$target_cluster" != "$cname" ]; then
            continue
        fi

        # Process Managers
        local managers=$(jq -r '.manager | keys[]' "$config")
        for id in $managers; do
            local full_name="${cname}-m${id}"
            local state=$(echo "$mp_json" | jq -r --arg name "$full_name" '.list[] | select(.name == $name) | .state' || echo "Not Found")
            [ -z "$state" ] && state="Not Found"
            local ip=$(echo "$mp_json" | jq -r --arg name "$full_name" '.list[] | select(.name == $name) | .ipv4[0]' || echo "-")
            [ "$ip" == "null" ] && ip="-"
            printf "%-15s %-15s %-10s %-15s\n" "$cname" "m${id}" "$state" "$ip"
        done

        # Process Workers
        local workers=$(jq -r '.worker | keys[]' "$config")
        for id in $workers; do
            local full_name="${cname}-w${id}"
            local state=$(echo "$mp_json" | jq -r --arg name "$full_name" '.list[] | select(.name == $name) | .state' || echo "Not Found")
            [ -z "$state" ] && state="Not Found"
            local ip=$(echo "$mp_json" | jq -r --arg name "$full_name" '.list[] | select(.name == $name) | .ipv4[0]' || echo "-")
            [ "$ip" == "null" ] && ip="-"
            printf "%-15s %-15s %-10s %-15s\n" "$cname" "w${id}" "$state" "$ip"
        done
        
        if [ -z "$target_cluster" ]; then
            echo "------------------------------------------------------------"
        fi
    done
}

# --- Argument Parsing ---
CLUSTER_NAME=""
ACTION="provision"
UPDATE_INVENTORY_ONLY=false
TARGET_NODE_ID=""
TARGET_ROLE=""

# Show help if no arguments provided
if [ $# -eq 0 ]; then
    show_help
    exit 0
fi

# Handle --help before getopts
for arg in "$@"; do
  if [ "$arg" == "--help" ]; then
    show_help
    exit 0
  fi
done

while getopts "c:a:in:t:h" opt; do
  case $opt in
    c) CLUSTER_NAME="$OPTARG" ;;
    a) ACTION="$OPTARG" ;;
    i) UPDATE_INVENTORY_ONLY=true ;;
    n) TARGET_NODE_ID="$OPTARG" ;;
    t) TARGET_ROLE="$OPTARG" ;;
    h) show_help; exit 0 ;;
    *) show_help; exit 1 ;;
  esac
done

# --- Pre-checks ---
check_jq

if [ "$ACTION" != "list" ]; then
    if [ -z "$CLUSTER_NAME" ]; then
        echo "ERROR: Cluster name must be provided via -c for action '$ACTION'." >&2
        exit 1
    fi

    if [[ "$CLUSTER_NAME" == *"-"* ]]; then
        echo "ERROR: Cluster name cannot contain dashes (-) to maintain config/k8config-<name> convention." >&2
        exit 1
    fi

    if [[ ! "$ACTION" =~ ^(provision|start|stop)$ ]]; then
        echo "ERROR: Action must be 'provision', 'start', 'stop', or 'list'." >&2
        exit 1
    fi

    INFRA_CONFIG="$PROJECT_ROOT/infra/config/k8config-${CLUSTER_NAME}.json"
    INVENTORY_FILE="$PROJECT_ROOT/ansible/inventory-${CLUSTER_NAME}.ini"

    if [ ! -f "$INFRA_CONFIG" ]; then
        echo "ERROR: Configuration file not found at $INFRA_CONFIG." >&2
        exit 1
    fi

    if ! jq . "$INFRA_CONFIG" >/dev/null 2>&1; then
        echo "ERROR: Configuration file $INFRA_CONFIG is not a valid JSON." >&2
        exit 1
    fi

    if [ -n "$TARGET_NODE_ID" ] || [ -n "$TARGET_ROLE" ]; then
        if [ -z "$TARGET_NODE_ID" ] || [ -z "$TARGET_ROLE" ]; then
            echo "ERROR: Both -n <node_id> and -t <manager|worker> must be provided for targeted operations." >&2
            exit 1
        fi
        if [[ ! "$TARGET_ROLE" =~ ^(manager|worker)$ ]]; then
            echo "ERROR: -t (role) must be either 'manager' or 'worker'." >&2
            exit 1
        fi
    fi
fi

# --- Execute Action ---
if [ "$ACTION" == "list" ]; then
    list_clusters "$CLUSTER_NAME"
    exit 0
fi

echo "Action: $ACTION | Cluster: $CLUSTER_NAME"

if [ "$ACTION" == "provision" ]; then
    if [ ! -f "$SSH_PUB_KEY_PATH" ]; then
        echo "ERROR: SSH Public Key not found at $SSH_PUB_KEY_PATH." >&2
        exit 1
    fi
    SSH_PUB_KEY=$(cat "$SSH_PUB_KEY_PATH")

    if [ "$UPDATE_INVENTORY_ONLY" = false ]; then
        cat <<EOF > "$CLOUD_INIT_FILE"
users:
  - name: ubuntu
    sudo: ALL=(ALL) NOPASSWD:ALL
    ssh_authorized_keys:
      - $SSH_PUB_KEY
EOF

        # Process Managers
        if [ -z "$TARGET_ROLE" ] || [ "$TARGET_ROLE" == "manager" ]; then
            MANAGERS_TO_LAUNCH=$(jq -r '.manager | keys[]' "$INFRA_CONFIG")
            for name in $MANAGERS_TO_LAUNCH; do
                if [ -z "$TARGET_NODE_ID" ] || [ "$TARGET_NODE_ID" == "$name" ]; then
                    cpu=$(jq -r --arg name "$name" '.manager[$name].cpu' "$INFRA_CONFIG")
                    ram=$(jq -r --arg name "$name" '.manager[$name].memory' "$INFRA_CONFIG")
                    disk=$(jq -r --arg name "$name" '.manager[$name].disk' "$INFRA_CONFIG")
                    full_name="${CLUSTER_NAME}-m${name}"
                    launch_vm "$full_name" "$cpu" "$ram" "$disk"
                fi
            done
        fi

        # Process Workers
        if [ -z "$TARGET_ROLE" ] || [ "$TARGET_ROLE" == "worker" ]; then
            WORKERS_TO_LAUNCH=$(jq -r '.worker | keys[]' "$INFRA_CONFIG")
            for name in $WORKERS_TO_LAUNCH; do
                if [ -z "$TARGET_NODE_ID" ] || [ "$TARGET_NODE_ID" == "$name" ]; then
                    cpu=$(jq -r --arg name "$name" '.worker[$name].cpu' "$INFRA_CONFIG")
                    ram=$(jq -r --arg name "$name" '.worker[$name].memory' "$INFRA_CONFIG")
                    disk=$(jq -r --arg name "$name" '.worker[$name].disk' "$INFRA_CONFIG")
                    full_name="${CLUSTER_NAME}-w${name}"
                    launch_vm "$full_name" "$cpu" "$ram" "$disk"
                fi
            done
        fi
        rm -f "$CLOUD_INIT_FILE"
    else
        echo "Inventory-only mode enabled. Skipping VM provisioning."
    fi
elif [ "$ACTION" == "start" ] || [ "$ACTION" == "stop" ]; then
    # Process Managers
    if [ -z "$TARGET_ROLE" ] || [ "$TARGET_ROLE" == "manager" ]; then
        MANAGERS_TO_ACT=$(jq -r '.manager | keys[]' "$INFRA_CONFIG")
        for name in $MANAGERS_TO_ACT; do
            if [ -z "$TARGET_NODE_ID" ] || [ "$TARGET_NODE_ID" == "$name" ]; then
                full_name="${CLUSTER_NAME}-m${name}"
                manage_vm_state "$full_name" "$ACTION"
            fi
        done
    fi

    # Process Workers
    if [ -z "$TARGET_ROLE" ] || [ "$TARGET_ROLE" == "worker" ]; then
        WORKERS_TO_ACT=$(jq -r '.worker | keys[]' "$INFRA_CONFIG")
        for name in $WORKERS_TO_ACT; do
            if [ -z "$TARGET_NODE_ID" ] || [ "$TARGET_NODE_ID" == "$name" ]; then
                full_name="${CLUSTER_NAME}-w${name}"
                manage_vm_state "$full_name" "$ACTION"
            fi
        done
    fi
fi

# Update inventory.ini (only if not stopping, or if specifically requested)
if [ "$ACTION" != "stop" ] || [ "$UPDATE_INVENTORY_ONLY" = true ]; then
    echo "Updating $INVENTORY_FILE..."

    MANAGERS=$(jq -r '.manager | keys[]' "$INFRA_CONFIG")
    WORKERS=$(jq -r '.worker | keys[]' "$INFRA_CONFIG")

    cat <<EOF > "$INVENTORY_FILE"
[k8s_manager]
EOF

    for name in $MANAGERS; do
        full_name="${CLUSTER_NAME}-m${name}"
        ip=$(get_ip "$full_name")
        echo "$full_name ansible_host=$ip" >> "$INVENTORY_FILE"
    done

    echo "" >> "$INVENTORY_FILE"
    echo "[k8s_worker]" >> "$INVENTORY_FILE"

    for name in $WORKERS; do
        full_name="${CLUSTER_NAME}-w${name}"
        ip=$(get_ip "$full_name")
        echo "$full_name ansible_host=$ip" >> "$INVENTORY_FILE"
    done

    cat <<EOF >> "$INVENTORY_FILE"

# Parent group containing both worker + control plane groups
[k8s_cluster:children]
k8s_manager
k8s_worker

# Shared variables for all nodes in the cluster
[k8s_cluster:vars]
ansible_user=ubuntu
ansible_ssh_private_key_file=~/.ssh/mac_multipass_vms_id_ed25519
ansible_ssh_common_args='-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null'
cluster_name='$CLUSTER_NAME'
EOF
fi

echo "$ACTION complete!"

if [ "$VM_LAUNCHED" = true ]; then
    echo "NEW_VM_LAUNCHED"
fi
