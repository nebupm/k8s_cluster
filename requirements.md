# K8s Lab Cluster Requirements (Multipass + Ansible)

## 1. Goal

Provision production-like multi-node Kubernetes clusters using a modular, role-based Ansible framework. Support for independent, isolated cluster management through per-cluster configuration and inventory files.

## 2. Infrastructure State

- **Platform**: Canonical Multipass on macOS.
- **Topology**:
  - **Independent Clusters**: Each cluster has its own configuration file: `infra/config/k8config-<cluster_name>.json`.
  - **Cluster Naming**: Names **must not** contain dashes (`-`) to ensure reliable file mapping and environment isolation.
  - **Node Naming**: Automatically generated as `{cluster_name}-{role_prefix}{id}`.
    - `m` = Manager (e.g., `k8slab-m1`)
    - `w` = Worker (e.g., `k8slab-w1`)
- **Inventory**: Per-cluster inventory files generated as `ansible/inventory-<cluster_name>.ini`.
- **Connectivity**: SSH key `~/.ssh/mac_multipass_vms_id_ed25519` injected via cloud-init.

## 3. Core Objectives (Phase 1)

- **Framework**: 
  - Individual configuration files (`infra/config/k8config-<name>.json`) for environment isolation.
  - Bash script (`infra/manage_cluster.sh`) for lifecycle management, automated naming, and inventory generation. 
    - Supports `-c <cluster_name>` to target specific configurations.
    - Supports `-a <provision|start|stop|list>` for cluster and node operations (default: provision).
    - Supports `-i` flag for **Inventory-only mode** (skips VM provisioning).
    - Supports `-n <id>` and `-t <manager|worker>` for **Selective provisioning** of specific nodes.
  - Bash script (`infra/get_kubeconfig.sh`) to easily extract and stream a cluster's `admin.conf` to stdout.
  - Bash script (`infra/delete_nodes.sh`) for safe node removal, handling Kubernetes drain/delete and Multipass purge.
  - Modular Ansible structure agnostic of cluster names (uses group-based references).
- **Validation**: 
  - Scripts enforce the "no-dash" rule for cluster names.
  - Scripts validate that the specific configuration file exists and contains valid JSON before execution.

## 5. Architectural Deep Dive

### 5.1 Infrastructure Automation

- **Per-Cluster Configuration**: Transitioned from a monolithic config to individual files for scalability. This allows teams to manage different environments independently without risking conflicts in a shared file.
- **Dynamic Inventory**: The `manage_cluster.sh` script maps the cluster-specific configuration to a dedicated `ansible/inventory-<cluster_name>.ini`, ensuring that multiple environments can coexist and be managed independently using the same cluster-agnostic playbooks.

### 5.2 Management Framework

- **Dynamic Hostnames**: Ansible playbooks and roles use dynamic group references (e.g., `groups['k8s_manager'][0]`) instead of hardcoded hostnames, ensuring compatibility with any cluster-prefixed node name.

### 5.3 Scaling & Lifecycle

- **Scale Out**: Update the specific `infra/config/k8config-<cluster_name>.json` and run `manage_cluster.sh -c <cluster_name>`. Selective provisioning of a single new node is supported via the `-n` and `-t` flags.
- **Scale In**: Use `delete_nodes.sh -c <cluster_name> -n <m/w><id>` (e.g., `-n w3`). This script automates the cleanup of the K8s API, the VM, and the local configuration file.
ipt automates the cleanup of the K8s API, the VM, and the local configuration file.
