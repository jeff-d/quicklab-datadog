<!--
This file is part of QuickLab, which creates simple, observable labs.
https://github.com/jeff-d/quicklab

SPDX-FileCopyrightText: © 2025 Jeffrey M. Deininger <9385180+jeff-d@users.noreply.github.com>
SPDX-License-Identifier: AGPL-3.0-or-later
-->

| Tests | [ ![ test ](https://github.com/jeff-d/quicklab-datadog/actions/workflows/test.yaml/badge.svg?event=push) ](https://github.com/jeff-d/quicklab-datadog/blob/main/.github/workflows/test.yaml) [ ![ integration ](https://github.com/jeff-d/quicklab-datadog/actions/workflows/integration.yaml/badge.svg?branch=main) ](https://github.com/jeff-d/quicklab-datadog/blob/main/.github/workflows/integration.yaml) |
| ----- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |

# quicklab-datadog

Connects a [QuickLab](https://github.com/jeff-d/quicklab) lab to Datadog. It integrates the lab's AWS account, installs and configures the Datadog Agent on the lab's servers and in its EKS cluster, collects AWS logs through the Datadog Forwarder, and can run BYOC Logs, Datadog's log management in your own cloud, in the cluster.

## What it creates

- Datadog API and application keys, each stored in Secrets Manager (`main.tf`).
- The Datadog AWS integration: a cross-account IAM role, its external ID, and the integration's metrics, resources, logs and traces settings (`aws-integration.tf`).
- Cloud Cost Management: a CUR 2.0 export with its S3 bucket, and the Datadog Cloud Cost Management configuration (`costmanagement.tf`).
- The Datadog Forwarder Lambda function and the log subscriptions for `autosubscribe_log_sources` (`forwarder.tf`), plus a regional CloudTrail trail and its S3 bucket when `"cloudtrail"` is one of them (`cloudtrail.tf`).
- With `create_server` and `observability_collector = "ddagent"`: the Agent on the Linux and Windows servers, installed through SSM, and a monitor and a Fleet Automation workflow that turn on log collection (`agent.tf`).
- With `cluster_enabled` and `observability_collector = "ddagent"`: the Datadog Operator and a `DatadogAgent` for the cluster (`kubernetes.tf`).
- With `cluster_enabled` and `enable_byoc_logs`: BYOC Logs, which is a Helm release, a PostgreSQL metastore on RDS, an S3 bucket, a Pod Identity association and a secret that holds the ingress endpoint (`byoc-logs.tf`).

## Usage

```hcl
module "datadog" {
  source = "git::https://github.com/jeff-d/quicklab-datadog.git?ref=v1.0.0"

  datadog_site = "datadoghq.com"
  prefix       = "quicklab"
  uid          = "ab12"
}
```

`prefix`, `uid` and `datadog_site` are the required inputs. `prefix` and `uid` name every resource (`<prefix>-<uid>-…`), and neither accepts `null`, so a missing one is reported as a missing variable instead of failing inside a resource. The servers and cluster are the caller's: pass `create_server`, `server_os`, `cluster_enabled` and `cluster_name` to turn on the matching resources, and the reference-carrier variables under `variables.tf` below to order the module against the caller's cluster.

## Prerequisites

- Terraform 1.12 or later and the `aws` (6.28 or later), `datadog` (4.16), `helm` (3.1), `http` (3.0), `local` (2.5) and `random` (3.7) providers; the `provider.tf` section below says where the floors come from. The caller configures the `aws` and `datadog` providers; the `datadog` provider needs an API key and an application key (see `provider.tf` below).
- On the machine that runs Terraform: `bash`, the `aws` CLI signed in to the lab's account, `kubectl` with the cluster's kubeconfig at `~/.kube/<cluster_name>`, `jq` and `curl`. The module's `local-exec` provisioners run them.

## Inputs

| Name | Description | Type | Default | Required |
| --- | --- | --- | --- | --- |
| `prefix` | Prefix of every resource name the module creates, as `<prefix>-<uid>-…`. | `string` | `null` | no |
| `uid` | QuickLab Lab ID, the second part of every resource name. | `string` | `null` | no |
| `vpc_id` | ID of the VPC hosting BYOC Logs. Only read when `cluster_enabled` and `enable_byoc_logs` are both true; omit otherwise. | `string` | `null` | no |
| `create_server` | Whether the caller creates QuickLab servers. Gates the module's server resources, together with `server_os`. | `bool` | `false` | no |
| `server_os` | Operating systems of the QuickLab servers: `linux` and/or `windows`. | `list(string)` | `[]` | no |
| `cluster_name` | Name of the EKS cluster to integrate with Datadog. Set to null (or omit) when no QuickLab cluster is provisioned. | `string` | `null` | no |
| `cluster_enabled` | Whether the caller's Cluster component is enabled. Gates the module's cluster resources. Pass the caller's `create_cluster`, not a value derived from `cluster_name`, which is unknown until apply (see the readme). | `bool` | `false` | no |
| `kubeconfig_ready` | Reference carrier, never read: orders `helm_release.datadog_operator`, `helm_release.byoc_logs` and `terraform_data.byoc_logs_secrets` after the Cluster component writes its kubeconfig (see the readme). | `any` | `null` | no |
| `lbc_ready` | Reference carrier, never read: orders `terraform_data.byoc_logs_secrets` after the Cluster component's aws-load-balancer-controller release, so the controller outlives the BYOC Logs release on destroy (see the readme). | `any` | `null` | no |
| `karpenter_ready` | Reference carrier, never read: orders `terraform_data.byoc_logs_secrets` after the Cluster component's Karpenter NodePool and EC2NodeClass. Null when the cluster is disabled or `cluster_autoscaler` is not `karpenter` (see the readme). | `any` | `null` | no |
| `datadog_site` | Datadog site parameter in domain form (e.g. datadoghq.com), not the region code (e.g. US1). Reference: https://docs.datadoghq.com/getting_started/site/#access-the-datadog-site | `string` |  | yes |
| `integration_role_name` | Name of the cross-account IAM role for the Datadog AWS integration. The default name gets the `<prefix>-<uid>-` prefix; any other name is used as given. | `string` | `"DatadogIntegrationRole"` | no |
| `cloud_resource_tags` | Tags added to every AWS resource. | `map(string)` | `{}` | no |
| `datadog_tags` | Tags added to every Datadog resource and to collected telemetry. A server Agent takes them only when it is installed, from the tags its install association was created with; see "A server Agent's host tags are set at install". | `map(string)` | `{}` | no |
| `autosubscribe_log_sources` | Log-ready AWS services to subscribe automatically to the Datadog Forwarder Lambda function. Names outside Datadog's list (`aws_logs_services` of the `datadog_integration_aws_available_logs_services` data source) are dropped silently. | `list(string)` | `[]` | no |
| `observability_collector` | The collector on QuickLab servers: "ddagent" (the Datadog Agent, installed by this module) or "otelcol" (the OpenTelemetry Collector, installed by the caller). | `string` | `"ddagent"` | no |
| `apm_instrumentation_namespaces` | Namespaces single-step instrumentation injects into when `enable_single_step_instrumentation` is true. Empty (the default) instruments the whole cluster. | `list(string)` | `[]` | no |
| `enable_single_step_instrumentation` | Whether the Datadog Agent injects APM tracer libraries into pods (single-step instrumentation), and the Operator installs the CSI driver that mounts them. Needs the cluster and the `ddagent` collector. | `bool` | `false` | no |
| `enable_byoc_logs` | Whether to enable BYOC Logs, Datadog's log management in your own cloud. It runs in the cluster, so it requires `cluster_enabled`. | `bool` | `false` | no |
| `byoc_logs_retention` | Days to retain logs in the BYOC Logs index, in both its retention settings and the S3 bucket's lifecycle rule. Must be positive. | `number` | `7` | no |
| `enable_cloud_security` | Whether to enable Datadog Cloud Security products. | `bool` | `false` | no |

## Outputs

| Name | Description |
| --- | --- |
| `agent_endpoints` | IPv4 ranges of the endpoints the Agents send data to, from Datadog's published IP ranges. |
| `org_name` | Name of the Datadog organization the credentials belong to. |
| `org_id` | ID of the Datadog organization. |
| `org_public_id` | Public ID of the Datadog organization. |
| `forwarder_bucket_name` | S3 bucket where the Forwarder saves failed deliveries. |
| `byoc_logs_db_password` | Password of the BYOC Logs database. Sensitive. |
| `byoc_logs_ingress_endpoint` | DNS name of the BYOC Logs Ingress ALB. |
| `byoc_logs_indexer_endpoint` | Internal Kubernetes service endpoint of the BYOC Logs indexer. |

## Security notes

The module is for short-lived labs, so some controls a long-lived account would want are off on purpose. Datadog's IaC scanner reports them; they are accepted:

- **Keys are per lab.** Every API and application key is minted for the lab and revoked at destroy, and application keys carry the permissions of the user whose credentials the caller supplied until `scopes` are set.
- **Buckets have no access logging or versioning.** The CloudTrail, CUR and Forwarder buckets hold a few days of lab data with `force_destroy = true` and expire it (one day for CloudTrail, four for CUR); versioning would only add noncurrent versions to delete.
- **Secrets use the AWS-managed key, not a customer-managed one.** They are deleted with the lab (`recovery_window_in_days = 0`), and a customer-managed key would add a key whose own deletion waits at least seven days.
- **The Forwarder's resources are as its module makes them.** Its log group has no customer-managed KMS key (CloudWatch Logs encrypts at rest by default, and a customer-managed key would add a key to delete), its Lambda has no X-Ray tracing, and the function has no reserved concurrency: a cap of 10 fails the apply in an account whose Lambda quota is low (a new account's total can be 10, and Lambda keeps 100 unreserved), so it stays the commented `reserved_concurrency` line in `forwarder.tf` for a caller who wants it. Its S3, SNS and EventBridge invoke permissions name `source_account` but no `source_arn`, because which buckets, topics and rules deliver to the Forwarder depends on what the caller subscribes, so any of those in the lab's account can invoke it; the CloudWatch Logs permission is limited to the account's log groups. The module's bucket, log group and secret findings about logging, versioning and KMS are the accepted ones above. The scanner's "resource not using tags" and "Team tag missing" entries for its resources are noise: the module tags them through its `tags` input, which `forwarder.tf` sets.
- **The BYOC Logs database is a throwaway.** It has no backups (`backup_retention_period = 0`) and exports no logs to CloudWatch (`enabled_cloudwatch_logs_exports` is unset). The scanner's "CA certificate identifier is outdated" doesn't apply to what the module creates today: an instance gets the RDS module's default, `rds-ca-rsa2048-g1`, which was the current default for new instances when checked (2026-12-23), with a certificate valid for a year from creation. If AWS changes the default, the module's `ca_cert_identifier` input is the lever.
- **The CloudTrail trail is regional, unencrypted with a customer key, and has no Insights or CloudWatch Logs delivery** (see `cloudtrail.tf` below).
- **The install document takes the API key as a plain parameter** (see `agent.tf` below).

# Terraform Implementation Details

Why the configuration is shaped the way it is, file by file. There is a section for each file that needs one; a file without a section, such as `outputs.tf`, keeps only section headers and short notes in its code.

This module is consumed by [QuickLab](https://github.com/jeff-d/quicklab) as `module.datadog`, pinned to the `v1.0.0` tag (`?ref=v1.0.0`), which moves with every change to this module, so a change reaches a lab only once it is pushed, the tag is moved, and the lab runs `terraform get -update`. How the two are wired together (what QuickLab passes to the reference-carrier variables, and why) is in QuickLab's readme under "Terraform Implementation Details / Datadog". What follows is this module's own internals.

Where an ordering or a value is not recoverable from reading a resource in isolation, the code carries a one-line marker pointing back here, in the form `# see readme.md "Terraform Implementation Details / <file>"`. Treat those markers as load-bearing.

## agent.tf

### Server log collection is split between Fleet Automation and SSM

Fleet Automation can write the Agent's configuration files but nothing else on the host, and it rejects `logs_dd_url` (as of August 2026). So the work is split three ways. The workflow fired by the "New Datadog Agent Installed" monitor sends one deployment with two config operations: `logs_enabled` in `datadog.yaml`, and a `conf.d/logs.d` file with the same sources the otelcol server collects. Those are journald, the audit log (service and source `linux-audit-logs`, which the Linux Audit Logs pipeline matches on) and `dnf.log`. `dnf.log` is read from the beginning, because the Agent starts after dnf has run at boot. Keeping both operations in one deployment also means a later deployment can't drop one of them. An SSM association gives `dd-agent` read access, by adding it to `systemd-journal` and setting auditd's `log_group = dd-agent`, which also covers rotated audit logs. auditd refuses `systemctl restart`, so the association restarts it with `service auditd restart`. With BYOC Logs, a second association points `logs_dd_url` at its internal load balancer. Both associations wait for the install association to create the Agent's unit, since on a new instance all of them start at boot in no fixed order.

On a server that still ran an OpenTelemetry Collector after a switch from `"otelcol"`, Fleet listed the collector on the host and its config deployments failed with "No packages were eligible for update" (tested 2026-10-30). The same deployment succeeded on a fresh server, and QuickLab now replaces the server when `observability_collector` changes.

### The install script points the Agent at BYOC Logs

`AWS-RunShellScript` takes no environment block, so Terraform interpolates the load balancer's DNS name into the command. The script waits up to 10 minutes for the install association to create the Agent's systemd unit (on a new instance both associations start at boot in no fixed order), then creates `/etc/datadog-agent/environment` if it is missing (`sed -i` fails on a missing file and the installer may not have created it yet), deletes any `DD_LOGS_CONFIG_*` lines with `sed` and appends three settings: `DD_LOGS_CONFIG_LOGS_DD_URL`, `DD_LOGS_CONFIG_FORCE_USE_HTTP` and `DD_LOGS_CONFIG_EXPECTED_TAGS_DURATION` (BYOC Logs needs the Agent to add the host tags up front, which Datadog's SaaS intake does after ingestion), and restarts the Agent. The delete makes the write idempotent: appending alone adds duplicate lines each time the association re-runs. The URL carries `http://` and `:80` because the load balancer has no 443 listener, and without a scheme the Agent defaults to TLS and never ingests. The provider passes each parameter as a single-element list, so a `jsonencode`d list arrives as one literal command; a newline-joined string runs as a script.

### The install document takes the API key as a plain parameter

`aws_ssm_association.server_install` passes the `agent-installation` API key as the `apikey` parameter of Datadog's `datadog-agent-installation-<os>` document, so anyone who can read the association or its execution history can read the key. Datadog's own EC2 instrumentation avoids that by storing the key in Secrets Manager and passing only the secret's ARN, but the install document documents no such parameter, and a module-owned document that read the key through the instance role would need `secretsmanager:GetSecretValue` added to the caller's server role, which the module does not own. The key is minted for the lab and revoked at destroy, which bounds the exposure, so the module keeps the parameter and documents the limit.

### A server Agent's host tags are set at install

`aws_ssm_association.server_install` passes `datadog_tags` as the install document's `tags` parameter, and Datadog's installer writes them into `datadog.yaml` only when it creates the file. With a config already there it prints "Keeping old datadog.yaml configuration file" and changes nothing; with `DD_UPGRADE` set, which the document doesn't pass, its tag step still edits only a commented `# tags:` line, so it can't change tags that are already set. A change to `datadog_tags` therefore never reaches an installed server's Agent. What it does do, in a test on one server (2026-12-28): the AWS integration's `account_tags` come from `datadog_tags`, so Datadog shows the new value as a host tag next to the Agent's old one (`dd_test:2` beside `dd_test:1`), and a tag removed from `datadog_tags` stays on the Agent; the monitor, the workflow, the Forwarder's tags and the other Datadog resources update as usual. The same test showed the install association updating in place and running again on every such change, which restarted the Agent for no effect on its tags, so the association now has `ignore_changes` on its `tags` parameter: a change to `datadog_tags` leaves the server alone (checked on a plan of the resource's shape, not on a live server). The API key isn't ignored, so rotating it still replaces the association. A `terraform_data` resource that replaced the association on a tag change was removed for the same reason: the Agent kept its config either way.

Tags the instance has as AWS tags (`cloud_resource_tags`, which QuickLab fills from the caller's `additional_tags`) do follow Terraform: the AWS integration collects them, and an added, a changed and a removed tag each showed as a host tag in Datadog about three minutes after the apply, with no Agent involved. To retag a server, change its AWS tags. The price of ignoring the parameter is that the association keeps the tags it was created with, so a server installed later, whether it replaces one or is added, gets those tags and not the current `datadog_tags`. To give it the current ones, replace the association in the same apply (`-replace` on `aws_ssm_association.server_install["linux"]`), which runs the install again on any server still there (the installer keeps its config and restarts the Agent); to retag the Agent itself, replace the association and the server. The cluster's Agents aren't affected: `global.tags` is in the `DatadogAgent` manifest, which Terraform updates and the Operator rolls out.

Two ways to change an installed Agent's tags were tried and not adopted. `DD_TAGS` in `/etc/datadog-agent/environment`, set by a second association, carried an added, a changed and a removed tag to a running Linux Agent in under a minute, but it covers Linux only and an environment variable replaces the file's `tags`, so a Fleet deployment couldn't set them. A Fleet Automation configuration policy through the API was accepted and never applied (in 74 minutes). Configuration policies are in Preview, and a `datadog_fleet_config_policy` resource for the provider is in review ([terraform-provider-datadog#4887](https://github.com/DataDog/terraform-provider-datadog/pull/4887)); they are the route to revisit.

### The Fleet workflow runs on an install event, not on a schedule

The monitor fires when an Agent install event appears, and its query groups by hostname, so each new host starts its own workflow run with that host's name. It sets `evaluation_delay = 0` and missed nothing in a lab on 2026-12-23: the Agent package was installed at 14:30:15 UTC, the monitor detected the install event at 14:31:50, the workflow succeeded at 14:33:24, and the Agent's `datadog.yaml` carried the Fleet patch (including `process_config.process_collection.enabled`, which Fleet accepts) at 14:33:57. An earlier version ran the workflow every 30 minutes instead, which worked but was crude and costly: a Fleet Automation deployment takes about 4 minutes for one Agent and 8 for two, and every workflow execution counts toward the Datadog bill even when no Agent needs the change. The module deliberately doesn't uninstall the Agent on destroy (an uninstall association was written and never used, since the server goes with the lab) and doesn't set the Agent's hostname at install (a lookup of the Linux instance for the install document's `hostname` parameter was written and never used, so the Agent's own detection decides).

### The config workflow's hostname input has no default

The monitor triggers the workflow with the new Agent's hostname, and the Fleet deployment's `filter_query` targets that host. The input has no default, so a trigger that omits it fails instead of deploying to a placeholder host name that matches nothing. Datadog enforces it: a run started through the API without the hostname ends as `Invalid inputs` and never reaches the deployment step, which a live lab confirmed. The contract test `the_config_workflow_requires_the_agent_hostname` pins that the input carries no `defaultValue`.

### One lab per Datadog org

The config workflow's name and handle (`manage-datadog-agent-config`) and the monitor's name are fixed, unlike every other Datadog resource, which is named `<prefix>-<uid>-…`. The module therefore supports one lab at a time per Datadog org. Datadog documents a workflow's handle as a unique identifier, so a second lab either fails to create its workflow or shares the first lab's; its monitor matches every Agent install in the org, and each match is a workflow run, which is billed; and destroying the first lab removes the handle the others use. The intent is one lab per org, so the module keeps the fixed names and documents the limit. Scoping the workflow, its handle and the monitor to the lab is tracked on a backlog card.

### The action connection

The workflow calls Datadog's API through `datadog_action_connection.datadog`, a Datadog connection built from the `workflow-automation` keys with `datacenter` set to `var.datadog_site`. Only the workflow uses it, so it exists only when a server Agent does (`local.server_agent`), like the workflow and the monitor; the keys themselves stay in every build because the Cloud Cost Management validator reads them from Secrets Manager. The HTTP request action takes that connection and adds the credentials to the request itself, so the step carries no authentication headers. It replaced an HTTP connection that needed a `token_auth` block with two secret tokens and three headers, and `ignore_changes = [http]` to hide a plan diff that never settled. The `datadog` connection type needs provider 4.16 or later.

Checked in a scratch run against a Datadog org on US1 before the swap: with `datacenter` set to the site parameter (`datadoghq.com`), a GET to `/api/v1/validate` through the connection succeeded, and the Fleet deployments call authenticated (Datadog answered 400, "No eligible hosts found matching the specified filter query", for a host that doesn't exist, rather than 401 or 403). No other site has been tried. To test it by hand, point a scratch workflow's HTTP request action at `https://api.<site>/api/v1/validate` with this connection.

### The deployment's `filter_query`

The Fleet deployment targets one host in one lab: `quicklab-id:{{ Trigger.this_quicklab_id }} AND hostname:{{ Trigger.datadog_agent_hostname }}`, both values from the monitor's message. Datadog documents `filter_query` as taking the Datadog query syntax, with examples such as `env:prod AND service:web` and `env:prod AND datacenter:us-east-1`; the endpoint answers 400 when the query matches no host eligible for the deployment, and `dry_run: true` resolves the targets without deploying anything. An earlier version of the code carried a note that a compound query can fail the workflow execution, with `quicklab-id:<id> AND -enabled_products:logs` as the failing example. Dry runs against a lab on 2026-12-23 explain it: negated terms are fine (`quicklab-id:<id> AND -env:prod` and `... AND NOT env:prod` returned 200), and the old example returned 400 "No Eligible Hosts" because the host already had logs enabled, so the query matched nothing. Any query that matches no eligible host fails the same way, which is also what an unknown hostname does.

## aws-integration.tf

### The external ID is minted before the integration

`datadog_integration_aws_external_id.this` is created here, rather than read back from `datadog_integration_aws_account`, so the cross-account role can exist before the integration does. Datadog validates the integration by assuming that role when the integration is created, and a role that doesn't exist yet gets the account recorded as "disabled or misconfigured", which later fails the Cloud Cost Management config's role-assumption and S3 access checks. An external ID that goes unused expires after 48 hours, so if an apply creates it, fails before the integration exists and isn't retried for two days, mint a new one:

```bash
terraform apply -replace='module.datadog[0].datadog_integration_aws_external_id.this'
```

## byoc-logs.tf

### The internal load balancer is open to the VPC, not the internet

BYOC Logs' internal ingress carries `alb.ingress.kubernetes.io/inbound-cidrs` set to the VPC's CIDR (`VPC_CIDR`, from `data.aws_vpc.quicklab`). Without it the load balancer controller opens port 80 to `0.0.0.0/0`, and an account guardrail (the `security-config-enforce` role) revokes any rule open to the internet within seconds, leaving the load balancer's security group with no inbound rules: nothing could reach BYOC Logs, so the Agents' logs had nowhere to go. A VPC-scoped rule is all the server, the gateway and the cluster need, and the guardrail leaves it alone.

### BYOC Logs takes logs from the Datadog Agent, not OTLP

The internal load balancer (HTTP on port 80) routes only Quickwit, Elasticsearch and Datadog-format (`/api/v2/logs`) ingest paths to the indexer, and the server's Agent sends to it with `DD_LOGS_CONFIG_LOGS_DD_URL`. Chart 0.5.6 also ships an optional OTLP `intake` component, off by default, whose container runs `pomsky-intake`, a program no published BYOC Logs image contains yet (`v0.1.35`, `cp-v0.1.36-rc1`, `edge`; tested 2026-10-30), so it stays off and OpenTelemetry collectors don't send to BYOC Logs (QuickLab's readme).

### The destroy waits for the Ingress through Helm

`helm_release.byoc_logs`'s uninstall waits until the Ingress is gone, and the Ingress goes only when the load balancer controller has deleted the ALB and cleared its finalizer. That is why the controller has to outlive the release (`lbc_ready`, see `variables.tf` below). In lab destroys on 2026-11-25 the ALB disappeared about 5 s into the uninstall and the Ingress when the uninstall returned (25 to 31 s). By the time `terraform_data.byoc_logs_secrets` is destroyed, the ALB, its target groups and its security group are gone, so its destroy provisioner deletes the two secrets its create step made, then waits up to 120 s for the release's pods to exit. Helm's uninstall does not wait for pods, and the indexer's termination grace period is what kept them around: the chart's default of 300 seconds, which lets splits in flight be published, left the indexer `Terminating` for about 5 minutes after the uninstall returned (lab destroy on 2026-11-29; 4 min 34 s in this resource on 2026-12-03), so the NodePool delete that follows timed out and failed the destroy. `templates/byoc-logs-values.tftpl` sets `indexer.terminationGracePeriodSeconds` to 30, because a lab's data is disposable, and the same destroy now takes 11 s in this resource (lab 21, 2026-12-19). The wait stays because it holds the NodePool delete back if the indexer is slow again, and it fails the destroy if the pods are still there after 120 s.

If a finalizer never clears, the uninstall fails at the release's `timeout` (600 s) and stops the destroy, so a leaked ALB can't pass silently. The namespace stays, empty, when only BYOC Logs is switched off; it goes with the cluster.

### Secrets Manager recovery windows are zeroed

`aws_secretsmanager_secret.byoc_logs_ingress_endpoint` sets `recovery_window_in_days = 0`, matching `module.datadog_secrets`. The 30-day default keeps a secret's name reserved after destroy, so rebuilding at the same `uid` fails with "already scheduled for deletion": a destroy that reports success but blocks the next apply, which single-shot destroy exists to rule out.

### RDS password character set

`random_password.byoc_logs_db` sets `override_special` explicitly: RDS rejects `/`, `@`, `"`, and space in `MasterUserPassword`. The value is separately `urlencode`d where it is composed into the metastore connection string.

### The database password is set by Terraform

`module.byoc_logs_db` sets `manage_master_user_password = false` and passes the password from `random_password.byoc_logs_db`. The metastore reaches the database through a connection string with the password embedded (`QW_METASTORE_URI`, in the `cloudprem-metastore-uri` secret), so Terraform has to know it. RDS refuses a password when it manages the master user password itself, and a managed password lives in a Secrets Manager secret that RDS creates and rotates, every seven days by default, which would leave the connection string stale within a week.

### BYOC Logs deregisters itself on destroy

BYOC Logs registers the cluster with Datadog's control plane when the searcher pods dial out over the reverse WebSocket (`CP_ENABLE_REVERSE_CONNECTION`). Neither `helm uninstall` nor deleting the namespace removes that registration: the chart (0.7.0, checked 2026-11-30) has only create-time jobs and no pre-delete hook. Destroyed labs used to leave "Inactive" rows on the BYOC Logs Clusters page (observed when the resource was added); the control plane doesn't expire them: a lab destroyed on 2026-12-19 with the deregistration removed from state still listed its registration as `reverse_inactive` nine days later (2026-12-28). `terraform_data.byoc_logs_deregister` exists only to carry a destroy-time provisioner that deletes the registration through the control plane's API.

The two `depends_on` edges look backwards because Terraform destroys dependents first. `helm_release.byoc_logs` depends on the resource, so the release is uninstalled first; the resource depends on `module.datadog_secrets`, so it runs before the secrets are deleted (`recovery_window_in_days = 0`) and, transitively, before the Datadog keys are revoked, since the secrets module consumes those keys. The destroy order is helm uninstall, deregister, secrets, Datadog keys. The resource is a create-time no-op.

A destroy-time provisioner may only reference `self`, so every value the script needs is carried in `triggers_replace`, but not the keys: that keeps credentials out of state, and a key rotation would otherwise replace the resource and deregister a live cluster. The script reads the `byoc-logs` API key and the `kubernetes-operator` application key from Secrets Manager at destroy time instead. It matches registrations by prefix rather than equality, because the control plane appends a suffix (for example `-7ef62641`) when a cluster id collides, so a destroy also sweeps up rows leaked by earlier applies of the same lab; the prefix is the lab's own cluster id, which is what makes the delete safe. `connection_status` is reported but never used to skip a delete, since right after the uninstall the control plane may not have timed out the connection yet. The endpoint is `/api/unstable/`, so every failure path warns and exits 0 instead of blocking the destroy. The script needs `jq`, already a de facto dependency of this repository.

### The load balancer is polled after the release

The load balancer controller creates the ALB asynchronously after `helm_release.byoc_logs` completes, and `data.aws_lb` has no built-in retry on "not found" ([terraform-provider-aws #40520](https://github.com/hashicorp/terraform-provider-aws/issues/40520)). A `local-exec` provisioner gated by `depends_on` is the HashiCorp-recommended workaround ([#26026](https://github.com/hashicorp/terraform-provider-aws/issues/26026)), so `terraform_data.byoc_logs_alb_exists` polls for the ALB by tag. It polls only for its existence: `dns_name` is assigned at creation, before the ALB is `active`, and nothing downstream needs more than the DNS name. It runs under bash for the reason given under `main.tf`.

### The service account uses Pod Identity

BYOC Logs reaches S3 through `aws_eks_pod_identity_association.byoc_logs`, not through IRSA, so the chart's `serviceAccount.eksRoleName` is left unset and the values template doesn't carry it.

### Two secrets are an interface for the caller

QuickLab's OpenTelemetry collectors read two of the module's secrets by name, not through Terraform values, and the module itself never reads either of them:

- `<prefix>-<uid>-datadog-api-key-agent-installation` holds the `agent-installation` API key (`module.datadog_secrets["api-key-agent-installation"]`). The Agent install uses the key directly, so only the collectors read it from Secrets Manager, for their `dd-api-key` header.
- `<prefix>-<uid>-byoc-logs-ingress-endpoint` (`aws_secretsmanager_secret.byoc_logs_ingress_endpoint`) holds the DNS name of the BYOC Logs load balancer as a bare host name: no scheme, port or path. The collector configuration builds `http://${secretsmanager:<name>}/v1/logs`. The install association for the server Agent only orders itself after this secret and reads the load balancer directly.

A collector resolves `${secretsmanager:<name>}` when it starts, so the caller writes only a name, built from `prefix` and `uid`, into its configuration at plan time, long before the load balancer exists, and neither the collectors nor their configuration depend on BYOC Logs having been applied. The cost is a contract spread over two repositories: the module and the caller each assemble the names by hand, the caller assumes the format of the endpoint, and the caller's gateway tasks may read only secrets named `<prefix>-<uid>-*`, so both names must keep that prefix. `tests/contract.tftest.hcl` pins both names, so a rename here fails a test instead of a lab. The recovery window is zero for both secrets, for the reason given under "Secrets Manager recovery windows are zeroed".

## cloudtrail.tf

### Bucket retention

The CloudTrail bucket expires objects after one day and the CUR bucket after four (`expiration { days = 1 }` and `{ days = 4 }`). They are cost safeguards for a lab, not settings, and they are unrelated to each other and to BYOC Logs: the module has no input for either. The CloudTrail bucket is a destination: an S3 notification hands each object to the Forwarder as it lands, so nothing has to stay. The CUR bucket is a source that Datadog reads on its own schedule, and Datadog documents no lifecycle for it; its docs say data can take 48 to 72 hours to appear after a complete report is generated, and S3 rounds an expiry up to the next midnight UTC, so four days outlasts that window. The BYOC Logs bucket is different because its expiry is coupled to the index: `byoc_logs_retention` (default 7 days) sets both the index's retention settings and that bucket's lifecycle rule, so the two can't disagree.

### Log file validation is on

`enable_log_file_validation` is free (CloudTrail charges nothing for it; the bucket holds one small digest file an hour). The digest files go to `CloudTrail-Digest/` in the same bucket, and Datadog's documented Forwarder setup for CloudTrail triggers on every new object in the bucket, so the digest files are forwarded as logs too, about one an hour (the Forwarder recognises the `cloudtrail-digest` name when it assigns the log source). Because the bucket expires objects after one day, validation can only cover the last day. It is on because it costs nothing and the trail is meant to look like a trail a customer would set up; to keep the digest files out of Datadog, set `exclude_at_match` on the Forwarder to `CloudTrail-Digest`.

### The trail is regional, without Insights, a customer key or CloudWatch Logs

The trail logs the lab's own region (`is_multi_region_trail = false`, with global service events included), which keeps it to the events the lab produces and costs nothing extra. It has no CloudTrail Insights: no Datadog feature needs them (Datadog ingests Insights events like any other CloudTrail event, and its Cloud SIEM setup uses plain management events), and AWS bills them per event analyzed for each type. It has no customer-managed KMS key, because the bucket expires its objects after a day and the key would also need `kms:Decrypt` for Datadog's role; S3's default encryption applies. It does not deliver to CloudWatch Logs, because Datadog reads the S3 bucket and CloudWatch delivery would add ingestion cost. Datadog's role gets what its CloudTrail setup documents for the bucket: `s3:GetObject`, `s3:GetBucketLocation` and `s3:ListBucket`, plus `cloudtrail:DescribeTrails` and `GetTrailStatus` on the trail. Versioning is off, so the version permissions are not granted.

### The trail bucket's policy is AWS's two statements plus the CUR bucket's TLS rule

`aws_iam_policy_document.trail_bucket_policy` holds the two statements AWS's CloudTrail documentation gives for a trail's bucket (read on 2026-12-30): `s3:GetBucketAcl` for `cloudtrail.amazonaws.com`, and `s3:PutObject` under `AWSLogs/<account>/` with `s3:x-amz-acl = bucket-owner-full-control`. Both statements also carry AWS's `aws:SourceArn` condition, which AWS calls a security best practice because it limits CloudTrail to writing for a named trail. The ARN is built from the trail's name (`local.trail_arn`), not read from `aws_cloudtrail.this`, because the trail depends on this policy and reading it back would be a cycle. The third statement is the same TLS rule as on the CUR bucket (any principal, `s3:*` on the bucket and its objects, when `aws:SecureTransport` is false; see "The CUR bucket policy comes from AWS's examples, plus a TLS rule" below). It denies only plain-HTTP requests, and CloudTrail and Datadog's role reach S3 through AWS SDKs, which use HTTPS by default (an inference, not documented for these callers). The integration suite asserts the rule is in the policy, that both Allow statements name this trail, and creates the trail, and CloudTrail checks the bucket policy when it creates a trail; the first log files arriving in the bucket, which no test checks, are the proof that delivery works. With both conditions in place a lab on 2026-12-30 created the trail and CloudTrail delivered log files with no delivery error.

## costmanagement.tf

### The export's query names every column

CUR 2.0 is a fixed format and nothing about it is being inferred. The query exists because AWS's `CreateExport` API requires a `QueryStatement`: per the [Data Exports query docs](https://docs.aws.amazon.com/cur/latest/userguide/dataexports-data-query.html), the console builds the SQL from the options you tick, while SDK and CLI callers write their own. Terraform is an SDK caller, so `local.cur_columns` reproduces the `SELECT` the console would have generated. The documented grammar names columns explicitly; `SELECT *` is not part of it.

Which columns to name comes from Datadog's [CCM AWS setup guide](https://docs.datadoghq.com/cloud_cost_management/setup/aws/), which does not enumerate columns either. It specifies content and delivery settings, and then states that all string-valued CUR columns are added as tags on cost metrics. So the rule is: set the table properties Datadog names, then select the complete schema those properties produce. Omitting a column only costs a tag. Regenerate the list with:

```bash
aws bcm-data-exports get-table --region us-east-1 \
  --table-name COST_AND_USAGE_REPORT \
  --table-properties '{"TIME_GRANULARITY":"HOURLY","INCLUDE_RESOURCES":"TRUE","INCLUDE_SPLIT_COST_ALLOCATION_DATA":"TRUE","INCLUDE_MANUAL_DISCOUNT_COMPATIBILITY":"FALSE"}' \
  | jq -r '.Schema[].Name'
```

That returns 127 columns. The baseline schema with both content options off is 115, and turning on the two Datadog requires adds exactly `line_item_resource_id` plus the eleven `split_line_item_*` columns.

### Content options are Datadog's, the rest are AWS's, and they are immutable

`INCLUDE_RESOURCES` and `INCLUDE_SPLIT_COST_ALLOCATION_DATA` are the two content options Datadog's docs require, and `TIME_GRANULARITY = "HOURLY"` is the granularity they ask for. Split cost allocation also needs AWS Split Cost Allocation opted in under Cost Explorer preferences. `INCLUDE_IAM_PRINCIPAL_DATA` (optional in the docs, scoped to user-level Bedrock allocation) and `INCLUDE_CAPACITY_RESERVATION_DATA` (not mentioned at all) are left off; enabling both would add four more columns. `INCLUDE_MANUAL_DISCOUNT_COMPATIBILITY = "FALSE"` and `BILLING_VIEW_ARN` are AWS-side requirements rather than Datadog ones — the Terraform resource requires every table configuration value once any is set, and the CUR table additionally requires a billing view.

On the delivery side, `PARQUET` satisfies the docs' "GZIP or Parquet" and `CREATE_NEW_REPORT` matches "create new report version"; `OVERWRITE_REPORT` is cheaper if the bucket's 4-day lifecycle is not enough, at the cost of departing from the documented setting. `SYNCHRONOUS` is the only value AWS accepts for `refresh_cadence`, and is what "refresh automatically" means in API terms.

Get the content options right on the first apply. AWS does not allow table configurations to change after an export is created, and the provider marks `table_configurations`, `name`, `format`, `compression`, and `output_type` as requiring replacement. `query_statement` is updatable in place, so the column list can be revised later without replacing the export.

### Report access is granted for the export, not a CUR definition

`aws_iam_policy.datadog_cur_access` scopes `s3:GetObject` to `<bucket>/<local.cur_prefix>/<export name>/*` and adds `bcm-data-exports:ListExports` and `GetExport`, which are what the validator's `EXPORT_LIST_PERMISSION_MISSING` and `EXPORT_GET_PERMISSION_MISSING` codes check. Those two actions already arrive with `DatadogAWSIntegrationPolicy-1` from the permissions data source, so restating them here is about keeping this policy self-contained. `cur:DescribeReportDefinitions` stays even though the legacy CUR is gone — Datadog's own CCM CloudFormation template still includes it.

The bucket policy names only `bcm-data-exports.amazonaws.com` and the `export/*` source ARN for this account. The legacy CUR's principal (`billingreports.amazonaws.com`), its `cur:` definition ARN and the bucket's ownership controls (which kept ACLs enabled for the legacy CUR's `bucket-owner-full-control` ACL) are gone, because Data Exports delivers through its service principal and the bucket policy instead of an ACL.

### The CUR bucket policy comes from AWS's examples, plus a TLS rule

The Allow statement is AWS's, merged from two of its published bucket policies (read on 2026-12-30): the Data Exports one (`bcm-data-exports.amazonaws.com`, `s3:PutObject`, conditions on `aws:SourceArn` for `export/*` and on `aws:SourceAccount`) and the legacy Cost and Usage Report one (`s3:GetBucketAcl` and `s3:GetBucketPolicy` on the bucket, which AWS uses to confirm the bucket still belongs to the account that set up the report). AWS's current Data Exports page lists only `PutObject`. This module keeps `GetBucketPolicy` and the wildcard region from its first version (2026-03-17, `41bdc46`, which had both principals) and dropped the legacy principal on 2026-12-11 (`157e6fe`). AWS warns that editing the policy can stop delivery, so the Allow statement is left as it is. Datadog documents no bucket policy: it reads the reports as its integration role, in the same account, through an identity policy (`s3:ListBucket`, `s3:GetObject` and the `cur:` and `bcm-data-exports:` read actions, which `aws_iam_policy.datadog_cur_access` mirrors), so the bucket policy never has to allow Datadog.

The Deny statement (any principal, `s3:*` on the bucket and its objects, when `aws:SecureTransport` is false) is S3's standard way to refuse requests that don't use TLS, and it doesn't touch the Allow. It denies nothing that uses TLS. That AWS's delivery and Datadog's reads do is an inference: both call S3 through AWS SDKs, which use HTTPS by default, but neither AWS nor Datadog documents it for these callers. What checks it: the integration suite creates the export after the policy, runs Datadog's validator (which reports `S3_BUCKET_NOT_ACCESSIBLE` when its role can't reach the bucket) and asserts that the policy carries the rule. Nothing checks the first delivered report, which the export produces some hours after it is created; that needs a lab left up until a report object appears in the bucket. The CloudTrail bucket's policy carries the same rule (see "The trail bucket's policy" under `cloudtrail.tf` above).

### The CCM config is gated on Datadog's own validator

Creating the CCM config immediately after the AWS integration races Datadog's Cloud Cost service, which has to see the new integration before it can assume the role and read the bucket. Under the legacy `datadog_aws_cur_config` resource that race had no read-only signal to wait on; it surfaced as a `BUCKET_ACCESS` failure about a second after the integration was created.

CUR 2.0 makes it observable. `POST /api/v2/integration/aws/validate_ccm_config` runs the same role-assumption and S3 checks and returns a structured `issues` list, so `terraform_data.datadog_ccm_config_ready` waits on a real condition instead of a sleep. It reads the `workflow-automation` API and application keys from Secrets Manager rather than taking them as module inputs, which keeps them out of state and matches how `byoc-logs.tf` does the same thing. `datadog_integration_aws_account_ccm_config` depends on this gate, so the gate must never list that resource in its own `depends_on`.

`datadog_integration_aws_account_ccm_config` is a subresource of the AWS account config (`/api/v2/integration/aws/accounts/{id}/ccm_config`), so its dependency on the integration is an attribute reference rather than a `depends_on`.

### Validator issue codes are classified, not treated alike

Only some of the validator's codes can clear on their own, so `local.ccm_validation_ignored_issue_codes` and `local.ccm_validation_terminal_issue_codes` split the [published enum](https://github.com/DataDog/datadog-api-client-go/blob/master/api/datadogV2/model_aws_ccm_config_validation_issue_code.go) three ways:

| Class | Codes | Behavior |
|---|---|---|
| Terminal | `BUCKET_NAME_INVALID_GOVCLOUD`, `S3_BUCKET_REGION_MISMATCH`, `TIME_GRANULARITY_INVALID`, `FILE_FORMAT_INVALID`, `INCLUDE_RESOURCES_DISABLED`, `REFRESH_CADENCE_INVALID`, `OVERWRITE_MODE_INVALID`, `QUERY_STATEMENT_INVALID` | Fail immediately. These describe the export's own settings, so polling would just burn five minutes on a config error. |
| Ignored | `S3_GET_PERMISSION_MISSING` | Reported as a warning, then treated as a pass. Datadog probes for objects AWS may not deliver for up to 24 hours; the code says nothing about whether the integration has propagated. |
| Everything else | `CREDENTIAL_ERROR`, `S3_LIST_PERMISSION_MISSING`, `S3_BUCKET_NOT_ACCESSIBLE`, `EXPORT_NOT_FOUND`, `EXPORT_LIST_PERMISSION_MISSING`, `EXPORT_GET_PERMISSION_MISSING`, `EXPORT_STATUS_UNHEALTHY` | Retried for up to five minutes. This is what propagation delay looks like. |

Non-200 responses are retried on the same budget, except 401 and 403: a 404 here is the race and must be retried, but bad keys never recover. If the validator endpoint changes — it is still marked unstable in Datadog's API clients — the fallback is a fixed sleep, since this is only a gate.

## forwarder.tf

### The Forwarder always sends to Datadog's SaaS

The logs the Forwarder carries (VPC flow logs, CloudTrail and the other autosubscribed AWS sources) go to Datadog's SaaS intake whether or not `enable_byoc_logs` is on, so BYOC Logs holds only the Agents' logs. A customer's BYOC Logs would also keep these logs in their own cloud; showing that here would need the Forwarder attached to the VPC, which is why that isn't done.

The module used to point the Forwarder at BYOC Logs when `enable_byoc_logs` was set (`dd_url` the load balancer's DNS name, `dd_port` `"80"`, `dd_no_ssl` `"true"`). That never delivered a log: the load balancer is internal and the Lambda runs outside the VPC, so every post timed out (seen in a lab on 2026-12-30). Attaching the Lambda to the VPC fixed delivery (its logs reached the BYOC Logs index in a lab on 2026-12-30) but costs more than it is worth for a lab:

- A Lambda keeps its network interfaces for minutes after it is deleted or leaves the VPC, so the Forwarder's security group took 21 to 22 minutes to delete, in a destroy and when BYOC Logs was turned off in place.
- Turning BYOC Logs off cut the Forwarder's delivery for 2 minutes 13 seconds (160 of 186 invocations errored), because Terraform updated the Lambda only after the database had finished destroying, two minutes after the chart and its load balancer were gone. Turning it on had no gap.
- Attaching an existing Lambda to a VPC whose subnets are created in the same apply fails the first apply with the AWS provider's "inconsistent final plan ... vpc_config: block count changed from 0 to 1" ([terraform-provider-aws #34913](https://github.com/hashicorp/terraform-provider-aws/issues/34913)), or, if its environment doesn't change, leaves the Lambda unattached; a second apply finishes it. With the subnets already in place one apply worked.

Pointing the Forwarder at the load balancer would also mean HTTP on port 80. The chart's internal ingress sets `alb.ingress.kubernetes.io/listen-ports: '[{"HTTP": 80}]'` for the `alb` ingress class, so the load balancer has no 443 listener, and given `dd_url` alone the Forwarder defaults to HTTPS on 443 and every post fails.

HTTPS is not an easy swap. A listener needs a certificate whose name matches the host the client requests, and the load balancer's own name (`*.elb.amazonaws.com`) can't get an ACM certificate because AWS owns that domain. An ACM-issued certificate needs a domain you control and DNS validation. Without a domain the only route is a self-signed certificate imported into ACM, which clients can't validate: the Forwarder's `dd_skip_ssl_validation` encrypts without verifying, and the Agent's `skip_ssl_validation` is a top-level setting that turns off certificate checking for all of its HTTPS connections. The result would be encrypted traffic with no server authentication, plus certificate renewal, on a load balancer already limited to the VPC's CIDR (see `byoc-logs.tf`). The in-cluster Agent doesn't use the load balancer at all: it sends to the indexer service over HTTP inside the cluster.

### Forwarded logs carry the lab's tags

`dd_tags` is `local.datadog_tags`, so logs that pass through the Forwarder carry `quicklab-id:<uid>` (and whatever the caller put in `datadog_tags`) the way the Agent's telemetry does, and one `quicklab-id` search covers both. Logs from S3 and CloudWatch also get the AWS tags of their source bucket or log group, added by Datadog's backend; that is how `quicklab-id` reaches logs from lab resources that carry the lab's tags, so `dd_tags` matters for logs whose source has none. The two can name the same reserved key (the caller's `Team` tag becomes `team`, as does `datadog_tags`' `team`), which gives the log the same value twice, not a conflict.

## kubernetes.tf

With `observability_collector = "ddagent"` (`local.cluster_agent`), this installs the Datadog Operator and a `DatadogAgent` rendered from `templates/DatadogAgent-deployment.tftpl`.

### The Forwarder module's 2.x line and its unnamed bucket

The module requests `~> 2.0` (2.2.0 when checked on 2026-12-30). 2.0.0 removed Step Functions tag enrichment, so `dd_fetch_step_functions_tags` is no longer set (`dd_step_functions_trace_enabled` stays); nothing in this module or in QuickLab creates a Step Functions state machine, so no lab loses anything by it. Every other input `forwarder.tf` sets still exists in 2.2.0.

`dd_forwarder_bucket_name` isn't set, so the module passes `bucket = null` and AWS generates a unique name for the bucket that holds failed deliveries. A fixed name (`<prefix>-<uid>-datadog-forwarder-<region>`) could collide after an interrupted destroy, a generated one can't, and the `forwarder_bucket_name` output reports the name from the module, so nothing else builds it. The module's other buckets use `bucket_prefix`; the BYOC Logs bucket still has a fixed name.

### The Operator and BYOC Logs charts float on the newest stable release

`local.datadog_operator_helm_chart_version` is the newest entry in `https://helm.datadoghq.com/index.yaml` (`data.http.datadog_helm_index`, shared with BYOC Logs) that isn't a prerelease, with no fallback. The floor is Operator 1.26, the first that manages the Datadog CSI driver, which single-step instrumentation's `csi` injection mode needs. Floating means a change to the `DatadogAgent` schema shows up at apply: Operator 1.31 removed `features.serviceDiscovery.networkStats`, and the API server rejected the old manifest under strict decoding.

`local.byoc_logs_chart_version` resolves the BYOC Logs chart the same way, from the `cloudprem` entries of the same index, with no fallback and no override variable (an earlier `byoc_logs_chart_version` input, with a stale fallback of 0.5.1, is gone). An index without a stable `cloudprem` entry fails the plan with Terraform's own index error, as it does for the Operator. The cost is the same as the Operator's: a chart that changes its values schema breaks the next apply with no code change here, and only a build that applies BYOC Logs would notice. The 2026-11-29 labs installed 0.7.0.

### Single-step instrumentation mounts its tracers through the CSI driver

`global.csi.enabled` (following the APM setting) has the Operator install the CSI driver, and `features.apm.instrumentation.injectionMode: csi` mounts the injector and tracer libraries through it instead of copying them in with an init container per language. The default, `auto`, kept init containers with the driver running (Cluster Agent 7.84.1), so `csi` is explicit. In init-container mode, pods with no detected language got all six libraries, and `datadog-lib-ruby-init` was killed with exit 137.

### The Agent's OTLP receiver takes logs too

Workloads single-step instrumentation can't trace send OTLP to the node Agent (`otlpGrpc`, `otlpHttp`). The `DatadogAgent` has no field for OTLP logs, so `override.nodeAgent.env` sets `DD_OTLP_CONFIG_LOGS_ENABLED`; without it the Agent answers OTLP logs with `Unimplemented`, and workloads that log only over OTLP have no logs at all.

The Cluster Agent's `DD_ADMISSION_CONTROLLER_AUTO_INSTRUMENTATION_PROFILING_ENABLED=auto` turns on Datadog's Continuous Profiler through single-step instrumentation ([Preview](https://docs.datadoghq.com/profiler/enabling/ssi/)): every process the webhook injects starts with `DD_PROFILING_ENABLED=auto`, and its tracer profiles the processes worth profiling (Java, .NET on x86_64, Node.js and Python), with no per-service setting. It's the `DatadogAgent` route Datadog documents for the Operator, which has no field for it.

Datadog's [Full Host Profiler](https://github.com/DataDog/datadog-agent/blob/main/cmd/host-profiler/deploy/bundled/operator.md) (Preview) runs as a `host-profiler` sidecar in the Agent DaemonSet, from the `agent.datadoghq.com/host-profiler-enabled` annotation, with its preview image (`local.datadog_agent_deployment.features.hostProfilerImage`, `registry.datadoghq.com/ddot-ebpf:7.81.0-preview-host-profiler-1.0`) set through `experimental.agent.datadoghq.com/image-override-config` and the container's eBPF capabilities, AppArmor, SELinux and resources (no requests; 500m CPU and 1 GiB limits) through `override.nodeAgent.containers`, as Datadog's guide requires for current Operator versions. It profiles every process on each node, whatever its language, and uploads native debug symbols, so the workloads single-step instrumentation doesn't trace (Go, Rust, C++, Envoy) have profiles too. Move the image tag when Datadog publishes a newer preview.

Because it's a preview, the `DatadogAgent` has no field for it (Operator 1.31's `spec.features` has `ebpfCheck`, an unrelated Agent check that reports on the host's eBPF programs, but nothing for profiling). So `features.hostProfiler` isn't rendered as a `features.<name>.enabled` value like the module's other flags: it gates the two annotations and the container override with `%{ if }` in `templates/DatadogAgent-deployment.tftpl`. Switch it to the usual pattern if the Operator adds a profiler feature.

`global.tags` carries `var.datadog_tags`, as the server Agents' install does. Besides tagging the nodes, it gives the Agent its default `env`: spans that arrive with no `env`, such as OTLP from an SDK that reports the pod rather than the node as its host (so no host tags apply) and sets no `deployment.environment.name`, otherwise get `env:none`.

### Most Agent features are on, including billed ones

With `observability_collector = "ddagent"`, the `DatadogAgent` for a cluster turns on: log collection for every container, live process and live container collection, process discovery, the eBPF checks for OOM kills and TCP queue length, APM profiling (`auto`) and the host profiler preview, App and API Protection (threat detection, software composition analysis and IAST), Network Performance Monitoring, Universal Service Monitoring, SBOM collection for container images and hosts, service discovery, Kubernetes events, the Orchestrator Explorer, Kubernetes State Metrics core, the admission controller, the external metrics server and Remote Configuration. Single-step instrumentation (APM injection) is off unless `enable_single_step_instrumentation` is set, and Cloud Security Misconfigurations and Workload Protection follow `enable_cloud_security`. Several of these are separately billed products, among them APM and profiling, App and API Protection, Network Performance Monitoring and Universal Service Monitoring, so an org without a trial or a contract covering them pays for a lab's use. The defaults are the demo set on purpose. They live in `local.datadog_agent_deployment.features` in `kubernetes.tf`, which the manifest template reads flag by flag; the module has no input to change them.

### The manifest's apply waits for the Agents

The Operator creates the Cluster Agent and the node Agents after `kubectl apply` returns. `terraform_data.datadog_agent_manifest` waits for both to exist and roll out, so workloads deployed after it get single-step instrumentation (the Cluster Agent's webhook only injects into pods created after it serves) and an OTLP receiver on their node. It runs under `set -e`, so a rejected manifest fails the apply at once instead of after the wait. A changed manifest is re-applied in place.

### Removing the Agent is a separate, destroy-only resource

`terraform_data.datadog_agent_cleanup` has no create step, so a failed apply can never taint it, and its destroy step always runs. That matters because Terraform skips destroy-time provisioners for tainted resources: when the deletion lived on the manifest resource, a failed rollout tainted it, the next switch to `"otelcol"` never deleted the `DatadogAgent`, and the Operator was uninstalled first, leaving the `DatadogAgent`, `DatadogAgentInternal` and `DatadogCSIDriver` on finalizers nothing could clear (the Cluster Agent and its webhook stayed alive). It depends on the Operator release and the manifest depends on it, so a destroy runs manifest, cleanup, Operator. The cleanup deletes the `DatadogAgent` while the Operator can still process its finalizer, waits for the Cluster Agent to be gone, then deletes the `datadog-webhook` MutatingWebhookConfiguration and ValidatingWebhookConfiguration the Cluster Agent registered, which have no owner reference. Last, it waits up to 10 minutes for the node Agent pods to be gone, because deleting the `DatadogAgent` returns before they are. On kernel 6.18 `system-probe` takes 1.5 to 4 minutes to exit: it closes each perf event that has a BPF program attached one at a time, and each close waits for an RCU Tasks Trace grace period (about 0.3 to 0.5 s per perf event; USM, NPM and the event monitor's kprobes all contribute, and with USM and service discovery off about 90 s remains). Without the wait, that exit overlaps the caller's NodeClaim deletion and EC2 shutdown, and the 120 s NodeClaim bound fails the destroy. The cleanup also depends on `var.karpenter_ready`, so the wait finishes before the caller removes its NodePool; without BYOC Logs nothing else orders them. If the pods are still there after 10 minutes, it logs that and continues. The upstream work is [datadog-agent #55730](https://github.com/DataDog/datadog-agent/pull/55730) (USM uprobes) and the Operator's experimental ordered shutdown and split DaemonSet ([#3854](https://github.com/DataDog/datadog-operator/pull/3854), [#3891](https://github.com/DataDog/datadog-operator/pull/3891)); remove the wait once a released Agent exits promptly.

### Single-step instrumentation can be limited to namespaces

`var.enable_single_step_instrumentation` is off by default. When it is on, `var.apm_instrumentation_namespaces` becomes the `DatadogAgent`'s `features.apm.instrumentation.enabledNamespaces`, and empty instruments the whole cluster: Datadog has no value for "none", and it rejects `enabledNamespaces` together with `disabledNamespaces`, so the switch is what turns instrumentation off. Instrumenting everything is also a teardown hazard. The injected pods mount CSI volumes from the driver, and the Operator deletes the driver together with the `DatadogAgent`, after which the kubelet can't unmount those volumes and the pods stay `Terminating` until the node is gone (seen in a lab destroy on 2026-12-19 with BYOC Logs' pods: a four-minute pod wait and a two-minute Operator uninstall). QuickLab therefore switches it on only for the demo app and passes the demo's namespace, so pods created elsewhere, such as BYOC Logs' or kube-stack's during a switch to `"otelcol"`, aren't injected with CSI volumes their departing driver can no longer mount.

### The Agent's keys live in a Kubernetes secret

The `DatadogAgent` takes its API and application keys from the Kubernetes secret `datadog-agent-keys` instead of literals in the CR, so the generated `templates/DatadogAgent-deployment.yaml` on disk carries no keys. `terraform_data.datadog_agent_secrets` creates the secret with `kubectl` once the Operator release has created the namespace (`create_namespace = true`) and deletes it at destroy. Its `triggers_replace` hashes the keys rather than omitting them, so a key rotation reaches the cluster, and hashing keeps the plaintext out of plan output. The keys in it are the `agent-installation` pair, not the `kubernetes-operator` pair the Operator uses, so the Agents and the Operator can be told apart in Datadog. The secret isn't called `datadog-secret` because the Operator generates a secret with that name in the namespace when a key is a literal in the CR, so reusing the name could collide.

### The Agent's BYOC Logs URL carries a scheme

`BYOC_LOGS_INDEXER_URL` is `http://cloudprem-indexer.<namespace>.svc.cluster.local:7280`, scheme included. Without one the Agent defaults to HTTPS, the BYOC Logs indexers speak plain HTTP on 7280, and the Agent falls back to TLS over TCP, which never ingests ([Datadog's guide](https://docs.datadoghq.com/cloudprem/ingest/agent/)).

### The Agent attaches host tags to BYOC Logs itself

BYOC Logs does no backend tag enrichment, so the host-level tags that Datadog's intake normally adds to a log have to be attached by the Agent at send time. `DD_LOGS_CONFIG_EXPECTED_TAGS_DURATION` sets how long the Agent does that after it starts; its default is `0s`, which leaves the tags to inheritance at intake. The value must carry a unit: a bare number is parsed as nanoseconds, so `"100000"` silently became 100µs. The duration is a Go duration string, so `h` is the largest unit: there is no day or year unit, and values like `550d` or `1.5y` don't parse. It is `8760h`, one year, in the `DatadogAgent` manifest and in the server install script; it counts from Agent start, so it only has to outlast the Agent. Datadog's BYOC Logs guide calls the setting optional but highly recommended and says to use a large value, because BYOC Logs requires the Agent to add the host-level tags upfront; its guidance for logs that bypass intake in general (the Observability Pipelines Worker) is `1000000m`, about a year and a half. Leaving the setting out would send every log without host-level tags.

### The manifest isn't ordered after BYOC Logs

`terraform_data.datadog_agent_manifest` deliberately has no `depends_on` on `helm_release.byoc_logs`. The `DatadogAgent` references BYOC Logs only as a DNS string, never as a Kubernetes object, so the edge would buy no correctness and would couple failures: `helm_release.byoc_logs` sets `atomic = true`, so a failed BYOC Logs install fails the apply, the `DatadogAgent` would never be applied, and metrics, APM, live processes and the orchestrator explorer would be lost along with logs. The Agent heals instead: its logs agent retries a missing destination indefinitely with backpressure, and the file tailer doesn't commit offsets until a send succeeds.

## main.tf

### Which keys the module creates

`local.datadog_api_keys` and `local.datadog_app_keys` decide which Datadog keys exist, one entry per consumer with its settings (`enabled`, and for application keys `actions`), and `module.datadog_secrets` stores each key in Secrets Manager. Every key has one consumer:

- **API keys:** `agent-installation` (the SSM install association and, with the cluster Agent, the Agents' Kubernetes secret), `workflow-automation` (the Fleet workflow's action connection and the Cloud Cost Management validator), `log-forwarder` (the Forwarder), `byoc-logs` (BYOC Logs and its destroy-time deregistration; only with `enable_byoc_logs`) and `kubernetes-operator` (the Datadog Operator; only with the cluster Agent).
- **Application keys:** `workflow-automation` (the same consumers as its API key), `kubernetes-operator` (the Operator, and BYOC Logs' deregistration) and `agent-installation` (the Cluster Agent's external metrics provider; only with the cluster Agent).

Only the `workflow-automation` application key is registered for Actions API access (`datadog_app_key_registration`, the `actions` setting): it is the key stored in the Datadog action connection, and the Actions APIs refuse an application key that isn't registered. The Operator's and the Agents' application keys have no known need for it, so they aren't registered; whether BYOC Logs' deregistration, which reads the `kubernetes-operator` key, needs it is checked in a lab (if it does, the destroy warns and leaves an Inactive row). Remote Configuration is on only for `agent-installation` and `kubernetes-operator`, the API keys the Agents and the Operator run with. The Forwarder's, the workflow's and BYOC Logs' keys only send logs or call REST APIs, so they have it off (for BYOC Logs that is an inference until a lab shows its reverse connection comes up).

Every application key has scopes, because a key without them has all the permissions of its owner. `workflow-automation` has `agent_upgrade_write` and `fleet_policies_write` (the Fleet deployment call) and `cloud_cost_management_read` (the Cloud Cost Management validator); `agent-installation` has `timeseries_query` (the Cluster Agent's external metrics provider); `kubernetes-operator` has `remote_configuration_read` (the Operator's Remote Configuration) and, for BYOC Logs' deregistration, `logs_read_data` (list the registrations) and `logs_modify_indexes` (delete one). Datadog doesn't document that endpoint's permissions, so those two were found by trial in a lab on 2026-12-30, setting one candidate scope at a time and trying the list and the delete: the list needs `logs_read_data`, the delete needs `logs_modify_indexes`, and no narrower permission worked. Both are broad, and the endpoint demands them. The lab also confirmed the other scopes in use: the Fleet workflow deployed a configuration with `workflow-automation`'s scopes, and the Cluster Agent resolved a `DatadogMetric` through `agent-installation`'s. A key can only be given scopes its owner holds, so the caller's application key must hold all of them or the apply fails with a 403; Datadog lists `agent_upgrade_write` and `fleet_policies_write` under its Admin role.

The integration role has no grant on the key secrets: the Datadog action connection is built from the `workflow-automation` keys directly, so nothing in Datadog reads them from Secrets Manager (a policy that allowed it was removed as unused; the connection type's `external_secrets_manager` option is the way back if an action ever has to read one).

BYOC Logs' deregistration calls an unstable control-plane endpoint that needs an application key as well as an API key. It reads the `kubernetes-operator` application key from Secrets Manager at destroy time, so that key is created for any cluster (`local.quicklab_cluster_enabled`), not only when the Operator is installed.

### Datadog assumes the cross-account role when it creates the integration

Both the Datadog AWS integration and the Cloud Cost Management config validate their access by assuming the cross-account role, and they do it when they are created: the integration as soon as it exists, the CCM config through the checks described under `costmanagement.tf`. So the role's policy attachments must be visible before either is created. Terraform's graph guarantees the attachments exist by then, but IAM's read path is eventually consistent, and a cross-account role assumption may not see them yet.

`terraform_data.datadog_aws_integration_ready` closes that gap. It depends on both attachments and polls IAM's own read API (`aws iam list-attached-role-policies`, up to 30 times, 10 seconds apart) until the CUR access policy and every integration policy show on the role, instead of guessing at a fixed sleep. IAM's eventual consistency applies to each attachment separately, so seeing one does not prove the others are visible. Data sources and APIs with no built-in retry are a known gap ([terraform-provider-aws #40520](https://github.com/hashicorp/terraform-provider-aws/issues/40520)), and a `local-exec` provisioner gated by `depends_on` is the HashiCorp-recommended workaround ([#26026](https://github.com/hashicorp/terraform-provider-aws/issues/26026)). `datadog_integration_aws_account` depends on it, so it must never list that resource in its own `depends_on`. It lives here because both `aws-integration.tf` and `costmanagement.tf` rely on it.

Every provisioner here that needs `-o pipefail` is pinned to bash (this one, `datadog_ccm_config_ready`, `byoc_logs_alb_exists` and the Agent manifest apply): `local-exec` defaults to `/bin/sh`, which is dash on Debian-family runners such as GitHub's `ubuntu-latest` and has no `-o pipefail`.

## provider.tf

### The provider floors come from the dependencies

The `aws` minimum, 6.28, is the highest lower bound among this module's dependencies: `terraform-aws-modules/secrets-manager` 2.1 requires 6.28, the Forwarder module 6.21 and the RDS module 5.92 (`terraform providers` lists them). `random` 3.7 comes from the secrets module as well; `datadog` 4.16 is the first release with the `datadog` connection type of `datadog_action_connection` (4.15 has only `aws` and `http`); the other floors are the oldest versions the module's own resources need. Terraform 1.12 is the oldest version the suite is verified on: the dependencies need only 1.11 (secrets) and 1.9 (Forwarder). When a dependency raises a requirement, raise the floor in `provider.tf` and refresh the `constraints` lines in `.terraform.lock.hcl` in the same change, so that the lock file, `provider.tf` and this section agree.

### The Helm provider is declared but not configured

`provider.tf` declares `helm` in `required_providers` without a `provider` block. A child module states which providers its resources need and inherits configuration from the root. `helm_release.byoc_logs` and `helm_release.datadog_operator` previously relied on Terraform inferring the provider from the resource type prefix, which left this module's version constraint unexpressed.

### The datadog provider needs an API key and an application key

The caller configures the `datadog` provider, and the credentials it needs are a Datadog API key together with an application key. The module creates application keys itself (`datadog_application_key`, for the Fleet Automation workflow and, with a cluster, the Datadog Operator), and Datadog doesn't let a token create or update application keys. So the other credential types the provider accepts don't work here:

- Service Access Tokens (`ddsat_`) and Personal Access Tokens (`ddpat_`), through the provider's `bearer_token`: a call authenticated with either gets a 403 when it creates an application key.
- AWS workload identity federation (`cloud_provider_type = "aws"`), GitHub Actions OIDC mappings, HCP Terraform dynamic credentials and the `pup` login: untested, and Datadog doesn't say whether the tokens they issue may create application keys.

An application key can belong to a person or to a service account. A service account can own application keys and tokens but not API keys, because API keys belong to the organization; an administrator creates one in Organization Settings. Set `validate = false` on the provider to skip the provider's own key check. Datadog's key check (`GET /api/v2/validate_keys`) takes the two keys together, so it can't say which one is wrong. Tested on 2026-11-28 against US1 with a valid pair and random invalid keys:

| `DD-API-KEY` | `DD-APPLICATION-KEY` | HTTP status |
| --- | --- | --- |
| valid | valid | 200 |
| valid | invalid | 403 |
| invalid | valid | 403 |
| invalid | invalid | 403 |
| valid | not sent | 401 |
| not sent | valid | 401 |
| not sent | not sent | 401 |

To tell the keys apart, check the API key alone first with `GET /api/v1/validate` (200 for a valid key, 403 for an invalid one); if that passes and the pair is rejected, the application key is the one at fault. A new key can take a few seconds to be accepted.

The module also mints its own API keys (for the Agent, the forwarder and BYOC Logs), so the credentials the caller supplies are used only for Terraform's management calls and never reach a lab.

## variables.tf

### `cluster_enabled`, not a null check on `cluster_name`

`var.cluster_enabled` is passed straight from the caller's `create_cluster` and gates the module's cluster-facing `count`/`for_each`. It is deliberately not derived from `var.cluster_name`, which is built from a managed resource attribute and is therefore unknown until apply on a greenfield build, and `count` cannot accept an unknown. The two inputs look redundant and must not be collapsed into one.

### Reference-carrier variables

The module is a separate root from the caller's Cluster component, so it cannot reference cluster resources directly, and every ordering constraint has to arrive through an input variable. `kubeconfig_ready`, `lbc_ready`, and `karpenter_ready` are typed `any`, default `null`, and their values are never read. Only the reference matters: each one hands the module a dependency edge on a cluster resource that is out of scope for it. They order individual resources rather than the whole module, so the module's AWS-only resources are not serialized behind cluster creation.

The caller wraps each in `try(..., null)` so the arguments still resolve when its Cluster component is off (`karpenter_ready` is also null whenever the cluster autoscaler is not Karpenter). Which resource each one names is the entire point, so none of them should be repointed without working out what edge is being given up. `kubeconfig_ready` in particular must name the anchor that owns the kubeconfig's `rm -f` and not the resource that writes the file: naming the writer would leave this module's `kubectl` provisioners unordered against that delete and able to lose the kubeconfig mid-destroy. Each variable's `description` is the one-line version and points back here.

All three are anchored on `terraform_data.byoc_logs_secrets`, which sits between the release and the controller: the release depends on it, so on destroy the release is uninstalled first, then it, and only then the controller and the NodePool.

- `kubeconfig_ready` is about authentication, and works in both directions: the module's `kubectl` provisioners need the file to exist on create and to still exist on destroy.
- `lbc_ready` is about credentials, and exists for destroy. The BYOC Logs chart creates an Ingress that the load balancer controller reconciles into an ALB and holds `ingress.k8s.aws/resources` on. Terraform destroys dependents first, so making the release's dependency depend on the controller keeps the controller alive until the release is uninstalled, and Helm's uninstall waits for the Ingress to disappear. Without the edge the two are siblings, both merely downstream of the kubeconfig, the controller can be uninstalled first, and the Ingress then keeps a finalizer nobody clears: the uninstall waits until its timeout and the ALB leaks.
- `karpenter_ready` is about capacity, also for destroy, and carries the caller's Karpenter resources. BYOC Logs' pods run on Karpenter-provisioned nodes, and deleting the NodePool starts draining them. Unordered, the NodePool delete and the release's uninstall are siblings, so Karpenter starts draining nodes that still hold running BYOC Logs pods. That delete is bounded and unguarded, so a drain that runs past its bound fails the destroy. Ordering the NodePool after the release means the nodes are already empty when the NodePool goes. On create the same edge correctly makes BYOC Logs wait for a NodePool to exist, so its pods have somewhere to schedule instead of sitting `Pending` against the release's atomic timeout.

## tests

Everything lives in `tests/`, the default test directory, which is what HashiCorp's CLI docs recommend and what published modules do. The two kinds of test are told apart by filename rather than by directory, because `terraform test` does not recurse: with suites in `tests/unit/` and `tests/integration/`, a bare `terraform test` finds no files at all and reports `Success! 0 passed`, and both suites then need `-test-directory` passed to `init` as well as `test` to avoid [hashicorp/terraform#37970](https://github.com/hashicorp/terraform/issues/37970).

So the `integration-` filename prefix is the whole mechanism. Both workflows build their `-filter` lists by globbing this directory, and the two globs are complements:

| Suite | Files | Trigger |
| ----- | ----- | ------- |
| unit and contract | `tests/*.tftest.hcl` minus `integration-*` | every commit and fork pull request, [test.yaml](.github/workflows/test.yaml) |
| integration | `tests/integration-*.tftest.hcl` | merge to `main` or dispatch, [integration.yaml](.github/workflows/integration.yaml) |

Globbing rather than enumerating means a new test file needs no workflow edit, and the unit job matches *negatively* on purpose: a file that does not opt out runs there, so the way to be skipped is to deliberately name yourself `integration-`, not to forget a prefix. A positive `unit-` prefix would have made a forgotten prefix silently skip the file, which is the worse failure.

The one cost of a single directory is that a bare `terraform test` runs the integration files too, against whatever credentials happen to be in your shell. There is no way to guard that from inside a test file — test files cannot declare module variables, so there is no confirmation input to require. Run the unit suite explicitly if that matters:

```bash
terraform test $(ls tests/*.tftest.hcl | grep -v '/integration-' | sed 's|^|-filter=|')
```

The unit files are split by concern — `basic`, `gates`, `logs`, `iam`, `contract` — rather than collapsed into the single `unit.tftest.hcl` the docs' examples show, because a failing run block skips the remaining runs *in its own file* while other files still run. Five files mean a chunking bug and a gating bug surface in the same CI run instead of across three pushes. Each file also carries its own `mock_provider` header and file-level `variables`, so `logs.tftest.hcl` can override the namespaces data source without that override reaching `iam.tftest.hcl`.

Having a contract suite at all matters because this module became independently useful. While it was only ever called from QuickLab, the caller's own variable validations screened every input; a standalone consumer gets no such screening, so `tests/contract.tftest.hcl` is now the only thing between a bad value and a failure deep inside a submodule.

### The Datadog data sources have to be mocked with real values

Three data sources are filters rather than decorations. `local.include_metric_namespaces` is intersected against `datadog_integration_aws_available_namespaces`, `var.autosubscribe_log_sources` against `datadog_integration_aws_available_logs_services`, and `datadog_integration_aws_iam_permissions` drives the policy chunking. A mock provider left to generate its own values returns empty lists, which silently reduces every filtered result to `[]` — and an assertion that a filtered list came back empty then passes for entirely the wrong reason. `tests/mocks/datadog/` pins all three.

The same applies to `tests/mocks/aws/`, for a different reason: `aws_iam_policy` rejects a policy document that is not JSON, and BYOC Logs' security group module rejects a `cidr_block` that is not a CIDR, so generated random strings fail at plan. Account, region, and partition are pinned as well, so the name-length assertions are deterministic. Policy content is deliberately not asserted anywhere: `tests/iam.tftest.hcl` checks the chunking against `local.permission_chunks` before it reaches a policy document.

`tests/mocks/http/` exists because the forwarder module calls `jsondecode()` on its version manifest with no `try()` around it. One mock covers every `http` data source, because `mock_data` keys on the type, not the address, so `data.http.datadog_helm_index` gets the same body. `yamldecode` parses JSON, so the body's `entries` supplies the Operator chart version (with a prerelease listed first, to test that it's skipped); the same body lists `cloudprem` (again a prerelease first), so BYOC Logs resolves its chart without a fallback. tests that care about other chart resolution override the data source with a YAML fixture of their own.

### The random and local providers are used for real

Only providers that would reach a network are mocked. `random` in particular **cannot** be mocked here: `module.datadog_secrets` uses `ephemeral.random_password`, and Terraform's provider mocking does not support ephemeral resource types. Both providers compute locally, so using them for real costs nothing.

### The synthetic permission list is spelled out on purpose

`tests/iam.tftest.hcl` carries 208 literal permission strings. They are not generated with a `for` expression because `override_data` values, and `.tfmock.hcl` defaults, must be literals — Terraform rejects function calls in both. The count is chosen so the arithmetic yields three chunks rather than two, since only a three-chunk split exercises a middle chunk, which is bounded on both sides and is where an off-by-one would hide.

The list is synthetic rather than a snapshot of the live one, so the expected chunk count is arithmetic that stays true instead of a fixture that goes stale. Each of the 208 entries is 54 characters, and the module budgets 3 more per entry for JSON quoting and the separating comma, which gives 11856 bytes against a 5900-byte target: three chunks of 103, 104 and 1 permissions. The chunking is isolated in its own file because it fails only at apply, against a hard AWS limit, so nothing else catches an off-by-one until a real deploy, and because its input grows whenever Datadog adds a permission, so the module can cross the threshold with no change to this repository.

### Comparing lists needs tolist() on both sides

The provider types attributes like `logs_config.lambda_forwarder.sources` as `list(string)`, while an HCL literal such as `["cloudtrail"]` is a tuple. Terraform's `==` reports `LHS and RHS values are of different types` instead of comparing element-wise, so both sides are wrapped in `tolist()`.

### Tests pin datadog_site to datadoghq.com

The forwarder module carries its own `dd_site` allowlist, and `module "datadog_forwarder"` is ungated, so a site it rejects fails the plan inside the dependency. The 1.x line this module used to request (resolving to 1.4.4) omitted `uk1.datadoghq.com`, which Datadog publishes and this module's validation accepts; upstream added it in v2.0.2 ([pull request 56](https://github.com/DataDog/terraform-aws-log-lambda-forwarder-datadog/pull/56)), together with `us2.ddog-gov.com` ([57](https://github.com/DataDog/terraform-aws-log-lambda-forwarder-datadog/pull/57)), which matters only if GovCloud support is added (this module's validation rejects it today). The module now requests `~> 2.0`, so `accepts_the_uk1_site` in `tests/contract.tftest.hcl` plans that site. Every other test still pins `datadoghq.com`, so no other outcome depends on the forwarder's list.

### What the mocked tests cannot see

Plan-mode tests assert against fixtures, which say what we already believe. Two things only the real API can report, so they live in `tests/integration-basic.tftest.hcl`: whether Datadog still advertises every namespace and log source the module asks for, since anything it does not is dropped with no error; and whether the live permission list still chunks under the 6144-byte managed policy limit, since that list grows whenever Datadog adds a permission, with no change to this repository.

One limitation is worth knowing about the greenfield regression test in `tests/gates.tftest.hcl`. Terraform test cannot supply a genuinely unknown value, so `cluster_name = null` stands in for one. That is faithful for the property under test — re-deriving a gate from the name drops the count to zero and fails the test — but it diverges in one way: a literal null trips `aws_eks_pod_identity_association`'s required-attribute check where an unknown would plan cleanly, which is why that run leaves BYOC Logs off.

### What the unit files pin

- `basic.tftest.hcl` is the basic build, the Datadog overlay with every QuickLab component off. It is what a standalone consumer gets by supplying only the required inputs, so its assertions are the module's minimum documented behavior. The AWS integration and cost reporting are not gated on any component flag, so a basic build is expected to produce them. Name lengths are asserted against AWS's hard limits rather than eyeballed: they fail only at apply otherwise, and `prefix` and `uid` are caller-supplied, so the margin isn't visible from the expressions.
- `gates.tftest.hcl` covers the `count` and `for_each` gates, one run per flag combination. Almost all of the module's conditional surface hangs off two booleans, and a wrong gate fails at plan time rather than producing a bad value, so plan-mode tests catch it. BYOC Logs without a cluster has nowhere to run, and the flags are independent inputs, so nothing stops a caller setting it; the test pins what happens today (the API key is still minted, no BYOC Logs infrastructure is), which makes any change to it deliberate. The log-tailing association reads the ingress load balancer data source, so its gate has to match that data source's gate exactly, and a pair of runs pins them together. With the OpenTelemetry collector the Operator, the `DatadogAgent` and the Operator's API key are left out, but the application key stays because BYOC Logs' deregistration reads it.
- `iam.tftest.hcl` covers the permission-chunking arithmetic (see "The synthetic permission list is spelled out on purpose").
- `tags.tftest.hcl` plans a build with everything on and a probe tag in `cloud_resource_tags`, and fails naming any taggable AWS resource the root module declares whose tags don't carry it. QuickLab's lab account needs its tags on every resource, and they reach resources only through the caller's tags (there are no provider default tags), so an untagged resource is a resource the account can act on. The list of resources in the test is explicit, so a new taggable resource has to be added to it; the provider schema says which types take tags (`terraform providers schema -json`, the `tags` attribute), and that is how the three SSM associations that were missing them were found. The four module calls (`datadog_secrets`, `datadog_forwarder`, `byoc_logs_db`, `byoc_logs_security_group`) all pass `tags`, but a root-module test can't read the tags of what is inside a module, so that is checked by reading the calls, not by the test. The Datadog IaC scanner reports twelve resources as "Resource not using tags" and "Team tag missing" because their tags come through `var.cloud_resource_tags`, which it can't resolve; that is a false positive, not an untagged resource.

### The collection filters drop unknown values silently

`autosubscribe_log_sources` and `local.include_metric_namespaces` are both intersected against a live Datadog data source (`datadog_integration_aws_available_logs_services` and `datadog_integration_aws_available_namespaces`), so an entry the API doesn't recognize is dropped without any error, and a caller only finds out when the telemetry never arrives. `tests/logs.tftest.hcl` pins that: a typo, or a service Datadog has renamed, disappears from the subscription. Three details are deliberate and easy to break:

- The CloudTrail trail is a side effect of naming `cloudtrail` as a log source; there is no separate flag, and the other sources are subscriptions to logs AWS already emits. The trail is gated on the raw input, not the filtered list, so an unrecognized neighbor doesn't suppress it.
- The `tag_filters` block iterates the raw input while `sources` is filtered, an asymmetry that is intentional.
- The metric namespaces come out in the order of `local.include_metric_namespaces`, where `AWS/Lambda` precedes `AWS/EC2`, not in the order the data source advertises them. The mock advertises exactly that local, so the healthy case is that nothing is dropped.

### The contract tests

`datadog_site` is the Datadog site parameter in domain form, the `DD_SITE` convention, and all eight call sites consume it that way: `DD_SITE` for the forwarder and the cost manager, `DATADOG_SITE` for BYOC Logs and the Agent manifest, `site` for the Operator and the SSM installation documents, and `base_url = "https://api.${var.datadog_site}"` for the Actions connection. The region code is the obvious wrong guess, because it is the label the Datadog UI and most of its documentation put in front of a user. Passing `US1` did already fail before the validation existed, but only from inside the third-party forwarder submodule and only on the forwarder path; the Agent, Operator and BYOC Logs paths would have built URLs like `https://api.US1` and failed at runtime. The validation is a closed set of the seven commercial site parameters rather than a pattern, because a plausible-looking wrong value such as `us3.datadoghq.eu` (Datadog publishes `datadoghq.eu` and `us3.datadoghq.com`, but no `us3.datadoghq.eu`) would pass a shape-matching regex. The GovCloud sites (`ddog-gov.com` and `us2.ddog-gov.com`) are refused: the AWS integration's trust policy names Datadog's commercial AWS account and its managed-policy ARNs are the commercial partition's, and Datadog's GovCloud setup uses different principals, so the module supports the commercial partition only.

The original `server_os` condition, `can(contains([...], var.server_os))`, was vacuous: `contains()` returns false on a type mismatch rather than raising, so `can()` saw no error and the validation passed for every input. `byoc_logs_retention` drives an S3 lifecycle expiration as well as the BYOC Logs index setting, and a zero-day expiration deletes objects as soon as they land, so zero and negative values are rejected. The two secret names the caller reads are pinned too (see "Two secrets are an interface for the caller").

### The integration suite

`tests/integration-basic.tftest.hcl` is a real apply and destroy against a sandbox AWS account and a real Datadog org, and it is the reason the suite exists: every mocked test proves the configuration is internally consistent, only a real apply proves AWS and Datadog accept it. Providers read their configuration from the environment, so no credential appears in the file: `AWS_REGION` and either `AWS_PROFILE` or the standard `AWS_*` keys for AWS, and `DD_API_KEY`, `DD_APP_KEY` and `DD_HOST` for Datadog. `DD_HOST` is the API base URL and has to agree with the `datadog_site` the suite pins, `datadoghq.com`. The file doesn't set `uid`, a required input, so the run takes it from `TF_VAR_uid`: run it locally with `TF_VAR_uid=$(openssl rand -hex 2) terraform test -filter=tests/integration-basic.tftest.hcl`. That is also the guard against a bare `terraform test`, which runs every file in `tests/`: without `TF_VAR_uid` this file fails with "No value for required variable" before any data source is read or resource planned (the providers' own start-up checks, such as the STS identity call, can still happen first), so it can't apply to whichever account the shell points at. The value has to come out of the file because a test file's `variables {}` block beats `-var` and `TF_VAR_*` (checked on Terraform 1.12.2 and 1.16.6). A shell that already exports `TF_VAR_uid` along with credentials still runs it.

The runs are ordered on purpose. The live-API check goes first because it needs no infrastructure, only the API, and it is the assertion most likely to fail for reasons outside this repository. The apply follows; naming `cloudtrail` as a log source there creates a real trail, the one resource whose creation depends on an input, and the chunking arithmetic runs against the live permission list, where it is subject to Datadog adding permissions over time (the unit test proves the algorithm on synthetic input, this proves it on the input that ships). A second apply with no input change must then be a no-op, the cheapest way to catch a resource that reports drift on every run, which is invisible in a single apply and turns every later plan in a consuming repository into noise.

One leftover nothing here can remove is the AWS integration's external ID: Datadog's API can generate one but not list or delete it, `terraform destroy` only drops it from state, and an ID that isn't used to create an account within 48 hours expires, so it is a known and harmless leftover.

## .github/workflows

### Two workflows

`test.yaml` runs without credentials: `terraform validate` and the plan-mode test suite, with every provider that would reach a network mocked, which is what lets it run on every commit. The apply and destroy suite lives in `integration.yaml`, separate for three reasons: it needs secrets; it needs `id-token: write`, which is worth confining to the one workflow that uses it; and it costs real minutes and real resources, so it runs on merge or on request rather than on every commit.

### Actions are pinned to commit SHAs

Every action is pinned to a full commit SHA with its release tag in a comment (`uses: hashicorp/setup-terraform@<sha>  # v4.0.1`). A tag can be moved by whoever controls the action's repository, and these jobs hold an AWS role and Datadog keys; a SHA cannot be moved. To update an action, resolve the new tag to its commit (`gh api repos/<owner>/<repo>/commits/<tag> --jq .sha`) and change the SHA and the comment together.

### The integration suite runs one at a time and is never cancelled

Its concurrency group isn't keyed on the ref, and `cancel-in-progress` is false. The suite creates a live AWS account integration and a Cost and Usage Report export in a shared sandbox account, so two runs must never overlap, and a cancelled run can leak whatever it had created. `terraform test` tears down after one interrupt, but a cancelled GitHub Actions step gets SIGINT, then SIGTERM a few seconds later, then is killed, and a killed Terraform process takes its in-memory state with it; Terraform's own cleanup is best effort for the same reason. That is why a run ends with the log group deletion and the leftover check, which run `if: always()` and so run after a cancel too. Whether they finish inside the cancellation window, and what a cancel leaves behind, has not been verified yet. Both differ from `test.yaml`, whose runs are independent and safe to cancel.

### Each integration run picks its own uid

The test file doesn't set `uid`, so the workflow chooses one for every run: four random hex characters (`openssl rand -hex 2`), the same shape as a QuickLab uid, so no name the module derives from it changes length. A resource that outlives a failed run can then never collide with the next run's, which a fixed uid let happen (a leftover log group failed every run until it was deleted by hand), and a rerun of the same workflow run gets a new uid too.

### The Terraform Test step has its own timeout

The step times out after 20 minutes, inside the job's 30. A step timeout fails only that step, so the steps after it that run `if: always()` still run; a job timeout cancels the whole job and skips everything except `if: cancelled()` and `if: always()` steps, and gives those no time budget of their own. It helps with a hang, not with a run cancelled by hand.

### The Forwarder's log group is deleted after the run

The last step waits three minutes and deletes `/aws/lambda/qltest-<uid>-datadog-forwarder`. The destroy removes that log group, but CloudWatch Logs creates a group again when something publishes to it afterwards, and the Forwarder's last invocations log some minutes after the destroy. With a fixed uid that left a group behind, and the next run failed with `ResourceAlreadyExistsException` (2026-12-03); with a uid per run it would leave one empty group per run, for good. The wait is a guess at the lag, not a measurement, so a group that appears later than that still leaks. The step runs `if: always()` and does nothing when no uid was chosen.

### A leftover check ends every run

The last step, `if: always()`, lists what the run may have left in AWS and Datadog, matching `qltest-<uid>` anywhere in the name, and fails the job if anything is there, so a leak shows as a red run instead of surfacing as a collision or a bill. For AWS it looks at IAM roles and policies, S3 buckets, Lambda functions, log groups, secrets, EventBridge Scheduler schedules, CloudTrail trails and Cost and Usage Report exports; for Datadog, API keys, application keys and AWS integration accounts (by role name). A check that can't run fails the step too, so a missing permission can't pass as "nothing left". It reports and deletes nothing: a leak is removed by hand, from the names the step prints. The Cost and Usage Report export is why this matters most: an account can have five, the limit can't be raised, and a few leaked exports make every later run fail. It doesn't see what the name doesn't carry (an application key registration, the external ID below) or a secret waiting out its deletion window.

### test.yaml runs on every push and on pull requests from forks

A same-repository pull request already got a push event for the same commit, so testing it again would run the suite twice; a fork's push never reaches this repository, so the pull request is the only chance to test a fork's change. The condition matters only if the repository is forked, and it is harmless if nobody does.

### Both workflows pin the declared Terraform minimum

`test.yaml` and `integration.yaml` both run Terraform 1.12.0, the `required_version` floor, so a feature newer than the floor fails here instead of in a caller's pipeline. The `unit` job also runs 1.16.6, the version the maintainers run locally, so the plan-mode suite is proven at both ends; the `validate` job and the integration suite run only at the floor, and there is no other version matrix. The floor's pins change together, and with `required_version` when the floor moves; the 1.16.6 entry moves when the maintainers' version does.

### The test filters are globbed

Both workflows build their `-filter` lists by globbing `tests/` (see "tests" above for the `integration-` prefix). The two globs are complements, so every file in `tests/` is claimed by exactly one suite and a new test file needs no workflow edit. `terraform test` destroys what it created, including after a failed run, so neither workflow has a separate cleanup step the way a plan, apply and destroy workflow does. It cannot remove what is recreated after the destroy: CloudWatch Logs re-creates a log group when late log delivery publishes to it, which once left a forwarder log group behind in the CI account.

### Neither workflow writes a test report

There is no `-junit-xml`: `terraform test` already names the failing run block and prints its assertion's `error_message`, and a report file is only worth producing if something consumes it, such as a reporter action that annotates the pull request.
