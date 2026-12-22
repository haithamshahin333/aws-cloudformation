# Reference

This document explains each parameter, output, network flow, role and permission of the four stacks. Read
[DEPLOY.md](DEPLOY.md) for the procedure. Read this document when you must decide a value, when another team asks
what the stacks need, or when you change a template.

## Contents

1. [Parameters](#parameters)
2. [Outputs](#outputs)
3. [Network](#network)
4. [IAM roles](#iam-roles)
5. [Deployer permissions](#deployer-permissions)
6. [KMS keys](#kms-keys)
7. [Customize](#customize)

## Parameters

One parameter file holds the values for all four stacks. Each stack takes only the parameters that its template
has. A parameter in two stacks gets the same value in both, because both read the same file.

The defaults are small sizes for a dev or test deployment. `params/prod.json` sets production sizes.

### Required

| Parameter | Stacks | Value |
|---|---|---|
| `Prefix` | All | Names every resource. 2 to 15 characters: lowercase letters, digits and single hyphens. Starts with a letter. You cannot change it later. |
| `VpcId` | base, cluster | The VPC |
| `NodeSubnetIds` | base, cluster | The node subnets, one in each AZ, separated by commas |
| `DataSubnetIds` | base, cluster | The data subnets. They can be the node subnets. |
| `AdminRoleArn` | cluster | The role that gets full admin access to the cluster |
| `AllowedClientCidr` or `AllowedClientPrefixListId` | cluster | Who can reach the ALB. Give at least one. Use a managed prefix list for more than one range. Not used when you supply the ALB group, or with `CreateLoadBalancer=false`. |
| `AdminCidr` or `AdminPrefixListId` | base | Who can reach the EKS API (and the VPC endpoints). Give at least one. Not used for a group that you supply. |
| `AlbSubnetIds`, `CertificateArn` | cluster | Required if `CreateLoadBalancer=true` |
| `RouteTableIds` | base | Required if `CreateVpcEndpoints=true`. The route tables of the node subnets. |

### Deployer and IAM

| Parameter | Stacks | Default | Meaning |
|---|---|---|---|
| `UseServiceRoles` | deployer | `true` | `true`: create the CloudFormation service roles and the caller policies. `false`: the deployers hold the full policies. See [Deployer permissions](#deployer-permissions). |
| `IamDeployerRoleName`, `InfraDeployerRoleName` | deployer | blank | An existing role that deploys the IAM stack, or the base and cluster stacks. The stack attaches the right policies to it. Blank: you attach them. |
| `RolePath` | deployer, iam | `/` | The IAM path of every role that the stacks create |
| `PermissionsBoundaryArn` | iam | blank | A permissions boundary for the 9 LangSmith roles |
| `EnableSsmOnNodes` | iam, base | `false` | Lets you connect to nodes with SSM Session Manager. Adds the SSM policy to the node roles, and the SSM endpoints if `CreateVpcEndpoints=true`. |
| `DataKmsKeyArn` | iam, base, cluster | blank | Your own KMS key for the data. Blank: AWS managed keys. See [KMS keys](#kms-keys). |
| `EbsKmsKeyArn` | iam, cluster | blank | Your own KMS key for the node disks. Blank: the account's default EBS key. The SmithDB volumes use it only if you also add the `kmsKeyId` line in DEPLOY.md step 8. |

### Switches

| Parameter | Stack | Default | Meaning |
|---|---|---|---|
| `CreateLoadBalancer` | cluster | `true` | `true`: the stack creates the internal ALB. `false`: the stack creates no ALB, and you supply the entry point. See [Without the stack's ALB](#without-the-stacks-alb). |
| `EnableEnvoyGateway` | cluster | `true` | `true`: the ALB sends traffic to Envoy Gateway. `false`: the ALB sends traffic to the LangSmith frontend. See [Ingress](#ingress-alb-and-envoy-gateway). |
| `EnableSandboxes` | cluster | `true` | Creates the sandbox node group, the JuiceFS cache, the sandbox bucket and their security group. The IAM stack always creates the sandbox roles. See [Turn sandboxes on or off](#turn-sandboxes-on-or-off). |
| `CreateVpcEndpoints` | base | `false` | Creates the S3 gateway endpoint and the interface endpoints. See [AWS service endpoints](#aws-service-endpoints). |
| `FipsMode` | cluster | `true` | Uses the FIPS TLS policy on the ALB. It changes nothing else: the chart's default images are the standard images, not FIPS builds. |

### Security groups (optional)

| Parameter | Stacks | Default | Meaning |
|---|---|---|---|
| `ExistingInternalSecurityGroupId` | base, cluster | blank | Your group for the EKS control plane and all nodes. Blank: the base stack creates it. |
| `ExistingPostgresSecurityGroupId`, `ExistingRedisSecurityGroupId`, `ExistingEndpointSecurityGroupId` | base | blank | Your groups for RDS, the core cache and the VPC endpoints. Blank: the base stack creates them. |
| `ExistingJfsRedisSecurityGroupId`, `ExistingAlbSecurityGroupId` | cluster | blank | Your groups for the JuiceFS cache and the ALB. Blank: the cluster stack creates them (the ALB group only with `CreateLoadBalancer=true`). |

The stacks add no rules to a group that you supply. See [Supply your own groups](#supply-your-own-groups).

### DNS and other values

| Parameter | Stack | Default | Meaning |
|---|---|---|---|
| `Hostname` | cluster | blank | The LangSmith hostname. The stack uses it for the DNS record. The Helm values also need it (DEPLOY.md step 9). |
| `PrivateHostedZoneId` | cluster | blank | Blank: you create the DNS record. Set: the stack creates it. See [DNS](#dns). |
| `SandboxServiceDomain` | cluster | blank | See [Sandbox service URLs](#sandbox-service-urls). |
| `AlbAccessLogBucket` | cluster | blank | An existing bucket for ALB access logs. Blank: no access logs. |
| `KubernetesVersion` | cluster | `1.36` | Change it only if your organization requires another version. On an existing cluster, EKS upgrades one minor version at a time. Also change the Cluster Autoscaler version (DEPLOY.md, steps 7 to 12). |
| `PostgresEngineVersion` | base | `18` | SmithDB needs PostgreSQL 18 or later. |
| `RedisEngineVersion` | base, cluster | `8.2` | Valkey version of both caches |
| `ClusterRoleArn` and 8 more `*RoleArn` | cluster | none | The SSM paths of the role ARNs. `deploy.sh` sets them. Do not put them in the parameter file. |

### Sizing

| Parameter | Stack | Default (dev) | `prod.json` |
|---|---|---|---|
| `GeneralInstanceType` / `GeneralMinSize` / `GeneralMaxSize` | cluster | m7i.xlarge / 4 / 6 | m7i.2xlarge / 3 / 10 |
| `SmithdbInstanceType` / `SmithdbMinSize` / `SmithdbMaxSize` | cluster | m7i.2xlarge / 1 / 2 | c6id.4xlarge / 2 / 3 |
| `SandboxInstanceType` / `SandboxMinSize` / `SandboxMaxSize` | cluster | m8i.2xlarge / 1 / 2 | m8i.4xlarge / 2 / 6 |
| `PostgresInstanceClass` / `PostgresStorageGiB` / `PostgresMaxStorageGiB` | base | db.t4g.large / 50 / 200 | db.m7g.large / 100 / 1000 |
| `MetastoreInstanceClass` / `MetastoreStorageGiB` / `MetastoreMaxStorageGiB` | base | db.t4g.medium / 50 / 100 | db.r7g.large / 100 / 500 |
| `PostgresMultiAz` | base | false | true |
| `RedisNodeType` / `RedisNodes` | base | cache.t4g.medium / 1 | cache.r7g.large / 2 (Multi-AZ failover) |
| `JfsRedisNodeType` / `JfsRedisNodes` | cluster | cache.t4g.small / 1 | cache.t4g.medium / 2 (Multi-AZ failover) |
| `BackupRetentionDays` (RDS backups and cache snapshots) | base, cluster | 1 | 14 |
| `DeletionProtection` (RDS and the ALB) | base, cluster | false | true |
| `LogRetentionDays` (EKS and RDS log groups) | base, cluster | 30 | 365 |

**Node counts.** Each node group starts with `MinSize` nodes. After the first deployment, the Cluster Autoscaler
changes the count between `MinSize` and `MaxSize`. CloudFormation does not reset it.

**Sandbox instance type.** It must support nested virtualization: an Intel 7th or 8th generation family, for
example `m8i`, `c8i`, `r8i` or `m7i`. The size must be `xlarge` or larger, and not `.metal`. CloudFormation refuses
other values before it creates anything.

**Dev and production sizes.** The defaults are for a test or a light load: one Availability Zone, one copy of each
database and cache, and no high availability. `params/prod.json` adds Multi-AZ databases and caches, and more nodes.
Use each parameter file with its Helm values:

| Parameter file | Helm values | SmithDB layout |
|---|---|---|
| `params/dev.json` (the defaults) | `helm/values.yaml` | `topology: unified`. One SmithDB pod runs ingestion, query and compaction. Keep `SmithdbMinSize` at 1: a second node stays empty. |
| `params/prod.json` | `helm/values.yaml`, then `helm/values-prod.yaml` | `topology: cluster`. Each SmithDB part runs as its own Deployment, and scales on its own. The SmithDB cache is on the local NVMe disks of the SmithDB nodes. |

**Production SmithDB.** `helm/values-prod.yaml` uses the `small` tier, and follows LangChain's layout for local
SSD:

- Query, ingestion and compaction worker run on the SmithDB nodes. Their cache is on the node's local NVMe disks,
  which the SmithDB launch template joins as RAID0. Together they request 16 CPU, 32 GiB and 400 GiB of cache, and
  up to 32 CPU, 64 GiB and 800 GiB at the autoscaling limits in the file. Two `c6id.4xlarge` nodes (16 vCPU,
  32 GiB, 950 GB NVMe) hold the first, and three hold the second.
- Compaction and the cluster manager keep no cache. They run on the general nodes and request 2.25 CPU and 4.25 GiB.

With `helm/values-prod.yaml`, `SmithdbInstanceType` must have local NVMe of 800 GB or more, for example `c6id`,
`m6id`, `c8id` or `m8id` at `4xlarge`. A type without local NVMe puts the cache on the 100 GiB root disk, and the
pods do not fit. For the `medium` or `large` tier, change the resources and cache sizes in the file, and raise
`SmithdbInstanceType` and the metastore size. See
[Configure SmithDB for scale](https://docs.langchain.com/langsmith/self-host-smithdb-scale).

**Minimum sizes from LangSmith.** These are the sizes that LangSmith recommends for a start:

| Data store | LangSmith recommends | Dev default | `prod.json` |
|---|---|---|---|
| Core PostgreSQL | 2 vCPU, 8 GB | db.t4g.large (2 vCPU, 8 GiB) | db.m7g.large (2 vCPU, 8 GiB) |
| Metastore PostgreSQL (SmithDB `small`) | 2 vCPU, 16 GiB | db.t4g.medium (2 vCPU, 4 GiB) | db.r7g.large (2 vCPU, 16 GiB) |
| Core cache | 2 vCPU, 8 GB | cache.t4g.medium (3 GiB) | cache.r7g.large (13 GiB) |

The dev metastore and cache are smaller than the recommendation. They are sufficient for a test, but not for real
load. For more trace volume, LangSmith recommends a core cache of 13 GB (medium load) or 26 GB (many writes, for
example `cache.r7g.xlarge`). A bigger cache than that needs cluster mode, which these templates do not set up. See
[Configure LangSmith for scale](https://docs.langchain.com/langsmith/self-host-scale).

These sizes are a starting point. Monitor CPU, memory and storage, and change the sizes for your load.

## Outputs

DEPLOY.md steps 7 to 12 read the outputs of the base and cluster stacks with the command `out`.

| Output | Stack | When | Meaning |
|---|---|---|---|
| `IamServiceRoleArn`, `InfraServiceRoleArn` | deployer | `UseServiceRoles=true` | The service roles. Give them to `deploy.sh` (DEPLOY.md steps 4 and 5). |
| `IamDeployerPolicies`, `InfraDeployerPolicies` | deployer | Always | The policies to attach to each deployer. With `UseServiceRoles=false`, `InfraDeployerPolicies` is a list of 3 ARNs, separated by commas. |
| `ClusterRoleArn` and 8 more `*RoleArn` | iam | Always | The role ARNs. The SSM parameters hold the same values. |
| `InternalSecurityGroupId` | base | Always | The internal security group. Exported as `<Prefix>-InternalSecurityGroupId`. |
| `PostgresEndpoint`, `PostgresMasterSecretArn` | base | Always | Core PostgreSQL: address and master password secret. DEPLOY.md step 8 creates the IAM user `langsmith` with it. |
| `MetastoreEndpoint`, `MetastoreMasterSecretArn` | base | Always | SmithDB metastore: address and master password secret. DEPLOY.md step 8 creates the IAM user `smithdb` with it. |
| `RedisEndpoint`, `RedisIamUser` | base | Always | Core cache: address and IAM user name |
| `BlobBucketName`, `SmithdbBucketName` | base | Always | The two LangSmith buckets |
| `ClusterName`, `ClusterArn`, `ClusterEndpoint` | cluster | Always | The EKS cluster |
| `SandboxBucketName`, `JuicefsBucketUrl` | cluster | Sandboxes on | The sandbox bucket, and its URL in the form that the chart needs |
| `JfsRedisEndpoint`, `JfsRedisSecretArn`, `JuicefsMetaUrlTemplate` | cluster | Sandboxes on | The JuiceFS cache. Put the `password` field of the secret into the URL template. |
| `AlbDnsName`, `TargetGroupArn` | cluster | `CreateLoadBalancer=true` | The ALB address, and the target group for the `TargetGroupBinding` |

**Export.** The cluster stack imports the one export of the base stack. While it does, you cannot delete the base
stack, and the base stack cannot replace the internal security group.

## Network

Give this section to your network team. The stacks use a VPC that you already have. They create **no** VPC,
subnets, route tables, NAT gateway, internet gateway, Transit Gateway attachment or firewall. Everything that the
stacks create is private:

- The EKS API endpoint is private only. It has no public address.
- The ALB is internal. It has no public address.
- RDS and ElastiCache have no public address.

DEPLOY.md, [Prerequisites: Network](DEPLOY.md#network), has the checklist and the commands that check the network.

### Traffic flows

```mermaid
flowchart LR
    users["Users<br/>(corporate network)"]
    admin["Admin machine<br/>or CI runner"]

    subgraph VPC["Your VPC"]
        alb["Internal ALB"]
        subgraph INT["internal security group"]
            api["EKS API<br/>(private)"]
            nodes["Nodes and pods"]
        end
        db[("RDS PostgreSQL<br/>ElastiCache Valkey")]
        vpce["VPC endpoints<br/>(AWS APIs)"]
    end

    beacon["beacon.langchain.com"]
    registries["Your internal<br/>container registry"]
    charts["Helm chart repositories"]

    users -- "1: 443" --> alb
    alb -- "2: 10080 or 8080" --> nodes
    admin -- "3: 443" --> api
    admin -- "4: 443" --> vpce
    nodes -- "5: 5432, 6379" --> db
    nodes -- "6: 443" --> vpce
    nodes -. "7: 443, through your egress" .-> beacon
    nodes -- "8: 443" --> registries
    admin -. "9: 443" .-> charts
```

| # | From | To | Port | Why | Who allows it |
|---|---|---|---|---|---|
| 1 | Users | ALB | TCP 443 (and 80, which redirects to 443) | Users open LangSmith | The cluster stack (security group). Your network: routes and firewalls from the corporate network to the VPC. |
| 2 | ALB | Envoy Gateway pods (or the frontend pods) | TCP 10080 (or 8080) | The ALB sends requests into the cluster | The cluster stack, if the base stack created the internal group. Otherwise your network team. |
| 3 | Admin machine | EKS API | TCP 443 | `kubectl` and `helm` | The base stack (`AdminCidr`). Your network: routes and firewalls. |
| 4 | Admin machine | AWS APIs | TCP 443 | DEPLOY.md steps 7 to 12 call STS, EKS, CloudFormation, Secrets Manager and Elastic Load Balancing | Your network. With `CreateVpcEndpoints=true`, the base stack lets `AdminCidr` reach the endpoints. |
| 5 | Pods | RDS and ElastiCache | TCP 5432, TCP 6379 | Databases and caches | The base and cluster stacks |
| 6 | Nodes and pods | AWS APIs | TCP 443 | Node join, image pulls from ECR, S3, Pod Identity | The base stack (`CreateVpcEndpoints=true`) or your network team |
| 7 | Nodes and pods | `beacon.langchain.com` | TCP 443 | LangSmith license check | Your network: a route out of the VPC |
| 8 | Nodes | Your internal container registry | TCP 443 | Pull the LangSmith and add-on images | ECR in this account: the ECR VPC endpoints and the S3 gateway endpoint. Another registry: your network. |
| 9 | Admin machine | Helm chart repositories | TCP 443 | Download the charts | Your network |

Each flow starts from the "From" side. The response returns on the same connection. Security groups are stateful,
so they allow the response automatically. Network ACLs are not stateful (see
[Firewalls and network ACLs](#firewalls-and-network-acls)).

The deployer's computer (DEPLOY.md steps 1 to 6) needs only the public AWS APIs. It does not need a path into the
VPC.

### VPC

- **DNS resolution** and **DNS hostnames** must be on. The VPC endpoints and the private EKS API need private DNS.
- **IPv4.** The stacks do not support IPv6. They do not support a secondary CIDR for pods (VPC CNI custom
  networking).
- **DHCP options.** If your VPC uses its own DNS servers (not `AmazonProvidedDNS`), those servers must send AWS
  names to the Route 53 Resolver of the VPC. If they do not, the nodes cannot resolve the private names of the
  VPC endpoints or of the EKS API.
- **Shared VPC (AWS RAM).** A participant account can create security groups, but not VPC endpoints. Keep
  `CreateVpcEndpoints=false`. The network account supplies the endpoints.

### Subnets

All subnets must be **private**: no route to an internet gateway. Use 2 or 3 AZs. Give **one subnet in each AZ**
for each set.

| Set | Parameter | What uses IP addresses | Size |
|---|---|---|---|
| Node subnets | `NodeSubnetIds` | Nodes, **every pod**, the network interfaces of the EKS control plane, the interface VPC endpoints | A /22 in each AZ for prod. A /24 in each AZ for dev. |
| Data subnets | `DataSubnetIds` | RDS and ElastiCache | A few addresses. They can be the node subnets. |
| ALB subnets | `AlbSubnetIds` | The internal ALB | At least a /27 with 8 free addresses. They can be the node subnets. Leave this parameter out with `CreateLoadBalancer=false`. |

**Why the node subnets must be large.** EKS uses the VPC CNI plugin. Each pod gets a real IP address from the node
subnet. Each node also keeps spare addresses ready for new pods. If the subnet has no free addresses, new pods
cannot start.

**Why one subnet in each AZ.** An interface VPC endpoint takes at most one subnet in each AZ. The base stack puts the
endpoints in `NodeSubnetIds`.

### Outbound traffic (egress)

The nodes do not need general internet access. They need these destinations:

| Destination | Required | Why |
|---|---|---|
| `https://beacon.langchain.com` | **Yes** | License check and usage reporting. LangSmith does not start without it. For the details and the static IP addresses, see [Egress for billing and operational telemetry](https://docs.langchain.com/langsmith/self-host-egress). If you cannot allow it, ask LangChain about an offline license. |
| AWS APIs | **Yes** | Through VPC endpoints. See [AWS service endpoints](#aws-service-endpoints). |
| Your internal container registry | **Yes** | The nodes pull every LangSmith and add-on image from it. ECR in this account needs no extra path: the nodes use the ECR VPC endpoints and the S3 gateway endpoint. For another registry, give the node subnets a path to it. See [DEPLOY.md, Container images](DEPLOY.md#container-images). |
| Your model providers, for example `api.openai.com` or `api.anthropic.com` | Only for features that call a model | The Playground, LLM-as-judge evaluators, Insights and Fleet agents call the model provider from the cluster. For Amazon Bedrock, add a `bedrock-runtime` interface endpoint. The stacks do not create it. |
| Internet sites that your sandbox code uses | Only if sandbox code needs them | Code in a sandbox uses the network path of the sandbox node. For example, `pip install` in a sandbox needs a path to the package index. |
| Public registries (`docker.io`, `public.ecr.aws`, `registry.k8s.io`) | **No** | The images come from your internal registry. The EKS add-on images come from AWS through the ECR VPC endpoints. |

**Your outbound path.** The stacks create no route out of the VPC. Give the node subnets a route out, for example:

- A NAT gateway in a public subnet of this VPC.
- Central egress through a Transit Gateway and an inspection VPC.

**HTTP proxy.** These files do not set proxy variables (`HTTPS_PROXY`, `NO_PROXY`) on the pods. If your only
outbound path is an HTTP proxy, you must add the proxy settings to the Helm values yourself.

**The admin machine** downloads the Helm charts from `aws.github.io`, `kubernetes.github.io`,
`langchain-ai.github.io` and `docker.io` (Envoy Gateway). If it cannot, download the charts on another computer
and copy them (see [DEPLOY.md, Steps 7 to 12](DEPLOY.md#steps-7-to-12-install-langsmith)).

### AWS service endpoints

The nodes reach the AWS APIs through VPC endpoints. Select one option.

**Option 1: the base stack creates them.** Set `CreateVpcEndpoints=true`, and give `RouteTableIds` (the route
tables of the node subnets). The stack puts the interface endpoints in `NodeSubnetIds`, with private DNS on, and
with the **endpoints** security group.

**Option 2: your network team supplies them.** Keep `CreateVpcEndpoints=false`. Central endpoints (for example in a
shared-services VPC with private hosted zones) must cover **every** service in the table, **including
`eks-auth`**. Without `eks-auth`, Pod Identity fails, and no pod gets its AWS permissions. Each private hosted zone
must be associated with this VPC.

| Endpoint | Type | Needed by |
|---|---|---|
| `s3` | Gateway (uses `RouteTableIds`) | ECR image layers, all bucket traffic |
| `ecr.api`, `ecr.dkr` | Interface | Image pulls |
| `ec2` | Interface | VPC CNI, node bootstrap |
| `sts` | Interface | SDK credentials, ALB controller |
| `eks` | Interface | Node join, ALB controller |
| **`eks-auth`** | Interface | **Pod Identity**: every workload role |
| `elasticloadbalancing` | Interface | ALB controller (`TargetGroupBinding`) |
| `logs` | Interface | Logs sent from the nodes |
| `kms` | Interface | KMS calls from SDKs |
| `autoscaling` | Interface | Cluster Autoscaler |
| `secretsmanager` | Interface | The admin machine reads the RDS master passwords and the JuiceFS password (DEPLOY.md step 8) |
| `ssm`, `ssmmessages`, `ec2messages` | Interface, only with `EnableSsmOnNodes=true` | SSM Session Manager to the nodes |

**Not needed:** `rds` and `elasticache`. The clients make IAM authentication tokens locally. Then they connect
directly to the database and cache addresses in your subnets.

**No CloudFormation endpoint.** The base stack does not create a `cloudformation` endpoint. The admin machine reads
the stack outputs, so it needs another path to CloudFormation, for example a proxy or your own endpoint.

**Regional STS only.** Without an internet path, the global endpoint `sts.amazonaws.com` is not available.
Workloads must use the regional STS endpoint. Current AWS SDKs do this by default. Older SDKs need
`AWS_STS_REGIONAL_ENDPOINTS=regional` and a region (`AWS_DEFAULT_REGION`).

### DNS

Users open `https://<Hostname>`. Their DNS must resolve that name to the internal ALB.

1. **The record.** Select one option:
   - Give `PrivateHostedZoneId`: a Route 53 private hosted zone that is associated with this VPC. The cluster stack
     creates the record from `Hostname` to the ALB.
   - Leave `PrivateHostedZoneId` blank. After the cluster stack is complete, create the record in your own DNS.
     Point it at the `AlbDnsName` output.
2. **Resolution from the corporate network.** A private hosted zone answers only inside the VPC. If users resolve
   names with corporate DNS servers, forward the zone to a Route 53 Resolver inbound endpoint in this VPC. Your
   network team owns the Resolver endpoints and rules. The stacks do not create them.
3. **An admin machine outside the VPC.** The name of the private EKS API resolves only inside the VPC. The private
   DNS names of the VPC endpoints do the same. An admin machine outside the VPC needs the same Resolver
   forwarding.
4. **Sandbox service URLs (optional).** With `SandboxServiceDomain`, users also need a wildcard record
   `*.<SandboxServiceDomain>` to the ALB. With `PrivateHostedZoneId`, the cluster stack creates it. See
   [Sandbox service URLs](#sandbox-service-urls).

### Firewalls and network ACLs

- The security groups allow **all outbound** traffic (the AWS default). Your network ACLs and firewalls control
  outbound traffic.
- Network ACLs are **not stateful**. For each flow in [Traffic flows](#traffic-flows), allow the request and the
  response. The response returns to a temporary port (1024-65535) on the sender.
- If the node, data and ALB subnets are different, the network ACLs must allow the flows between them: ALB to
  nodes (10080 or 8080), and nodes to data (5432, 6379).
- Traffic between nodes uses many ports (Kubernetes, the VPC CNI, pod to pod). Do not filter traffic between the
  node subnets.

### Security groups

By default, the stacks create every security group, with the rules below. Your network team can supply some or
all of the groups instead (see [Supply your own groups](#supply-your-own-groups)). The traffic that the groups
must allow is in [DEPLOY.md, Network](DEPLOY.md#network), "Traffic inside the VPC".

The design follows the usual EKS pattern. One **internal** group covers the EKS control plane and every node. All
traffic flows between its members, like the security group that EKS creates by default. Each data store has its
own group. That group allows only the data store's port, and only from **internal**. "Self" means the group itself.

| Group | Stack | Created when | Inbound | From | Why |
|---|---|---|---|---|---|
| **internal** (the EKS control plane, the general, SmithDB and sandbox nodes, and their pods) | base | `ExistingInternalSecurityGroupId` blank | all | self | Control plane, nodes and pods to each other |
| | | | TCP 443 | `AdminCidr`, `AdminPrefixListId` | Admins and CI to the Kubernetes API |
| | cluster | | TCP 10080 | alb | `EnableEnvoyGateway=true`: ALB to the Envoy Gateway proxies |
| | cluster | | TCP 8080 | alb | `EnableEnvoyGateway=false`: ALB to the LangSmith frontend |
| **postgres** | base | `ExistingPostgresSecurityGroupId` blank | TCP 5432 | internal | LangSmith and SmithDB to core PostgreSQL and the metastore |
| **redis** | base | `ExistingRedisSecurityGroupId` blank | TCP 6379 | internal | LangSmith to the core cache |
| **endpoints** | base | `CreateVpcEndpoints=true` and `ExistingEndpointSecurityGroupId` blank | TCP 443 | internal | Nodes and pods to AWS APIs |
| | | | TCP 443 | `AdminCidr`, `AdminPrefixListId` | Admin machine to AWS APIs (private DNS sends its calls to the endpoints) |
| **alb** | cluster | `CreateLoadBalancer=true` and `ExistingAlbSecurityGroupId` blank | TCP 443 | `AllowedClientCidr`, `AllowedClientPrefixListId` | Users to LangSmith |
| | | | TCP 80 | the same | Redirected to 443 |
| **jfs-redis** | cluster | `EnableSandboxes=true` and `ExistingJfsRedisSecurityGroupId` blank | TCP 6379 | internal | sandbox-host and the JuiceFS format Job to the JuiceFS cache |

The groups allow all outbound traffic (the AWS default). Your network ACLs and firewalls control outbound traffic.

The base stack creates the groups that never change with the cluster switches. The cluster stack creates the groups
that depend on `CreateLoadBalancer` and `EnableSandboxes`, and adds the ALB rule to **internal**. Thus a change of a
switch never changes the export of the base stack.

Nothing else in the subnets reaches the nodes on other ports, or reaches the data stores. This includes the admin
machine. The sandbox nodes are members of **internal**, so they reach the other nodes and the data stores like any
node. The databases and the core cache also require IAM authentication.

The node templates (`AWS::EC2::LaunchTemplate`) set the **internal** group. Thus EKS does not attach its own cluster
security group to the nodes. EKS still puts its own group on the control plane, next to **internal**.

### Supply your own groups

Each group has an optional parameter. Leave it blank, and the stack creates the group and its rules. Give a group
ID, and the stack attaches your group to the same resources, and **adds no rules to it**. Your network team owns
those rules. You can supply some groups and let the stacks create the others.

| Parameter | Stacks | Attached to | Inbound rules your group needs | Outbound rules your group needs |
|---|---|---|---|---|
| `ExistingInternalSecurityGroupId` | base, cluster (same value) | The EKS control plane, all nodes and their pods | All traffic from itself. TCP 443 from the admin machine. TCP 10080 (or 8080) from the ALB's group. | All traffic to itself. TCP 5432 and 6379 to the data stores, TCP 443 to the endpoints, and the outbound flows in [Outbound traffic](#outbound-traffic-egress). |
| `ExistingPostgresSecurityGroupId` | base | Both RDS instances | TCP 5432 from the nodes | None |
| `ExistingRedisSecurityGroupId` | base | The core Valkey cache | TCP 6379 from the nodes | None |
| `ExistingEndpointSecurityGroupId` | base | The interface VPC endpoints (`CreateVpcEndpoints=true`) | TCP 443 from the nodes, and from the admin machine | None |
| `ExistingJfsRedisSecurityGroupId` | cluster | The JuiceFS Valkey cache (sandboxes on) | TCP 6379 from the nodes | None |
| `ExistingAlbSecurityGroupId` | cluster | The stack's ALB. With `CreateLoadBalancer=false`: optional, your own ALB's group. | TCP 443 and 80 from the users | TCP 10080 (or 8080) to the nodes |

Rules:

- **Use one internal group** for both the control plane and the nodes. The stacks attach the same group to both.
- **"From the nodes"** means the internal group (yours or the stack's), or the node subnet CIDRs. If you supply a
  data-store group but let the base stack create the internal group, use the node subnet CIDRs: the internal group
  does not exist yet when your network team writes the rules.
- **With your own internal group,** the cluster stack does not add the ALB rule to it. Your group must allow the ALB
  in on 10080 (or 8080).
- **With your own ALB group,** the stack does not add the user rules (`AllowedClientCidr`,
  `AllowedClientPrefixListId`). Your group must allow the users in. If the stack creates the internal group, it still
  allows your ALB group in.
- **Decide before the first deployment.** You cannot change the internal group while the cluster stack exists,
  because the cluster stack imports it. A change to another group (from a created group to your group, or back)
  changes only the resource that uses it, for example RDS, ElastiCache or the ALB. Look at the change set first.
- In a shared VPC (AWS RAM), the network account can share its groups with your account. Use the shared group IDs.

## IAM roles

The IAM stack (`<Prefix>-iam`, `templates/iam.yaml`) creates every IAM role that LangSmith needs, and nothing
else. It always creates all 9 roles, also when a feature that uses a role is off. The base and cluster stacks
create **no** IAM roles or policies. The cluster stack only passes these roles to EKS.

Applies to every role:

- **Name:** `<Prefix>-<key>`. **Path:** `RolePath`. **Permissions boundary:** `PermissionsBoundaryArn`, if set.
- **Pod roles** trust `pods.eks.amazonaws.com` with `sts:AssumeRole` and `sts:TagSession`. The condition is
  `aws:SourceAccount` = this account and `aws:SourceArn` = `arn:<partition>:eks:<region>:<account>:cluster/<Prefix>`.
  The cluster ARN is known in advance, because the cluster name is `<Prefix>`. The EKS Pod Identity associations
  in the cluster stack set which namespace and service account can use each role.
- Every ARN uses the partition (`arn:${AWS::Partition}:...`). The tables write it as `arn:…`.
- `<bucket>` means `<Prefix>-<AccountId>-<Region>-<suffix>`.

### Summary

| Role | SSM key (`/langsmith/<Prefix>/iam/…`) | Trusted by | Permissions | Why |
|---|---|---|---|---|
| `<Prefix>-cluster` | `cluster-role-arn` | `eks.amazonaws.com` | `AmazonEKSClusterPolicy` | EKS control plane |
| `<Prefix>-node` | `node-role-arn` | `ec2.amazonaws.com` | `AmazonEKSWorkerNodePolicy`, `AmazonEC2ContainerRegistryPullOnly`, `AmazonEKS_CNI_Policy`, and `AmazonSSMManagedInstanceCore` if `EnableSsmOnNodes=true` | General and SmithDB nodes |
| `<Prefix>-sandbox-node` | `sandbox-node-role-arn` | `ec2.amazonaws.com` | The same as the node role | Sandbox nodes. A separate role lets you audit or restrict them on their own, because they run a privileged pod. |
| `<Prefix>-app-pod` | `app-pod-role-arn` | Pod Identity | Blob bucket read and write, `rds-db:connect` as `langsmith`, `elasticache:Connect` as `<Prefix>-app`, your data key through S3 (if set) | The LangSmith backend services |
| `<Prefix>-smithdb-pod` | `smithdb-pod-role-arn` | Pod Identity | SmithDB bucket read and write, `rds-db:connect` as `smithdb`, your data key through S3 (if set) | SmithDB object store and metastore |
| `<Prefix>-sandbox-host-pod` | `sandbox-host-pod-role-arn` | Pod Identity | Sandbox bucket read and write, your data key through S3 (if set) | JuiceFS file data |
| `<Prefix>-alb-controller` | `alb-controller-role-arn` | Pod Identity | The upstream AWS Load Balancer Controller policy, v3.7.1 | Registers the pods in the target group |
| `<Prefix>-ebs-csi` | `ebs-csi-role-arn` | Pod Identity | `AmazonEBSCSIDriverPolicy`, and grants on `EbsKmsKeyArn` if set | SmithDB cache volumes |
| `<Prefix>-cluster-autoscaler` | `cluster-autoscaler-role-arn` | Pod Identity | Scale the Auto Scaling groups tagged `eks:cluster-name=<Prefix>`, and describe calls | Node scaling |

**Not created on purpose:**

- No Bedrock, ClickHouse, Insights or Polly roles. They are out of scope.
- The Fleet tool server, which the chart turns on, uses `<Prefix>-app-pod`.
- No role for External Secrets Operator. DEPLOY.md step 8 copies the secrets into Kubernetes.
- No IRSA or OIDC provider. Pod Identity only.

### Pod Identity associations

| Role | Namespace / service account |
|---|---|
| `<Prefix>-app-pod` | `langsmith` / `langsmith-backend`, `langsmith-queue`, `langsmith-platform-backend`, `langsmith-ingest-queue`, `langsmith-host-backend`, `langsmith-listener`, `langsmith-ace-backend`, `langsmith-playground`, `langsmith-fleet-tool-server` |
| `<Prefix>-smithdb-pod` | `langsmith` / `langsmith-smithdb` |
| `<Prefix>-sandbox-host-pod` | `langsmith` / `langsmith-sandbox-host` (sandboxes on) |
| `<Prefix>-alb-controller` | `kube-system` / `aws-load-balancer-controller` |
| `<Prefix>-ebs-csi` | `kube-system` / `ebs-csi-controller-sa` (through the `aws-ebs-csi-driver` add-on) |
| `<Prefix>-cluster-autoscaler` | `kube-system` / `cluster-autoscaler` |

### Pod role statements

The **data key statement** exists only if you set `DataKmsKeyArn`. It gives a pod role `kms:Decrypt` and
`kms:GenerateDataKey` on that key, only through S3 (`kms:ViaService` = `s3.<region>.amazonaws.com`). With a blank
`DataKmsKeyArn`, the buckets use SSE-S3, and the pod roles get no KMS permission.

**`<Prefix>-app-pod`**, inline policy `langsmith-app`:

| Sid | Action | Resource |
|---|---|---|
| BlobBucket | `s3:ListBucket`, `s3:GetBucketLocation`, `s3:ListBucketMultipartUploads` | `arn:…:s3:::<bucket blob>` |
| BlobObjects | `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject`, `s3:AbortMultipartUpload`, `s3:ListMultipartUploadParts` | `arn:…:s3:::<bucket blob>/*` |
| CorePostgresIamAuth | `rds-db:connect` | `arn:…:rds-db:<region>:<account>:dbuser:*/langsmith` |
| CoreRedisIamAuth | `elasticache:Connect` | `arn:…:elasticache:<region>:<account>:replicationgroup:<Prefix>-core`, `…:user:<Prefix>-app` |
| DataKeyForS3 | `kms:Decrypt`, `kms:GenerateDataKey` | The data key statement (only with your key) |

`dbuser:*` is necessary, because the RDS resource ID is not known before the instance exists.

**`<Prefix>-smithdb-pod`**, inline policy `smithdb`: the same bucket statements on `<bucket smithdb>`,
`rds-db:connect` as `dbuser:*/smithdb`, and the data key statement.

**`<Prefix>-sandbox-host-pod`**, inline policy `sandbox-host`: the same bucket statements on `<bucket sandbox>`,
and the data key statement. sandbox-host connects to the JuiceFS cache with the password user `<Prefix>-jfs`, not
with IAM authentication. Thus this role has no ElastiCache permission.

**`<Prefix>-alb-controller`**, inline policy `aws-load-balancer-controller`: the upstream `iam_policy.json` from
kubernetes-sigs/aws-load-balancer-controller **v3.7.1**. The only change: `arn:aws` becomes the partition.

**`<Prefix>-ebs-csi`**: the managed `service-role/AmazonEBSCSIDriverPolicy`. With `EbsKmsKeyArn`, also an inline
policy `ebs-kms-key`: `kms:CreateGrant`, `ListGrants` and `RevokeGrant` with `kms:GrantIsForAWSResource` = true,
and `kms:Encrypt`, `Decrypt`, `ReEncrypt*`, `GenerateDataKey*` and `DescribeKey`, all on that key only.

**`<Prefix>-cluster-autoscaler`**, inline policy `cluster-autoscaler`:

| Sid | Action | Resource | Condition |
|---|---|---|---|
| ScaleOwnNodeGroups | `autoscaling:SetDesiredCapacity`, `autoscaling:TerminateInstanceInAutoScalingGroup` | `*` | `aws:ResourceTag/eks:cluster-name` = `<Prefix>` |
| Describe | `autoscaling:Describe{AutoScalingGroups,AutoScalingInstances,LaunchConfigurations,ScalingActivities,Tags}`, `ec2:DescribeImages`, `ec2:DescribeInstanceTypes`, `ec2:DescribeLaunchTemplateVersions`, `ec2:GetInstanceTypesFromInstanceRequirements`, `eks:DescribeNodegroup` | `*` | |

Managed node groups tag their Auto Scaling groups with `eks:cluster-name`. Thus the role can scale only the node
groups of this cluster.

### Handoff to the cluster stack

The IAM stack writes each role ARN to a `String` SSM parameter, `/langsmith/<Prefix>/iam/<SSM key>`. The SSM keys
are in the [summary](#summary). **The contract is the SSM path, not the stack.**

The cluster stack has one `AWS::SSM::Parameter::Value<String>` parameter for each role. `scripts/deploy.sh` sets
each one to its SSM path. CloudFormation reads the ARNs again on every create and update. Change sets show the
resolved ARNs.

**If the IAM team creates the roles another way**, it must keep the same names (so that the `iam:PassRole` scope of
the infra deployer still matches) and the same permissions. It must also write the ARNs to the same paths:

```bash
PREFIX=<Prefix>
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
for key in cluster node sandbox-node app-pod smithdb-pod sandbox-host-pod alb-controller ebs-csi \
           cluster-autoscaler; do
  aws ssm put-parameter --type String --overwrite \
    --name "/langsmith/$PREFIX/iam/$key-role-arn" \
    --value "arn:aws:iam::$ACCOUNT:role/$PREFIX-$key"     # add the RolePath if it is not "/"
done
```

Then skip DEPLOY.md step 4. The cluster stack works without change.

## Deployer permissions

The deployer stack (`<Prefix>-deployer`, `templates/deployer.yaml`) creates the permissions of the people or
pipelines that deploy the IAM, base and cluster stacks. An IAM administrator deploys it once (DEPLOY.md step 3).
It is optional: a deployer with administrator rights can skip it and deploy the other stacks with its own
permissions (DEPLOY.md step 3, option C).

### The policies

| Policy | Holds | With service roles | Direct |
|---|---|---|---|
| `<Prefix>-deploy-iam-stack` | Everything that creates the IAM stack | On the service role `cfn-<Prefix>-iam` | On the IAM stack deployer |
| `<Prefix>-deploy-infra-core`, `-network`, `-data` | Everything that creates the base and cluster stacks | On the service role `cfn-<Prefix>-infra` | On the infra deployer |
| `<Prefix>-call-iam-stack` | Start, monitor and delete the IAM stack, and pass its service role | On the IAM stack deployer | Not created |
| `<Prefix>-call-infra-stacks` | Start, monitor and delete the base and cluster stacks, and pass their service role | On the infra deployer | Not created |

The infra permissions use three policies, because one IAM managed policy holds at most 6,144 characters.

**Service roles (recommended).** CloudFormation creates the resources with the service role. The deployer can
only start, monitor and delete its own stacks. Each caller policy can pass only the role of its own stacks. Thus
the platform team cannot use `cfn-<Prefix>-iam` to create IAM roles. The service-role names are outside
`<Prefix>-*` on purpose, so the IAM stack cannot change them. Both service roles trust
`cloudformation.amazonaws.com`, with the condition `aws:SourceAccount` = this account.

**Direct.** The deployer holds the full policies. It can do everything that its stacks do, also outside
CloudFormation.

`scripts/validate.sh` runs IAM Access Analyzer `validate-policy` on every policy in `templates/deployer.yaml` and
`templates/iam.yaml`, with sample values.

### IAM stack: `<Prefix>-deploy-iam-stack`

| Statement | Actions | Scope |
|---|---|---|
| `IamStackItself` | CloudFormation create, update, delete, change sets, describes | `stack/<Prefix>-iam/*` |
| `TemplateChecks` | `cloudformation:ValidateTemplate`, `GetTemplateSummary` (no resource type) | `*` |
| `ManageLangSmithRoles` | `iam:CreateRole`, `DeleteRole`, `UpdateRole`, `UpdateRoleDescription`, `UpdateAssumeRolePolicy`, `Tag/UntagRole`, `Put/DeleteRolePolicy`, `Put/DeleteRolePermissionsBoundary`, `DetachRolePolicy` | `role<RolePath><Prefix>-*` |
| `AttachOnlyTheseManagedPolicies` | `iam:AttachRolePolicy` | The same roles, and only the 6 AWS managed policies in [IAM roles](#summary) (`iam:PolicyARN` condition) |
| `ReadLangSmithRoles` | `iam:GetRole`, `GetRolePolicy`, `ListRolePolicies`, `ListAttachedRolePolicies`, `ListRoleTags` | The same roles |
| `WriteRoleArnsToSsm` | `ssm:PutParameter`, `DeleteParameter`, `GetParameter(s)`, tags | `parameter/langsmith/<Prefix>/iam/*` |

**Permissions boundary.** If your organization requires one, set `PermissionsBoundaryArn`. Then change
`templates/deployer.yaml`, so that the deployer cannot create or change a role without the boundary:

1. Move `iam:CreateRole`, `PutRolePolicy`, `DeleteRolePolicy`, `DetachRolePolicy` and `PutRolePermissionsBoundary`
   from `ManageLangSmithRoles` to a new statement with the same `Resource` and this condition:

   ```yaml
   Condition:
     StringEquals: { "iam:PermissionsBoundary": "arn:aws:iam::111122223333:policy/YourBoundary" }
   ```

2. Add the same `StringEquals` entry to the `Condition` of `AttachOnlyTheseManagedPolicies`, next to its
   `ArnEquals`.
3. Delete the action `iam:DeleteRolePermissionsBoundary` from the policy. Then the deployer cannot delete the
   boundary from a role.

Keep the other actions (`TagRole`, `UntagRole`, `UpdateRole`, `UpdateRoleDescription`, `UpdateAssumeRolePolicy`,
`DeleteRole`) in `ManageLangSmithRoles`, without the condition. These actions do not have the
`iam:PermissionsBoundary` key, so the condition would always deny them.

### Base and cluster stacks: `<Prefix>-deploy-infra-*`

The infra deployer has **no IAM write permission**. It can only pass the 9 named roles, read them, and create
service-linked roles for 6 services.

| Statement | Policy | What it allows | Scope |
|---|---|---|---|
| `InfraStacks` | core | CloudFormation on the base and cluster stacks | `stack/<Prefix>-base/*`, `stack/<Prefix>-cluster/*` |
| `TemplateChecks` | core | `ValidateTemplate`, `GetTemplateSummary` | `*` |
| `ReadRoleArnsFromIamStack` | core | `ssm:GetParameter(s)`, to resolve the role parameters | `parameter/langsmith/<Prefix>/iam/*` |
| `PassClusterAndNodeRolesToEks` | core | `iam:PassRole`, only to `eks.amazonaws.com` | `<Prefix>-cluster`, `-node`, `-sandbox-node` |
| `PassPodRolesToPodIdentity` | core | `iam:PassRole`, only to `pods.eks.amazonaws.com` or `eks.amazonaws.com` | The 6 pod roles |
| `ReadRoles` | core | `iam:GetRole`, `iam:ListAttachedRolePolicies`. EKS reads the roles that it gets, and checks its service-linked roles. | `<Prefix>-*`, `aws-service-role/*` |
| `FirstUseServiceLinkedRoles` | core | `iam:CreateServiceLinkedRole` for exactly 6 services (below) | `role/aws-service-role/*` |
| `ListAccountReads` | core | `route53:ListHostedZones`, `iam:ListRoles` (the RecordSet and DBInstance handlers call them) | `*` |
| `EksCreateCluster` | core | `eks:CreateCluster`. It has no resource type, so it cannot have a name scope. | `*` |
| `EksClusterNamedPrefix` | core | Node groups, add-ons, access entries, Pod Identity associations, and the rest of the cluster lifecycle | `cluster/<Prefix>` and its sub-resources |
| `EksCatalogReads` | core | `eks:DescribeAddonVersions`, `DescribeAddonConfiguration` | `*` |
| `LogGroups` | core | Create, delete, set retention and the KMS key of the log groups | `/aws/eks/<Prefix>/*`, `/aws/rds/instance/<Prefix>-*` |
| `LogGroupReads` | core | `logs:DescribeLogGroups`, `DescribeResourcePolicies`, `DescribeIndexPolicies` | `*` |
| `Ec2SecurityGroupsLaunchTemplatesEndpoints` | network | Security groups and rules, launch templates, VPC endpoints, tags, `Describe*` | `*` (EC2 creates cannot have a name scope) |
| `Ec2RunInstancesForNodeGroupsViaCloudFormation` | network | `ec2:RunInstances` for managed node groups, only when CloudFormation makes the call (`aws:CalledViaFirst`) | `*` |
| `LoadBalancerNamedPrefix` | network | ALB, listeners, rules, target groups | Names that start with `<Prefix>-` |
| `LoadBalancerReads` | network | `elasticloadbalancing:Describe*` | `*` |
| `Route53RecordsOptional` | network | Records in the private hosted zone | Hosted zones (narrow it to your zone ID if you want) |
| `Rds` | data | DB instances, subnet and parameter groups, final snapshots | This account and region |
| `ElastiCache` | data | Replication groups, subnet and parameter groups, users, user groups | This account and region |
| `BucketsNamedPrefix` | data | Create and configure the three buckets (no object access) | `<Prefix>-<AccountId>-<Region>-*` |
| `KmsUseKeys` | data | Always in the policy. Used only when you set `DataKmsKeyArn` or `EbsKmsKeyArn`. Then EKS, RDS, ElastiCache, S3 and Secrets Manager use your key for the deployer (`DescribeKey`, `CreateGrant`, `Encrypt`, `Decrypt`, `GenerateDataKey*`). No key create or key admin permission. Your key policy must also allow it. | Any key in this account and region (`key/*`) |
| `SecretsJuicefsAndRdsManaged` | data | The JuiceFS password secret and the RDS-managed master secrets | `secret:<Prefix>/*`, `secret:rds!*` |
| `SecretsPasswordGeneration` | data | `secretsmanager:GetRandomPassword`, for the JuiceFS password | `*` |
| `EngineAndVersionReads` | data | RDS and ElastiCache engine-version, default-parameter, orderable-instance and event reads | `*` |

**Service-linked roles.** A fresh account fails the first deployment if these roles do not exist: EKS, EKS node
groups, RDS, ElastiCache, Elastic Load Balancing and Auto Scaling. Keep `FirstUseServiceLinkedRoles`, or let the
IAM team create the roles once and delete the statement. The command is in DEPLOY.md step 3.

The infra policies cover each create, read, update and delete permission that the CloudFormation registry lists for
each resource type in the templates. Permissions for properties that the templates never set are not included. If
you change a template so that it sets a new property, a permission can be missing. The stack event then names the
action.

### The caller policies

| Statement | What it allows | Scope |
|---|---|---|
| `DeployIamStack`, `DeployInfraStacks` | Change sets (create, describe, run, delete). Describe the stack, its events and resources. Get the template, delete the stack, tag the stack. | `stack/<Prefix>-iam/*`, or `stack/<Prefix>-base/*` and `stack/<Prefix>-cluster/*` |
| `TemplateChecks` | `ValidateTemplate`, `GetTemplateSummary` | `*` |
| `ReadRoleArns` | `ssm:GetParameter(s)`. CloudFormation resolves the SSM-typed role parameters with the caller's credentials. | `parameter/langsmith/<Prefix>/iam/*` |
| `PassOnlyThisStacksServiceRole` | `iam:PassRole`, only to `cloudformation.amazonaws.com` | `cfn-<Prefix>-iam` or `cfn-<Prefix>-infra`: the role of the same stacks only |

## KMS keys

You do not need your own keys. The stacks never create a KMS key. Every resource is encrypted in both modes:

| Resource | `DataKmsKeyArn` blank (default) | `DataKmsKeyArn` set |
|---|---|---|
| S3 buckets (blob, SmithDB, sandbox) | SSE-S3 (S3 managed keys) | SSE-KMS with your key, S3 Bucket Keys on |
| RDS PostgreSQL (both instances) | AWS managed key `aws/rds` | Your key |
| RDS master secrets, JuiceFS secret | AWS managed key `aws/secretsmanager` | Your key |
| ElastiCache (both caches) | The ElastiCache default key | Your key |
| EKS Kubernetes Secrets | EKS default envelope encryption, with an AWS owned key | Your key |
| EKS and RDS log groups | CloudWatch Logs default encryption | Your key |
| Node disks and SmithDB volumes | The account's default EBS key (`EbsKmsKeyArn` blank) | Your key, if you set `EbsKmsKeyArn`. For the SmithDB volumes, also add the `kmsKeyId` line in DEPLOY.md step 8. |

Bring a key only if your security policy requires a key that you own. With AWS managed keys, you cannot change the
key policy, and you cannot share encrypted RDS snapshots with another account.

**Decide before the first deployment.** RDS and ElastiCache cannot change keys in place: you must snapshot and
restore, or rebuild. EKS cannot change its Secrets key. S3 uses a new key for new objects only.

### Data key (`DataKmsKeyArn`)

Your key encrypts every row in the table above except the node disks. The key must be:

- A symmetric encryption key (`SYMMETRIC_DEFAULT`, key usage `ENCRYPT_DECRYPT`), enabled.
- In the **same account and region** as the stacks. The deployer policy grants keys in this account and region
  only, and the workload roles get the key through IAM policies.
- In the parameter file, so that the IAM, base and cluster stacks all get it. The IAM stack grants that key to
  the workload roles. The base and cluster stacks encrypt with it.

Its key policy needs two statements:

1. The standard statement that lets IAM policies in the account grant use of the key
   (`"Principal": { "AWS": "arn:aws:iam::<AccountId>:root" }`, `kms:*`). New keys get it by default. The deployer
   and the workload roles depend on it.
2. A statement for the encrypted log groups. Only a key policy can grant this:

```json
{
  "Sid": "CloudWatchLogsForLangSmithLogGroups",
  "Effect": "Allow",
  "Principal": { "Service": "logs.<Region>.amazonaws.com" },
  "Action": ["kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:Describe*"],
  "Resource": "*",
  "Condition": {
    "ArnLike": {
      "kms:EncryptionContext:aws:logs:arn": [
        "arn:aws:logs:<Region>:<AccountId>:log-group:/aws/eks/<Prefix>/cluster",
        "arn:aws:logs:<Region>:<AccountId>:log-group:/aws/rds/instance/<Prefix>-*"
      ]
    }
  }
}
```

If your key policy cannot include statement 1, name these principals in it instead:

| Principal | Actions | Why |
|---|---|---|
| The infra deployer: the service role `cfn-<Prefix>-infra`, or the deployer itself if direct | `kms:DescribeKey`, `kms:CreateGrant`, `kms:Encrypt`, `kms:Decrypt`, `kms:GenerateDataKey*` | EKS, RDS, ElastiCache, S3 and Secrets Manager use the key on the deployer's behalf when they create resources |
| `<Prefix>-app-pod`, `<Prefix>-smithdb-pod`, `<Prefix>-sandbox-host-pod` | `kms:Decrypt`, `kms:GenerateDataKey`, with `kms:ViaService` = `s3.<Region>.amazonaws.com` | Read and write their buckets |
| The admin who does DEPLOY.md step 8 | `kms:Decrypt`, with `kms:ViaService` = `secretsmanager.<Region>.amazonaws.com` | Read the RDS master secrets and the JuiceFS secret |

Stack deletion keeps the buckets, snapshots and secrets that use the key. Do not disable or delete your key while
any of them exist.

### Node volume key (`EbsKmsKeyArn`)

The same rules apply: symmetric, same account and region, in the parameter file (the IAM stack and the cluster stack
both get it). This also applies to a customer managed default EBS key. Auto Scaling starts the nodes, so the key
policy must let its service-linked role use the key. If it does not, the node groups fail with instances that never
start:

```json
{
  "Sid": "AutoScalingUseForNodeVolumes",
  "Effect": "Allow",
  "Principal": { "AWS": "arn:aws:iam::<AccountId>:role/aws-service-role/autoscaling.amazonaws.com/AWSServiceRoleForAutoScaling" },
  "Action": ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:DescribeKey", "kms:CreateGrant"],
  "Resource": "*"
}
```

The IAM stack uses `EbsKmsKeyArn` to let the EBS CSI driver role encrypt persistent volumes with the key.

## Customize

### Production Helm values

`helm/values-prod.yaml` holds the Helm values for production. Use it with `params/prod.json` (DEPLOY.md step 11).
It sets:

- **SmithDB in cluster mode**, with its cache on the local NVMe of the SmithDB nodes, and autoscaling limits
  that fit `SmithdbMaxSize`. See [Sizing](#sizing).
- **2 frontend replicas.** The chart already runs 2 or more replicas of `backend`, `platformBackend` and
  `ingestQueue`.
- **PodDisruptionBudgets** (`minAvailable: 1`) on these four components. When the Cluster Autoscaler or a node
  upgrade deletes a node, one replica of each component continues to run. Do not enable one on a component with 1
  replica. The node cannot drain.

To scale a component with its CPU load, add `autoscaling.hpa`. The `metrics-server` add-on supplies the metrics.
Each LangSmith replica requests 1 CPU and 2 GiB of memory. Make sure that `GeneralMaxSize` gives space for the
maximum replicas.

```yaml
backend:
  autoscaling:
    hpa:
      enabled: true
      minReplicas: 2
      maxReplicas: 10
```

### Ingress: ALB and Envoy Gateway

The default matches LangChain's Terraform module: an internal ALB that sends traffic to Envoy Gateway.

| | `EnableEnvoyGateway=true` (default) | `EnableEnvoyGateway=false` |
|---|---|---|
| ALB target | Envoy proxy pods, HTTP port 10080, health check `/` (codes 200-404) | LangSmith frontend pods, HTTP port 8080, health check `/health` |
| The internal security group allows from the ALB | Port 10080 | Port 8080 |
| Routing in the cluster | Gateway and HTTPRoutes | The frontend sends API requests to the backend |
| Helm side installs | Envoy Gateway, a `Gateway`, chart values `gateway.enabled=true`, `frontend.service.type=ClusterIP` | `frontend.service.type=ClusterIP` |

With `CreateLoadBalancer=true`, the ALB has these settings:

- HTTPS on port 443 with `CertificateArn` and a TLS 1.3/1.2 post-quantum policy. With `FipsMode=true`, it uses
  the FIPS version of the policy.
- HTTP on port 80, which redirects to 443.
- An idle timeout of 3600 seconds, because LangSmith streams responses.
- One IP target group (`TargetGroupArn`), with the settings in the table above.

With Envoy Gateway on, the `TargetGroupBinding` points to the Envoy proxy Service. By default, Envoy Gateway
creates that Service as type `LoadBalancer`, and the AWS Load Balancer Controller then creates an extra NLB.
The `EnvoyProxy` resource in [DEPLOY.md, step 10](DEPLOY.md#step-10-install-the-cluster-add-ons) prevents this. It
makes the Service type `ClusterIP`, with the fixed name `langsmith-envoy` that the binding uses.

### Without the stack's ALB

Set `CreateLoadBalancer=false`, and leave out `CertificateArn` and `AlbSubnetIds`. The cluster stack then creates no
ALB, ALB security group, target group, listener or DNS record. Users reach LangSmith through an entry point that you
supply. Select one case:

| Case | `ExistingAlbSecurityGroupId` | What the stack adds |
|---|---|---|
| Your own ALB, in this VPC | Your ALB's security group | A rule on the internal group: your ALB to the nodes on 10080 (or 8080). Only if the base stack created the internal group. |
| Another entry point (for example an NLB, a load balancer in another VPC, or a proxy), or you manage all rules | Blank | Nothing. You open the path from your entry point to the nodes yourself. |

In both cases, set `EnableEnvoyGateway` to match the target. The entry point must:

- [ ] Send HTTP to the pod IP addresses: port 10080 with health check `/` and codes 200-404 (Envoy), or port 8080
      with health check `/health` and code 200 (frontend). Use an `ip` target group in this VPC.
- [ ] End TLS with your certificate. We recommend an idle timeout of 3600 seconds, because LangSmith streams
      responses.
- [ ] Have a `TargetGroupBinding` on the Helm side, so that the AWS Load Balancer Controller keeps the pod IP
      addresses in your target group. Use the one in [DEPLOY.md, step 10](DEPLOY.md#step-10-install-the-cluster-add-ons)
      item 5, with the ARN of your target group. The ALB controller role can register targets in any target group.
      An entry point without an AWS target group needs another way to reach the Envoy Service.

### Certificates

- **At the ALB (default).** Put an ACM certificate in `CertificateArn`. The ALB ends the TLS connection. Traffic
  from the ALB to the pods is HTTP inside the VPC.
- **At Envoy Gateway also (optional, Helm side).** The Gateway listener reads a Kubernetes TLS Secret
  (`certificateRefs`). Create that Secret with `kubectl create secret tls`, or issue the certificate with
  cert-manager and an AWS Private CA issuer. A tool that reads AWS, such as External Secrets Operator, needs its own
  Pod Identity role, which you add to `templates/iam.yaml`. The ALB target group must then use HTTPS, so you must
  use your own ALB (see [Without the stack's ALB](#without-the-stacks-alb)).

### Turn sandboxes on or off

Sandboxes are on by default. Two settings control them, and they must match:

| Where | On (default) | Off |
|---|---|---|
| Parameter file, cluster stack | `EnableSandboxes=true` | `EnableSandboxes=false` |
| `build/values.yaml` (DEPLOY.md step 9) | `sandboxes.enabled: true` | `sandboxes.enabled: false` |

With `EnableSandboxes=false`, the cluster stack does not create the sandbox node group, the JuiceFS cache, its
security group or the sandbox bucket. The IAM stack still creates the sandbox roles. Nothing uses them.

**Before the first deployment, with sandboxes off,** skip these items in DEPLOY.md:

- Row E of the network table (the JuiceFS cache).
- Step 8 item 6 (the Secret `juicefs-config`).
- Step 12 item 5 (the test sandbox).

**Turn sandboxes off after the installation.** Every existing sandbox stops. Do the steps in this sequence, so that
the sandbox pods stop before the stack deletes their nodes and cache:

1. Set `sandboxes.enabled: false` in `build/values.yaml`, and run the `helm upgrade` command of DEPLOY.md step 11.
2. Set `EnableSandboxes=false` in the parameter file, and deploy the cluster stack:
   `scripts/deploy.sh cluster params/<Prefix>.json`.
3. Delete the Secret that nothing uses now: `kubectl -n langsmith delete secret juicefs-config`.

The sandbox bucket stays, with its data (`DeletionPolicy: Retain`). If you do not need the data, empty the bucket
and delete it.

**Turn sandboxes on after the installation:**

1. If the sandbox bucket of an earlier deployment exists (`<Prefix>-<AccountId>-<Region>-sandbox`), empty it and
   delete it. The name is fixed, so the stack fails with `already exists` while the bucket exists.
2. Set `EnableSandboxes=true` in the parameter file, and deploy the cluster stack:
   `scripts/deploy.sh cluster params/<Prefix>.json`.
3. On the admin machine, create the Secret `juicefs-config`. Make a private folder, do DEPLOY.md step 8 item 6,
   then delete the folder:

   ```bash
   umask 077; d=$(mktemp -d)
   # The commands of DEPLOY.md step 8 item 6
   rm -rf "$d"
   ```

4. Set `sandboxes.enabled: true` in `build/values.yaml`, and run the `helm upgrade` command of DEPLOY.md step 11.

### Sandbox service URLs

Sandboxes work without service URLs. A service URL (`*.<domain>`) connects to a port inside a sandbox. It needs a
wildcard DNS name and a certificate for `*.<domain>`. You can add it later, also after the Helm installation.

1. Get a certificate for `*.<domain>`. With the stack's ALB, change `CertificateArn` to a certificate for the
   hostname and for `*.<domain>`, and deploy the cluster stack again.
2. Set `SandboxServiceDomain`. With `PrivateHostedZoneId`, the cluster stack adds the `*.<domain>` DNS record to
   the ALB.
3. Send `*.<domain>` traffic to platform-backend, port 1986:
   - Envoy Gateway on: create an HTTPRoute for `*.<domain>` to platform-backend port 1986. The chart does not
     create this route for Gateway.
   - Envoy Gateway off: in `templates/cluster.yaml`, add a target group (IP, HTTP 1986) and an ALB listener rule
     for host `*.<domain>`. Add a rule to the internal security group for port 1986 from the ALB. Bind the target
     group to platform-backend.
4. Set `sandboxes.serviceUrlBaseUrl` in the Helm values.

### Restrict the buckets to your S3 endpoints

The buckets accept requests from any network path, if IAM allows the request. To accept only requests through
your S3 gateway endpoints, add a statement like this one to each bucket policy (`BlobBucketPolicy` and
`SmithdbBucketPolicy` in `templates/base.yaml`, `SandboxBucketPolicy` in `templates/cluster.yaml`):

```yaml
- Sid: OnlyThroughVpcEndpoints
  Effect: Deny
  Principal: "*"
  Action: "s3:*"
  Resource: [!GetAtt BlobBucket.Arn, !Sub "${BlobBucket.Arn}/*"]
  Condition:
    StringNotEquals: { "aws:SourceVpce": ["vpce-0123456789abcdef0"] }
    ArnNotLike: { "aws:PrincipalArn": ["arn:aws:iam::111122223333:role/cfn-lsprod-infra"] }
```

The `ArnNotLike` list must include the deployer (or the CloudFormation service role) and any administrator. If it
does not, they cannot change or delete the bucket.

### Pin an add-on version

The EKS add-ons have no version parameter. EKS installs its default version for the cluster version. To pin a
version, add `AddonVersion` to that `AWS::EKS::Addon` in `templates/cluster.yaml`. To list the versions:

```bash
aws eks describe-addon-versions --kubernetes-version 1.36 --addon-name vpc-cni \
  --query 'addons[0].addonVersions[].addonVersion'
```
