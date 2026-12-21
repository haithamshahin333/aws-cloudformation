# LangSmith on AWS: CloudFormation templates

These templates create the AWS infrastructure for **self-hosted LangSmith 0.18** in a VPC that you already have.
Then you install LangSmith into the EKS cluster with Helm, from the upstream charts.

| Document | Read it to |
|---|---|
| This page | Learn what gets deployed, and what you must bring |
| [docs/DEPLOY.md](docs/DEPLOY.md) | Deploy, step by step. Each step says what you need, what to do and how to check it. |
| [docs/REFERENCE.md](docs/REFERENCE.md) | Look up a parameter, an output, a network requirement, a role or a permission |

## What is LangSmith?

LangSmith is a LangChain product. Teams use it to trace, test and monitor applications that use large language
models. "Self-hosted" means that LangSmith runs in your AWS account, not in LangChain's cloud. It is a set of
containers that run on Kubernetes (EKS). It also needs PostgreSQL databases, caches, S3 buckets and a load balancer.
This repository creates those items.

| Word | Meaning |
|---|---|
| `Prefix` | A short name that you choose, for example `lsprod`. Every resource name starts with it. The EKS cluster name is the `Prefix`. |
| SmithDB | The LangSmith 0.18 trace store. It keeps traces in S3, and an index in its own PostgreSQL database (the **metastore**). This version does not use ClickHouse. |
| Sandbox | A small virtual machine in which LangSmith runs agent code. Sandbox nodes must support nested virtualization. |
| JuiceFS | A file system that sandboxes use. It keeps file data in the sandbox S3 bucket and file metadata in a separate Valkey cache. |
| Envoy Gateway | A router that runs in the cluster. The load balancer sends all traffic to it, and it sends each request to the correct LangSmith service. |
| TargetGroupBinding | A Kubernetes object of the AWS Load Balancer Controller. It puts the IP addresses of the correct pods into an ALB target group. |
| Pod Identity | An EKS feature. It gives a Kubernetes service account the permissions of one IAM role. |

## What gets deployed

You deploy four CloudFormation stacks with `scripts/deploy.sh`, in this sequence. Each template is a single file
that CloudFormation reads from your computer or pipeline. You do not need an S3 bucket for the templates.

| # | Stack | Template | Who | What it creates |
|---|---|---|---|---|
| 1 | `<Prefix>-deployer` | `templates/deployer.yaml` | IAM team, once | The permissions of the people or pipelines that deploy stacks 2 to 4: managed policies and, by default, two CloudFormation service roles |
| 2 | `<Prefix>-iam` | `templates/iam.yaml` | IAM team | The 9 IAM roles that EKS and LangSmith use. It writes each role ARN to SSM Parameter Store. |
| 3 | `<Prefix>-base` | `templates/base.yaml` | Platform team | The security groups (or yours), the VPC endpoints (optional), 2 RDS PostgreSQL instances, 1 Valkey cache and 2 S3 buckets |
| 4 | `<Prefix>-cluster` | `templates/cluster.yaml` | Platform team | The private EKS cluster, its node groups and add-ons, the sandbox nodes and JuiceFS store, and the internal ALB |

The cluster stack reads one value from the base stack (the internal security group) through a CloudFormation
export. It reads the role ARNs from SSM Parameter Store. Only stacks 1 and 2 create IAM roles. The
platform team does not need permission to create IAM roles.

```mermaid
flowchart LR
    subgraph CORP["Your corporate network"]
        users["Users"]
        admin["Admin machine or CI runner"]
    end

    subgraph ACCT["AWS account and region"]
        subgraph VPC["Your VPC and private subnets"]
            alb["Internal ALB<br/>HTTPS 443"]
            subgraph EKS["EKS cluster, private API endpoint"]
                nodes["General, SmithDB and<br/>sandbox node groups"]
                apps["LangSmith, Envoy Gateway,<br/>Load Balancer Controller<br/>installed with Helm"]
            end
            pg[("RDS PostgreSQL<br/>core and SmithDB metastore")]
            cache[("Valkey core cache")]
            jfs[("JuiceFS Valkey cache<br/>and sandbox bucket")]
            vpce["VPC endpoints<br/>the stack or your network team"]
        end
        s3[("S3 buckets<br/>blob and SmithDB")]
        iam["9 IAM roles<br/>ARNs in SSM"]
    end

    beacon["beacon.langchain.com<br/>license check"]
    registry["Your internal<br/>container registry"]

    users -- "HTTPS 443" --> alb
    alb --> apps
    admin -- "EKS API 443" --> EKS
    apps --> pg
    apps --> cache
    apps --> jfs
    nodes --> vpce
    vpce --> s3
    iam -. "roles" .-> EKS
    apps -. "outbound 443" .-> beacon
    nodes -- "image pulls" --> registry

    classDef supplied fill:#f4f4f4,stroke:#777,stroke-dasharray:6 4,color:#222
    classDef iamstack fill:#fff4cc,stroke:#b08a00,color:#222
    classDef base fill:#dcebff,stroke:#2f6fca,color:#222
    classDef cluster fill:#efe3ff,stroke:#7a4fc0,color:#222
    classDef helm fill:#e3f6e3,stroke:#2e8b3e,stroke-dasharray:2 3,color:#222
    classDef external fill:#ffffff,stroke:#999,color:#222

    class users,admin,registry supplied
    class iam iamstack
    class pg,cache,vpce,s3 base
    class alb,nodes,jfs cluster
    class apps helm
    class beacon external
    style CORP fill:#fafafa,stroke:#777,stroke-dasharray:6 4
    style VPC fill:#fafafa,stroke:#777,stroke-dasharray:6 4
    style ACCT fill:#ffffff,stroke:#bbb
    style EKS fill:#f7f2ff,stroke:#7a4fc0
```

