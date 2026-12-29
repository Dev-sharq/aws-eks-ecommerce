# S-Mart · GitHub Actions CI/CD on Amazon EKS

[![Verify](https://github.com/Dev-sharq/aws-eks-ecommerce/actions/workflows/verify.yml/badge.svg?branch=main)](https://github.com/Dev-sharq/aws-eks-ecommerce/actions/workflows/verify.yml) · [Release workflow](.github/workflows/release.yml) · [AWS architecture](#aws-infrastructure) · [Operator guide](docs/operations.md)

S-Mart runs a containerized storefront on two private EKS workers behind an Application Load Balancer. This repository defines the AWS stacks, Kubernetes resources and GitHub Actions pipeline from commit checks to a digest-pinned rollout.

**Delivery status.** CI runs on each push and pull request. Live CD is disabled. The AWS lab was deployed manually through a private Session Manager tunnel. The release workflow has not deployed to that account.

## GitHub Actions pipeline

[![Verify runs parallel infrastructure and container checks. Manual Release gates ECR publishing, production review and a private EKS rollout.](docs/pipeline.png)](docs/pipeline.png)

[Vector pipeline diagram](docs/pipeline.svg) · [Passing CI run](https://github.com/Dev-sharq/aws-eks-ecommerce/actions/runs/52593702779) · [Verify YAML](.github/workflows/verify.yml) · [Release YAML](.github/workflows/release.yml)

### Continuous integration

| Parallel job | Checks and failure conditions |
| --- | --- |
| **validate** | Lint every CloudFormation template for us-east-1. Strictly validate Kubernetes 1.36 manifests with kubeconform. Run actionlint and parse every Bash script with bash -n. |
| **image** | Build Linux amd64. Run the offline [unit tests](tests/store_test.py) and start Gunicorn as UID 10001 with a read-only root, no external network, dropped capabilities and a 16 MiB temporary filesystem. Check the storefront, health endpoint and six-product catalog. [Test script](scripts/check-image.sh) |

Both jobs use GitHub-hosted runners and read-only repository permissions. Neither job authenticates to AWS. Push and PR runs end here. A release calls both jobs again on the selected commit.

### Successful CI run

[Verify #6](https://github.com/Dev-sharq/aws-eks-ecommerce/actions/runs/52594026499) passed on commit [7c6c3dd](https://github.com/Dev-sharq/aws-eks-ecommerce/commit/7c6c3dd6cae38884e20c84bdf6a5dc3bca07b7c6). The infrastructure checks took 34 seconds and the image checks took 18 seconds. This push ran CI only.

[![GitHub Actions Verify run 6 showing successful validate and image jobs](docs/evidence/github-actions.jpg)](https://github.com/Dev-sharq/aws-eks-ecommerce/actions/runs/52594026499)

### Controlled delivery

| Stage | Execution and evidence |
| --- | --- |
| **1 · Gate** | Dispatch Release from main with confirmation `RELEASE`. The gate requires `RELEASE_ENABLED=true`, a 12-digit account ID and distinct publisher and deployer role ARNs. Only one production release runs at a time. |
| **2 · Verify** | The reusable Verify workflow must pass before the publish job can start. |
| **3 · Publish** | Rebuild and test the exact release image. Exchange GitHub OIDC for the main-branch publisher role. Push to `commerce/store` using a commit, run ID and attempt tag. Wait for a complete ECR scan with zero critical findings. Pass the digest to Deploy. [Publish script](scripts/publish.sh) |
| **4 · Approve** | The production environment must enforce independent review. An operator checks the commit and digest, then [starts a single-job EC2 runner](scripts/start-runner.sh) after GitHub records approval. Its unique registration is delivered through an SSM SecureString. |
| **5 · Deploy** | The private runner assumes the production role via OIDC. An EKS access entry maps it to the [commerce release role](k8s/release-access.yaml). Apply the image by digest, wait up to six minutes and check the Deployment image, observed generation and two updated, ready, available replicas. [Deploy script](scripts/deploy.sh) |
| **6 · Operator handoff** | [Refresh the ALB targets](scripts/prepare-browser.sh) after pod IP changes. Review and execute the change set, verify both targets and test the browser URL. [Remove the runner and parameter](scripts/remove-runner.sh) even on failure. |

**Activation prerequisites.** Protect main, require both CI checks and configure production reviewers before connecting AWS. Provision the scoped [OIDC roles](infra/github.yaml), install Kubernetes RBAC and configure the [repository variables](docs/operations.md#4-protect-github-before-enabling-releases). The workflow does not provision AWS infrastructure or update static ALB targets automatically.

## AWS infrastructure

[![S-Mart ALB routing to private EKS pods in two zones, with DynamoDB writes through Pod Identity](docs/architecture.png)](docs/architecture.png)

[Vector diagram](docs/architecture.svg) · [Deployment and recovery guide](docs/operations.md)

- **Browser path.** The internet-facing ALB accepts HTTP on port 80 from one trusted /32. It checks /health and forwards directly to pod IPs on port 8080. The internal ClusterIP Service maps 80 to 8080 independently.
- **Pod changes.** Targets are static. Refresh them after a rollout or replacement using [the change-set helper](scripts/prepare-browser.sh). A production deployment would need automatic target reconciliation, TLS and authentication.
- **Network.** Each zone has a public subnet with a NAT gateway and a private subnet with a managed worker. The Kubernetes API stays private. Control plane logs go to CloudWatch for 14 days.
- **Order storage.** The store role grants only DynamoDB PutItem on the orders table. Conditional writes protect existing keys and point-in-time recovery is enabled.

| Layer | Files |
| --- | --- |
| Browser access and target refresh | [ALB](infra/browser.yaml) · [Change set](scripts/prepare-browser.sh) |
| Manual lab access | [Operator role](infra/operator.yaml) · [Temporary build host](infra/build-host.yaml) |
| Subnets, routes, NAT and security groups | [Network](infra/network.yaml) |
| Control plane, workers, Pod Identity agent and logs | [Cluster](infra/cluster.yaml) |
| ECR, DynamoDB and workload IAM | [Services](infra/services.yaml) |
| GitHub trust, EKS access and job isolation | [OIDC](infra/github.yaml) · [Runner](infra/runner.yaml) |
| Namespace, Service, disruption budget and RBAC | [Platform](k8s/platform.yaml) · [Release access](k8s/release-access.yaml) |
| Replicas, probes, resource limits and image substitution | [Deployment](k8s/store.yaml) |

## Deployment evidence

### AWS infrastructure checks

These screenshots show a local report of AWS CLI results queried on 29 December 2026 at 19:21 UTC. Account identifiers, network addresses and resource ARNs were excluded and node group suffixes were redacted. Select a screenshot to read the full table.

| Amazon EKS | Worker nodes |
| --- | --- |
| [![EKS 1.36 active with private API and active Pod Identity agent](docs/evidence/eks-cluster.jpg)](docs/evidence/eks-cluster.jpg) | [![Two running c7i-flex.large workers in different zones and two active node groups with zero health issues](docs/evidence/workers.jpg)](docs/evidence/workers.jpg) |
| Private API enabled, public API disabled. | One worker in each of us-east-1a and us-east-1b. |

| Amazon ECR | ALB target health |
| --- | --- |
| [![Immutable commerce/store repository and completed scan of the deployed Alpine image](docs/evidence/ecr.jpg)](docs/evidence/ecr.jpg) | [![Both port 8080 IP targets healthy across two zones](docs/evidence/alb-health.jpg)](docs/evidence/alb-health.jpg) |
| The deployed image had zero findings at scan time. | Both targets passed the HTTP `/health` check on port 8080. |

### Storefront

| Live storefront | Browser cart |
| --- | --- |
| [![Catalog served by the two-zone ALB](docs/storefront.jpg)](docs/storefront.jpg) | [![S-Mart cart on the deployed application](docs/cart.jpg)](docs/cart.jpg) |

These screenshots came from the IP-restricted lab endpoint. The exercise used synthetic data and a temporary URL.

## What changed during deployment

1. The account rejected t3.large. Both live Auto Scaling groups were temporarily overridden to c7i-flex.large. The cluster template now defaults to the working size for fresh stacks. Review replacement effects before updating existing groups.
2. Critical scan findings blocked the initial images. The deployed build uses Python 3.12 Alpine with updated packages. Its digest was `sha256:8afa24ee53789bf505a41448ceb60939c2c78381bc178ffa184003afb8f4420d`. Rebuilds may differ, so scan each new image.
3. Gunicorn could not start with a read-only root filesystem. A 16 MiB memory-backed /tmp volume lets it create temporary files while retaining the read-only root and non-root user.

## Before provisioning

Read the [operator guide](docs/operations.md) for prerequisites, stack order, release controls, troubleshooting and teardown. The ALB, public IPv4 addresses, EKS, two NAT gateways, EC2 workers, storage and logs incur charges. Use an isolated AWS account and review change sets before execution.

Diagram assets use the [AWS Architecture Icons](https://aws.amazon.com/architecture/icons/) and [Kubernetes resource icons](https://github.com/kubernetes/community/tree/main/icons).
