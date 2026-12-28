# S-Mart · AWS infrastructure and delivery on Amazon EKS

[![Verify](https://github.com/Dev-sharq/aws-eks-ecommerce/actions/workflows/verify.yml/badge.svg?branch=main)](https://github.com/Dev-sharq/aws-eks-ecommerce/actions/workflows/verify.yml)

S-Mart is a DevOps portfolio project for delivering a private marketplace across two Availability Zones. The workload lets operators test catalog availability, image rollouts and order writes through a real application path.

**Deployment status** — AWS provisioning and live acceptance tests are pending. Pushing code runs verification only. No workflow creates the platform on push.

## Architecture

[![S-Mart architecture showing GitHub Actions, two public and two private subnets, isolated EKS workers and regional DynamoDB](docs/architecture.png)](docs/architecture.png)

[Full-resolution diagram](docs/architecture.png) · [Vector diagram](docs/architecture.svg) · [AWS deployment and recovery guide](docs/operations.md)

### Traffic and trust boundaries

- **Networking.** The `10.60.0.0/16` VPC has one public and one private subnet per zone. Each private route table uses its own NAT gateway. No storefront ingress or public Kubernetes endpoint is configured.
- **Compute.** Each zone has a managed node group with one encrypted, private t3.large worker by default. The store Deployment requires two zone domains. Its ClusterIP service sends HTTP traffic from port 80 to port 8080.
- **Orders.** Both replicas use EKS Pod Identity to insert orders in the regional DynamoDB table. Only `PutItem` is granted to the workload. Point-in-time recovery is enabled. DynamoDB is outside the VPC and inside the AWS Region.
- **Operations.** EKS API, authenticator and audit logs go to CloudWatch for 14 days. Application access logs go to container stdout. The disruption budget permits one voluntary disruption when both replicas are ready.

## GitHub Actions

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

Read the [operator guide](docs/operations.md) for prerequisites, stack order, release controls, troubleshooting and teardown. EKS, two NAT gateways, EC2 workers, storage and logs incur charges. Use an isolated AWS account and review change sets before execution.

Diagram assets use the [AWS Architecture Icons](https://aws.amazon.com/architecture/icons/), [GitHub mark](https://brand.github.com/foundations/logo) and [Kubernetes resource icons](https://github.com/kubernetes/community/tree/main/icons).