Gray: you supply it. Yellow: the IAM stack. Blue: the base stack. Purple: the cluster stack. Green: you install it
with Helm. White: a LangChain service outside your network.

**Not created:** the VPC, subnets, route tables, NAT, firewalls, DNS outside your private hosted zone, the
container registry, and any Kubernetes object. [DEPLOY.md](docs/DEPLOY.md) steps 7 to 12 install the Kubernetes
side.

## What you must bring

[DEPLOY.md, Prerequisites](docs/DEPLOY.md#prerequisites) has the full checklist, with a command to check each item.

- One AWS account and one commercial region.
- A VPC with DNS turned on, and private subnets in 2 or 3 Availability Zones.
- Network paths: users to the ALB (443), the admin machine to the EKS API (443), the nodes to the AWS APIs (VPC
  endpoints), to `beacon.langchain.com` (443) and to your container registry.
- An existing IAM role for cluster administration.
- A hostname for LangSmith, and an ACM certificate for it.
- A LangSmith license key. You type it in during the Helm steps only.
- An internal container registry that holds a copy of every image. The nodes do not pull from Docker Hub.

## Who does what

| Team | Work | DEPLOY.md steps |
|---|---|---|
| Network team | Supplies the VPC, subnets, routes, DNS, and (optional) the VPC endpoints | Prerequisites |
| IAM or security team | Deploys the deployer stack and the IAM stack | 3, 4 |
| Platform team | Writes the parameter file. Deploys the base and cluster stacks. Installs LangSmith with Helm. | 1, 2, 5 to 12 |

One person can do all the work if that person has all the permissions. The base stack takes approximately 15 to
25 minutes. The cluster stack takes approximately 20 to 30 minutes. The Helm steps take approximately 30 minutes.

## Repository layout

```text
README.md               This page
docs/DEPLOY.md          The deployment procedure
docs/REFERENCE.md       Parameters, outputs, network, roles and permissions
templates/deployer.yaml Stack 1: deploy permissions
templates/iam.yaml      Stack 2: IAM roles
templates/base.yaml     Stack 3: security groups, VPC endpoints, databases, cache, buckets
templates/cluster.yaml  Stack 4: EKS, node groups, sandboxes, ALB
params/                 Example parameter files: dev.json (small sizes), prod.json (production sizes)
scripts/deploy.sh       Deploys one stack, or stacks 2 to 4
scripts/validate.sh     Checks the templates and the policies. It makes no changes in AWS.
helm/values.yaml        LangSmith Helm values for this infrastructure, with placeholders for your deployment
```

## Cost

- **dev sizes** (the parameter defaults): 4 general nodes, 1 SmithDB node, 1 sandbox node, two single-AZ burstable
  RDS instances, two single-node caches, the ALB and the EKS control plane.
- **prod sizes** (`params/prod.json`): more and larger nodes, Multi-AZ RDS (double the instance cost), two-node
  caches, and longer backup and log retention.
- Each interface VPC endpoint costs money in each Availability Zone. If your network team already supplies the
  endpoints, keep `CreateVpcEndpoints=false`.

## Test status

- **Tested live, in an earlier layout:** the same AWS resources and the full LangSmith installation, in a private
  VPC with no internet access except the path to `beacon.langchain.com`. Both deployer options were tested. That
  layout used one infra stack with nested templates, and one security group rule for each port.
- **Not tested live yet:** the current layout (the deployer stack, and separate base and cluster stacks), the
  current security groups (one **internal** group for the control plane and all nodes), and security groups that
  your network team supplies. `scripts/validate.sh` passes.
- **Not tested live yet:** encryption with AWS managed keys (blank `DataKmsKeyArn`, the current default). The
  earlier live tests used a KMS key that the stack created, and that option no longer exists.
- **Not tested:** a customer KMS key whose key policy names each principal.
- **Not tested:** a deployment without the stack's ALB (`CreateLoadBalancer=false`).
