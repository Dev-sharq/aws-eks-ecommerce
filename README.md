# S-Mart on Amazon EKS

[![Verify](https://github.com/Dev-sharq/aws-eks-ecommerce/actions/workflows/verify.yml/badge.svg?branch=main)](https://github.com/Dev-sharq/aws-eks-ecommerce/actions/workflows/verify.yml)

S-Mart is a six-product marketplace deployed across two AWS Availability Zones. A browser request passes through an Application Load Balancer to a private Kubernetes pod. At checkout, Flask calculates the total from its catalog and saves the synthetic order in DynamoDB using EKS Pod Identity.

[Architecture](#architecture) · [Deployment evidence](#deployment-evidence) · [Reproduce the lab](docs/operations.md) · [Application source](app/)

![S-Mart running behind the AWS load balancer with a stoneware mug and canvas tote in the cart](docs/cart.jpg)

*Captured through the lab ALB in us-east-1. Browser access was limited to one IPv4 address for a temporary exercise. No payments or shipping are involved.*

## Deployment evidence

| Check | Observed during the 29 December 2026 UTC lab |
| --- | --- |
| Cluster | EKS 1.36, private API, two Ready c7i-flex.large workers across us-east-1a and us-east-1b |
| Workload | Two available replicas, one per worker after rebalancing. Both Pod Identity agents were ready. |
| Browser | Both ALB targets healthy. The storefront returned HTTP 200, health returned OK and the catalog returned six products. |
| Checkout | The internal Service accepted a mug and tote. A consistent DynamoDB read returned 3,700 cents in USD, including after replacing one pod. |
| Image | Three offline tests passed. ECR basic scanning reported no findings for the deployed Alpine image at scan time. |

[View the empty storefront capture](docs/storefront.jpg) · [Open the full cart screenshot](docs/cart.jpg)

The browser screenshots show the deployed UI. The database check used a separate synthetic API request. No permanent public demo is maintained.

## Architecture

[![S-Mart ALB routing to private EKS pods in two zones, with DynamoDB writes through Pod Identity](docs/architecture.png)](docs/architecture.png)

[Vector diagram](docs/architecture.svg) · [Deployment and recovery guide](docs/operations.md)

- **Browser path.** The optional internet-facing ALB accepts HTTP on port 80 from one trusted /32. It checks /health and forwards directly to pod IPs on port 8080. The internal ClusterIP Service maps 80 to 8080 independently.
- **Pod changes.** Targets are static. Refresh them after a rollout or replacement using [the change-set helper](scripts/prepare-browser.sh). A production deployment would need automatic target reconciliation, TLS and authentication.
- **Network.** Each zone has a public subnet with a NAT gateway and a private subnet with a managed worker. The Kubernetes API stays private. Control plane logs go to CloudWatch for 14 days.
- **Order storage.** The store role grants only DynamoDB PutItem on the orders table. Conditional writes protect existing keys and point-in-time recovery is enabled.

## What changed during deployment

1. The account rejected t3.large. Both live Auto Scaling groups were temporarily overridden to c7i-flex.large. The cluster template now defaults to the working size for fresh stacks. Review replacement effects before updating existing groups.
2. Critical scan findings blocked the initial images. The deployed build uses Python 3.12 Alpine with updated packages. Its digest was `sha256:8afa24ee53789bf505a41448ceb60939c2c78381bc178ffa184003afb8f4420d`. Rebuilds may differ, so scan each new image.
3. Gunicorn could not start with a read-only root filesystem. A 16 MiB memory-backed /tmp volume lets it create temporary files while retaining the read-only root and non-root user.

## GitHub Actions

The recorded deployment used a temporary private EC2 build host, a Systems Manager tunnel and an operator-driven rollout. The host was removed after verification. The optional workflow below is a separate delivery path. Pushes run verification only.

| Stage | What happens | Evidence |
| --- | --- | --- |
| Source | Check out the selected commit. Releases require main. | Commit SHA |
| Validate | Check CloudFormation, Kubernetes, workflows and shell syntax. Run containerized tests with no network. | [Verify workflow](.github/workflows/verify.yml) |
| Build | Build the Linux amd64 image on a GitHub-hosted runner. | [Dockerfile](app/Dockerfile) |
| Publish | Assume a dedicated OIDC role, push an immutable tag to ECR and wait for a scan. Critical findings block deployment. | [Publish script](scripts/publish.sh) |
| Approve | A production reviewer checks the commit, digest and scan summary. | [Manual release workflow](.github/workflows/release.yml) |
| Deploy | A single-job EC2 runner assumes a separate role, applies the digest and checks the private EKS rollout. | [Deployment script](scripts/deploy.sh) |

Publishing and deployment require a manual dispatch and explicit enablement. Configure the protected GitHub environment before enabling releases. An operator starts the disposable runner after approval. This keeps AWS infrastructure creation separate from application delivery.

## Infrastructure map

| Layer | Files |
| --- | --- |
| Browser access and target refresh | [ALB](infra/browser.yaml) · [Change set](scripts/prepare-browser.sh) |
| Optional lab access | [Operator role](infra/operator.yaml) · [Temporary build host](infra/build-host.yaml) |
| Subnets, routes, NAT and security groups | [Network](infra/network.yaml) |
| Control plane, workers, Pod Identity agent and logs | [Cluster](infra/cluster.yaml) |
| ECR, DynamoDB and workload IAM | [Services](infra/services.yaml) |
| GitHub trust, EKS access and job isolation | [OIDC](infra/github.yaml) · [Runner](infra/runner.yaml) |
| Namespace, Service, disruption budget and RBAC | [Platform](k8s/platform.yaml) · [Release access](k8s/release-access.yaml) |
| Replicas, probes, resource limits and image substitution | [Deployment](k8s/store.yaml) |

## Acceptance scenario

From inside the cluster, open the catalog or call `GET /products`. Submit one mug and one tote to `POST /orders`. The API should calculate **$37.00** and return an order ID. Confirm the DynamoDB item, replace one pod and verify that the order survives. Record actual timing and availability during the test.

The sample [storefront](app/index.html) supports search, seller listings and a browser cart. Orders are synthetic. The service does not authenticate customers, process payments or reserve inventory. Use private test traffic and avoid retrying unconfirmed orders.

## Before provisioning

Read the [operator guide](docs/operations.md) for prerequisites, stack order, release controls, troubleshooting and teardown. The ALB, public IPv4 addresses, EKS, two NAT gateways, EC2 workers, storage and logs incur charges. Use an isolated AWS account and review change sets before execution.

Diagram assets use the [AWS Architecture Icons](https://aws.amazon.com/architecture/icons/) and [Kubernetes resource icons](https://github.com/kubernetes/community/tree/main/icons).
