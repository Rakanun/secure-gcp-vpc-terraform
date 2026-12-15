# Secure GCP VPC Infrastructure with Terraform

A beginner-friendly Cloud Engineer portfolio project that builds a secure Google Cloud network with Terraform.

## What this project builds

- Custom-mode VPC
- Management subnet
- Private workload subnet
- VPC Flow Logs on both subnets
- Internal-only workload VM (no external IPv4)
- Cloud Router + Cloud NAT for outbound internet access
- IAP-only SSH firewall rule
- OS Login
- Shielded VM security features
- Dedicated VM service account
- Least-privilege Logging and Monitoring IAM roles

## Architecture

```mermaid
flowchart LR
    Admin[Engineer] -->|SSH through IAP| IAP[Identity-Aware Proxy]
    IAP -->|TCP 22 only| VM[Private Workload VM]

    subgraph GCP[Google Cloud Project]
      subgraph VPC[Custom VPC: secure-vpc]
        MGMT[Management Subnet\n10.10.10.0/24]
        PRIV[Private Workload Subnet\n10.10.20.0/24]
        VM --> PRIV
        PRIV --> NAT[Cloud NAT]
        MGMT --> NAT
        NAT --> ROUTER[Cloud Router]
      end
      VM --> LOG[Cloud Logging]
      VM --> MON[Cloud Monitoring]
    end

    ROUTER --> Internet[Internet egress]
```

## Important GCP networking note

Unlike AWS terminology, a GCP subnet is not inherently "public" or "private". Whether a VM is directly reachable from the internet depends primarily on its external IP configuration and firewall rules. In this project, the workload VM has **no external IP**, so administrative SSH uses IAP instead.

## Prerequisites

1. A Google Cloud project with billing enabled.
2. Terraform 1.17.3 and Node.js 24 to reproduce CI. The infrastructure alone accepts Terraform 1.6+.
3. Google Cloud CLI installed.
4. The Service Usage API enabled and permissions to enable APIs and manage the required resources.

## Authenticate locally

```bash
gcloud auth login
gcloud auth application-default login
gcloud config set project YOUR_GCP_PROJECT_ID
```

Terraform's Google provider can use Application Default Credentials for local development.

## Configure the project

```bash
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars`:

```hcl
project_id = "YOUR_GCP_PROJECT_ID"
region     = "me-central2"
zone       = "me-central2-a"
```

If the selected region/zone is unavailable to your account or lab, replace it with an allowed region and zone.

## Validate without a Google Cloud account

From a clean checkout, run the same checks as the read-only GitHub Actions workflow.
Each test uses a mock provider. The final check also catches extra VPC firewall rules in the test plan.

```bash
set -o pipefail
terraform fmt -check -recursive -diff
terraform init -backend=false -input=false -lockfile=readonly
terraform validate
terraform test -verbose -json | node tests/check-firewalls.mjs
```

Review provider upgrades in their own change and commit the updated `.terraform.lock.hcl`.
The VM still uses a Debian image family. Record the resolved image or specify an approved image version before a reproducible production rebuild.

## Choose state storage before deploying

Local state is suitable for a disposable, single-operator lab. For team use, create a dedicated GCS
bucket separately with public access prevention, uniform bucket-level access, versioning and limited
access for deployment identities. Set a recovery window for older versions. Use separate state paths
and access boundaries per environment. Keep credentials in ADC.

For an existing lab, first pause all applies, back up state securely, and record `terraform state list`.
Migrate with the previous infrastructure code before changing networking. Confirm that the destination
is empty, copy `backend.tf.example` to `backend.tf`, and keep the backend declaration in the shared branch.
Use the same backend settings on every subsequent init.

```bash
terraform init -migrate-state -lockfile=readonly \
  -backend-config="bucket=${STATE_BUCKET:?set STATE_BUCKET}" \
  -backend-config="prefix=secure-vpc/${ENVIRONMENT:?set ENVIRONMENT}"
terraform state list
terraform plan -lock-timeout=5m
```

