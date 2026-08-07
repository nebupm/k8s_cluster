# K8s Lab Cluster (Multipass + Ansible)

This project automates the deployment of high-availability Kubernetes clusters on macOS using Canonical Multipass and Ansible.

## 📂 Project Structure

- **`ansible/`**: Contains Ansible playbooks, roles, and dynamically generated inventory.
- **`infra/`**: Infrastructure automation.
  - `config/`: Cluster-specific JSON configurations.
  - `manage_cluster.sh`: Cluster lifecycle management (provision, start, stop, list) and inventory generation.
  - `get_kubeconfig.sh`: Helper to extract `admin.conf` from the cluster manager.
  - `delete_nodes.sh`: Safe node removal script.

## 🏗️ Architecture

### 1. Infrastructure Layer

- **Platform**: Canonical Multipass on macOS.
- **Independent Configs**: Clusters are managed via individual files (e.g., `infra/config/k8config-k8slab.json`). 
- **Naming Restriction**: Cluster names **must not** contain dashes (`-`).
- **Automated Naming**: VMs are named `{cluster_name}-{role_prefix}{id}` (e.g., `k8slab-m1`).

### 2. Management Layer

- **Framework**: Role-based Ansible playbooks, agnostic of cluster names.

---

## 🕒 Time Synchronization & Stability

Kubernetes relies heavily on precise time synchronization across all nodes. Without it, the cluster can experience critical failures, including:
- **Certificate Validation**: Kubelet and other components will fail to authenticate if system time falls outside the validity window of TLS certificates.
- **Repository Failures**: Package managers like `apt` will reject metadata (Release files) marked as "not valid yet" if the VM clock is behind the repository server.
- **Log Aggregation**: Timestamps from different nodes will be inconsistent, making debugging near impossible.
- **Distributed Scheduling**: Features like CronJobs and TTL controllers depend on a consistent view of time.

### 🔍 Diagnosis: The "Not Valid Yet" Error
During deployment, you may encounter an error such as:
`E: Release file for http://... is not valid yet (invalid for another 16h 23min 38s)`

This indicates the Multipass VM has drifted significantly behind the host machine's time (often due to the host sleeping or VM suspension).

### 🛠️ The Solution: Chrony Host-Sync
This project implements a robust time synchronization strategy using `chrony` within the `common` Ansible role:

1. **Host-as-Source**: Every VM is configured to use its default gateway (the Multipass host) as the preferred NTP server.
2. **Dynamic Detection**: The host IP is automatically discovered via `ansible_default_ipv4.gateway`.
3. **Immediate Correction**: The playbook uses `chronyc -a makestep` to force an immediate clock correction during setup, rather than waiting for gradual slewing.

To verify sync status:
```bash
ansible -i inventory-k8slab.ini all -m command -a "chronyc sources"
```

---

## 🚀 Deployment Instructions

### 1. Provision VMs

Create or update `infra/config/k8config-<cluster_name>.json`, then run:

```bash
cd infra
./manage_cluster.sh -c k8slab
```

### 2. Management Operations

Start or stop the cluster/nodes:

```bash
# Start cluster
./manage_cluster.sh -c k8slab -a start

# Stop cluster
./manage_cluster.sh -c k8slab -a stop

# List all clusters
./manage_cluster.sh -a list

# Start specific node
./manage_cluster.sh -c k8slab -a start -n 1 -t manager
```

### 3. Configure Kubernetes

Run the Ansible playbook using the generated inventory:

```bash
cd ansible
ansible-playbook -i inventory-k8slab.ini site.yml
```

---

## 🔑 Cluster Access & Management

### 1. Extract Kubeconfig

After setup, use the helper script to retrieve the cluster's configuration:

```bash
# Usage: ./infra/get_kubeconfig.sh -c <cluster_name>
./infra/get_kubeconfig.sh -c k8slab > k8slab.kubeconfig
```

### 2. Usage Options

#### Option A: Isolated (Recommended)

Use the `KUBECONFIG` variable to target the cluster without modifying your main config:

```bash
# For a single command
KUBECONFIG=./k8slab.kubeconfig kubectl get nodes

# For the current terminal session
export KUBECONFIG=$(pwd)/k8slab.kubeconfig
```

#### Option B: Centralized (Context Merging)

Merge the config into your default `~/.kube/config`:

```bash
# Backup existing config
cp ~/.kube/config ~/.kube/config.bak

# Merge and switch
KUBECONFIG=~/.kube/config:./k8slab.kubeconfig kubectl config view --flatten > ~/.kube/config_new
mv ~/.kube/config_new ~/.kube/config
kubectl config use-context kubernetes-admin@kubernetes
```

#### Option C: Automatic (direnv)

If you use [direnv](https://direnv.net/), you can automate the setting of `KUBECONFIG` whenever you enter the project directory.

1. Create an `.envrc` file in your project root (or a cluster-specific subdirectory):

   ```bash
   echo "export KUBECONFIG=\$PWD/k8slab.kubeconfig" > .envrc
   ```

2. Allow the environment:

   ```bash
   direnv allow
   ```

Now, every time you `cd` into this directory, your terminal will automatically use the correct cluster configuration.

---

## 🔍 Verifying the Cluster

Ensure the cluster is healthy with these commands:

### 1. Check Node Status

```bash
KUBECONFIG=./k8slab.kubeconfig kubectl get nodes -o wide
```

### 2. Check System Pods

```bash
KUBECONFIG=./k8slab.kubeconfig kubectl get pods -n kube-system
```

### 3. Verify Component Status

```bash
KUBECONFIG=./k8slab.kubeconfig kubectl get componentstatuses
```

## Managing multiple Clusters

If you have multiple clusters to manage then you will have multiple kubeconfig files.
you can export all these as part of the KUBECONFIG command and then manage each cluster based on the active context.

When you export multiple files in KUBECONFIG, kubectl merges them in memory. You can manage them using these commands:

### View Available Contexts

See all contexts from both files and identify which one is currently active (marked with *): 

`kubectl config get-contexts`

### Switch Between Clusters
  
To change your active cluster for all subsequent commands:

   `kubectl config use-context k8slab        # Switch to lab cluster`

   `kubectl config use-context k8sargocd    # Switch to management cluster`

### Targeted Commands (Without Switching)

If you want to run a one-off command against a specific cluster without changing your global "active" context:

   `kubectl --context=k8slab get pods`

   `kubectl --context=k8sargocd get pods`

### Check Current Context

  To confirm which cluster you are currently targeting: `kubectl config current-context`

### Pro Tip: Using kubectx

If you do this frequently, then use kubectx. It turns context switching into a simple one-word command:
   `brew install kubectx`

   `kubectx k8slab    # Instantly switches context`

---

## 📊 Kubernetes Dashboard

### 1. Deploy

```bash
KUBECONFIG=./k8slab.kubeconfig kubectl apply -f https://raw.githubusercontent.com/kubernetes/dashboard/v2.7.0/aio/deploy/recommended.yaml
```

### 2. Create Admin User

By default, the dashboard is locked down. You need to create a service account with `cluster-admin` privileges to manage the cluster.

1. Apply the provided admin user configuration:

   ```bash
   KUBECONFIG=./k8slab.kubeconfig kubectl apply -f infra/dashboard-admin.yaml
   ```

2. This file creates:
   - A **ServiceAccount** named `admin-user` in the `kubernetes-dashboard` namespace.
   - A **ClusterRoleBinding** that attaches the `cluster-admin` role to this user.

### 3. Generate Access Token

After creating the user, generate a bearer token to log into the web UI:

   ```bash
   KUBECONFIG=./k8slab.kubeconfig kubectl -n kubernetes-dashboard create token admin-user
   ```

   *Copy the long character string returned; you will paste this into the Dashboard login screen.*

### 4. Access UI

Start the proxy and open the URL:

```bash
KUBECONFIG=./k8slab.kubeconfig kubectl proxy
```

**URL:** [http://localhost:8001/api/v1/namespaces/kubernetes-dashboard/services/https:kubernetes-dashboard:/proxy/](http://localhost:8001/api/v1/namespaces/kubernetes-dashboard/services/https:kubernetes-dashboard:/proxy/)

---

## 📈 Scaling & Lifecycle

### Adding a Node

1. Update `infra/config/k8config-<cluster_name>.json`.
2. Provision the specific node: `./infra/manage_cluster.sh -c k8slab -t worker -n 3`
3. Re-run Ansible: `cd ansible && ansible-playbook -i inventory-k8slab.ini site.yml`

### Node Removal

```bash
# Usage: ./infra/delete_nodes.sh -c <cluster_name> [-n <node_id>]
./infra/delete_nodes.sh -c k8slab -n w3
```

---

## 🐙 Argo CD Installation (k8sargocd Cluster)

Follow these steps to install and access Argo CD on your dedicated management cluster.

### 1. Preparation

Ensure you have the kubeconfig for the `k8sargocd` cluster:

```bash
./infra/get_kubeconfig.sh -c k8sargocd > k8sargocd.kubeconfig
export KUBECONFIG=$(pwd)/k8sargocd.kubeconfig
```

### 2. Install Argo CD

Create the namespace and apply the official manifests using `--server-side` to handle large CRDs:

```bash
kubectl create namespace argocd
kubectl apply --server-side -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
```

### 3. Verify Installation

Wait for the pods to be in `Running` state:

```bash
kubectl get pods -n argocd
```

### 4. Access the UI

By default, the API server is not exposed externally. Use a port forward to access it locally:

```bash
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

**URL:** [https://localhost:8080](https://localhost:8080)

### 5. Login Credentials

The default username is `admin`. Retrieve the initial password using:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d; echo
```

### 6. (Optional) Install Argo CD CLI

If you haven't installed the CLI, you can do so via Homebrew:

```bash
brew install argocd
```

Login via CLI:

```bash
argocd login localhost:8080 --username admin --password <retrieved_password> --insecure
```

---

## ⚙️ Argo CD Configuration (Post-Install)

### 1. Connect `k8slab` to Argo CD

Since Argo CD is on one cluster (`k8sargocd`) and managing another (`k8slab`), we must "add" the destination cluster to Argo CD.

**Rename all fields in kubeconfigs to avoid collisions:**

```bash
# For k8sargocd
sed -i '' 's/name: kubernetes/name: k8sargocd/g' k8sargocd.kubeconfig
sed -i '' 's/cluster: kubernetes/cluster: k8sargocd/g' k8sargocd.kubeconfig
sed -i '' 's/name: kubernetes-admin/name: k8sargocd-admin/g' k8sargocd.kubeconfig
sed -i '' 's/user: kubernetes-admin/user: k8sargocd-admin/g' k8sargocd.kubeconfig

# For k8slab
sed -i '' 's/name: kubernetes/name: k8slab/g' k8slab.kubeconfig
sed -i '' 's/cluster: kubernetes/cluster: k8slab/g' k8slab.kubeconfig
sed -i '' 's/name: kubernetes-admin/name: k8slab-admin/g' k8slab.kubeconfig
sed -i '' 's/user: kubernetes-admin/user: k8slab-admin/g' k8slab.kubeconfig
```

**Add the cluster via CLI:**

```bash
# Merge contexts temporarily
export KUBECONFIG=$(pwd)/k8sargocd.kubeconfig:$(pwd)/k8slab.kubeconfig

# Add the k8slab cluster to Argo CD
argocd cluster add k8slab
```

### 2. Connect GitHub Repository

To deploy applications, Argo CD needs access to your source code repository.

**Using HTTPS (Personal Access Token):**

1. Generate a [GitHub PAT (classic)](https://github.com/settings/tokens) with `repo` scope.
2. Add the repo:

```bash
argocd repo add https://github.com/your-username/k8s_cluster --username your-username --password <TOKEN>
```

> In Argo CD, there is a distinct difference between registering a repository and referencing it in an application:

  1. Repository Configuration (The "How") : When you run argocd repo add, you are registering the repository in Argo CD's global settings.
     1. Purpose: It stores credentials (SSH keys or PATs) and connection metadata.
     2. Why it's needed: If your repository is private, Argo CD needs these credentials to clone the code. Without this global configuration, Argo CD wouldn't know how to "log in" to GitHub to see your manifests.
     3. Scope: One entry per repository.
  2. Application Source (The "What"): The repoURL inside your Application manifest (e.g., mdviewer-app-multipass.yaml) is a reference.
     1. Purpose: It tells Argo CD exactly which source of truth to use for this specific application.
     2. Why it's needed: An Argo CD instance can manage hundreds of apps across different repositories. Each app must explicitly state its repoURL, path, and targetRevision (branch/tag).
     3. Scope: Defined per Application.

> Summary

- The Repo Setting is like adding a contact to your phone with their credentials/address.
- The Application Source is like actually dialing that contact to start a conversation.

> Note: If your GitHub repository is public, you don't actually have to run argocd repo add. You can simply point the Application to the URL, and Argo CD will pull it anonymously. However, for private repos, the repo add step is mandatory so that the Application reference has a valid credential to use.

**Using the Web UI:**

1. Navigate to **Settings** > **Repositories**.
2. Click **Connect Repo** > **Via HTTPS**.
3. Provide the Repository URL, your GitHub username, and the PAT as the password.

### 3. Opening the Dashboard (Detailed Steps)

1. **Start Port-Forward:**

   ```bash
   export KUBECONFIG=$(pwd)/k8sargocd.kubeconfig
   kubectl port-forward svc/argocd-server -n argocd 8080:443
   ```

   *Note: Keep this terminal window open to maintain the connection.*
2. **Access via Browser:**
   Go to [https://localhost:8080](https://localhost:8080).
3. **Handle Security Warning:**
   The dashboard uses a self-signed certificate. In Chrome/Edge/Safari, click **Advanced** and then **Proceed to localhost (unsafe)**.
4. **Login:**
   - **Username:** `admin`
   - **Password:** (The password retrieved earlier via `kubectl -n argocd get secret argocd-initial-admin-secret...`)

### 4. Deploy Sample Application (mdviewer)

Deploy the `mdviewer` app to the `k8slab` cluster using the provided Argo CD manifest:

1. **Apply the Application Manifest:**

   ```bash
   KUBECONFIG=k8sargocd.kubeconfig kubectl apply -f k8s_app/mdviewer/argocd_config/mdviewer-app-multipass.yaml
   ```

2. **Sync the Application:**

   ```bash
   argocd app sync mdviewer-app-multipass
   ```

3. **Access the App:**
   The application is exposed via NodePort 30080 on the worker nodes.

   ```bash
   # Get worker IP
   ./infra/manage_cluster.sh -c k8slab -a list
   # Access via browser or curl
   curl -I http://<worker_ip>:30080
   ```

---
*For detailed specifications, see [requirements.md](requirements.md).*