For a new deployment omit `-migrate-state`. For a migration compare the inventory and require a no-change
plan before resuming work. If state is missing or duplicated, stop and reconcile the authoritative copy
before any apply. [GCS backend and locking](https://developer.hashicorp.com/terraform/language/backend/gcs)

## Deploy

For the local lab, initialize as shown below. If using GCS, replace the first command with the backend
initialization above. Review the saved plan before running the separate apply command.

```bash
terraform init -lockfile=readonly
terraform validate
terraform plan -lock-timeout=5m -out=review.tfplan
terraform show review.tfplan
```

Applying a saved plan executes immediately. Protect the plan like state and discard it after use.

```bash
terraform apply -lock-timeout=5m review.tfplan
```

### Upgrading an existing deployment

1. Check effective firewall policies, existing tag dependencies, internal service flows and all ranges using the NAT gateway. Add only justified, targeted rules for required services. Update the test inventory when approving a rule.
2. Confirm that only intended instances use `secure-vm-sa`. Verify IAP access and retain an authorized control-plane recovery path. For a staged rollout, update the IAP rule first while retaining the VM tag, verify a new IAP session, then remove the old tag and broad allow. Review NAT changes separately.
3. The expected removal is `google_compute_firewall.allow_internal`. Stop on unexpected replacements of the VM, disk, network, subnets or NAT gateway. Existing sessions and clients on excluded ranges can lose connectivity. No resource address moves are required.
4. Recheck IAP, private ingress policy and NAT after each step. A second plan should be empty. If needed, restore the previous IAP tag and target together, or add just the affected NAT range or service rule through a reviewed plan. Keep the active backend. Avoid restoring blanket ingress or rolling back state to undo network changes.

## Verify

### 1. Check the VM has no external IP

```bash
gcloud compute instances describe private-workload-vm \
  --zone=me-central2-a \
  --format='get(networkInterfaces[0].networkIP,networkInterfaces[0].accessConfigs[0].natIP)'
```

The first value is the private IP. The external NAT IP field should be empty for the VM itself.

### 2. SSH through IAP

```bash
gcloud compute ssh private-workload-vm \
  --zone=me-central2-a \
  --tunnel-through-iap
```

Grant approved operators IAP tunnel access scoped to the VM and TCP 22, OS Login, the required Compute
read permissions and Service Account User on the attached account as needed. Verify that effective
firewall policy denies direct TCP 22 from both subnets. OS Login still controls guest authentication.
[IAP access requirements](https://docs.cloud.google.com/iap/docs/using-tcp-forwarding)

### 3. Test outbound access through Cloud NAT

From the administrative workstation, list allocated NAT addresses.

```bash
gcloud compute routers get-nat-ip-info secure-vpc-router --region=me-central2
```

From the VM, call an approved external HTTPS endpoint that returns the caller's IP address.
Use a non-Google destination without a proxy. Confirm the result matches an allocated NAT address.

```bash
curl -4fsS --connect-timeout 5 --max-time 15 "${IP_ECHO_URL:?set an approved HTTPS endpoint}"
```

NAT covers the two primary ranges. Additional ranges require explicit review. NAT does not restrict
outbound destinations. [Private Google Access](https://docs.cloud.google.com/nat/docs/nat-product-interactions)
can carry some Google service traffic without using NAT.

## Operational limits

This lab runs a single zonal VM. There is no application health check, autoscaler or cross-zone recovery.
Keep persistent application data off the disposable boot disk. Before serving traffic, define recovery
targets, test restore and measure CPU, memory and NAT port usage under expected load.

The service account grants permission to write telemetry. Install and verify a guest agent if guest
logs or memory metrics are required. Both subnets retain a 0.5 sample of aggregated flows by default.
Set `flow_sampling` between zero (exclusive) and one after measuring ingestion and confirming audit needs.
Review log bucket retention separately.

## Why each component exists

| Component | Purpose | Skill demonstrated |
|---|---|---|
| Custom VPC | Own network instead of default VPC | GCP networking |
| Regional subnets | Split address space by workload purpose | CIDR/subnetting |
| Firewall rules | Explicitly control ingress traffic | Cloud security |
| IAP SSH | Administrative access without public VM IP | Zero-trust-style access |
| Cloud NAT | Private VM outbound internet connectivity | Routing/NAT |
| Service Account | Machine identity for the workload | IAM |
| Least-privilege IAM | Only Logging/Monitoring write access | Security/IAM |
| VPC Flow Logs | Observe network flows | Logging/troubleshooting |
| OS Login | Identity-based SSH management | Access control |
| Shielded VM | Harden Compute Engine instance | VM security |
| Terraform | Reproducible infrastructure | IaC/automation |

## Folder structure

```text
.
├── versions.tf
├── provider.tf
├── variables.tf
├── apis.tf
├── networking.tf
├── firewall.tf
├── iam.tf
├── compute.tf
├── outputs.tf
├── terraform.tfvars.example
├── backend.tf.example
├── .terraform.lock.hcl
├── .github/workflows/terraform.yml
├── tests/
├── .gitignore
└── README.md
```

## Cleanup

To avoid ongoing charges:

```bash
terraform destroy
```

Review the destroy plan and confirm only when you are sure the resources are no longer needed.

## Next versions ان شاء الله

- v2: Dockerized FastAPI app
- v3: Artifact Registry + GitHub Actions CI/CD
- v4: GKE deployment
- v5: HTTPS load balancer, managed certificate, alerting, and dashboards
