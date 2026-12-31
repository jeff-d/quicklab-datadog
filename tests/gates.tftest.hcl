# This file is part of QuickLab, which creates simple, observable labs.
# https://github.com/jeff-d/quicklab
#
# SPDX-FileCopyrightText: © 2025 Jeffrey M. Deininger <9385180+jeff-d@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later

# The count/for_each gates, one run block per flag combination.

mock_provider "aws" { source = "./tests/mocks/aws" }
mock_provider "datadog" { source = "./tests/mocks/datadog" }
mock_provider "helm" {}
mock_provider "http" { source = "./tests/mocks/http" }

variables {
  prefix       = "quicklab"
  uid          = "ab12"
  datadog_site = "datadoghq.com"
}

run "cluster_enabled_adds_the_operator" {
  command = plan

  variables {
    cluster_enabled = true
    cluster_name    = "quicklab-ab12-cluster"
  }

  assert {
    condition = keys(datadog_api_key.this) == [
      "agent-installation", "kubernetes-operator", "log-forwarder", "workflow-automation",
    ]
    error_message = "Enabling the cluster should add the kubernetes-operator API key, got: ${join(", ", keys(datadog_api_key.this))}"
  }

  assert {
    condition     = keys(datadog_application_key.this) == ["agent-installation", "kubernetes-operator", "workflow-automation"]
    error_message = "Enabling the cluster should add the agent-installation and kubernetes-operator application keys, got: ${join(", ", keys(datadog_application_key.this))}"
  }

  assert {
    condition     = keys(datadog_app_key_registration.this) == ["workflow-automation"]
    error_message = "Enabling the cluster should not register the agent-installation or kubernetes-operator application keys for Datadog Actions, got: ${join(", ", keys(datadog_app_key_registration.this))}"
  }

  assert {
    condition     = [for k, v in datadog_api_key.this : k if v.remote_config_read_enabled] == ["agent-installation", "kubernetes-operator"]
    error_message = "Remote Configuration should be on only for the keys the Agents and the Operator use, got: ${join(", ", [for k, v in datadog_api_key.this : k if v.remote_config_read_enabled])}"
  }

  assert {
    condition     = alltrue([for k, v in datadog_application_key.this : length(v.scopes) > 0])
    error_message = "Every application key must carry scopes; a key without them has the full access of its owner."
  }

  assert {
    condition     = datadog_application_key.this["kubernetes-operator"].scopes == toset(["remote_configuration_read", "logs_read_data", "logs_modify_indexes"])
    error_message = "The kubernetes-operator application key needs Remote Configuration read, and BYOC Logs' deregistration needs logs_read_data to list and logs_modify_indexes to delete."
  }

  assert {
    condition     = length(helm_release.datadog_operator) == 1
    error_message = "Enabling the cluster should deploy the Datadog Operator."
  }

  assert {
    condition     = helm_release.datadog_operator[0].version == "2.31.0"
    error_message = "The Operator chart should be the newest stable entry in the Helm index, skipping prereleases, got: ${helm_release.datadog_operator[0].version}"
  }

  # The operator alone does not imply BYOC Logs; that needs the second flag.
  assert {
    condition     = length(helm_release.byoc_logs) == 0
    error_message = "BYOC Logs should not deploy without enable_byoc_logs."
  }
}

run "single_step_instrumentation_is_off_by_default" {
  command = plan

  variables {
    cluster_enabled = true
    cluster_name    = "quicklab-ab12-cluster"
  }

  assert {
    condition     = yamldecode(local_file.datadog_agent_manifest[0].content).spec.features.apm.instrumentation.enabled == false
    error_message = "Single-step instrumentation should be off unless enable_single_step_instrumentation is set."
  }

  assert {
    condition     = yamldecode(local_file.datadog_agent_manifest[0].content).spec.global.csi.enabled == false
    error_message = "The CSI driver that mounts the tracers should not be installed when single-step instrumentation is off."
  }
}

run "single_step_instrumentation_can_be_switched_on_for_a_namespace" {
  command = plan

  variables {
    cluster_enabled                    = true
    cluster_name                       = "quicklab-ab12-cluster"
    enable_single_step_instrumentation = true
    apm_instrumentation_namespaces     = ["demo"]
  }

  assert {
    condition     = yamldecode(local_file.datadog_agent_manifest[0].content).spec.features.apm.instrumentation.enabled == true
    error_message = "enable_single_step_instrumentation should turn instrumentation on."
  }

  assert {
    condition     = yamldecode(local_file.datadog_agent_manifest[0].content).spec.global.csi.enabled == true
    error_message = "The CSI driver should be installed when single-step instrumentation is on."
  }

  assert {
    condition     = yamldecode(local_file.datadog_agent_manifest[0].content).spec.features.apm.instrumentation.enabledNamespaces == ["demo"]
    error_message = "apm_instrumentation_namespaces should become enabledNamespaces."
  }
}

run "byoc_with_cluster_adds_byoc_logs" {
  command = plan

  variables {
    cluster_enabled  = true
    cluster_name     = "quicklab-ab12-cluster"
    enable_byoc_logs = true
    vpc_id           = "vpc-0123456789abcdef0"
  }

  assert {
    condition     = contains(keys(datadog_api_key.this), "byoc-logs")
    error_message = "Enabling BYOC should mint a dedicated BYOC Logs API key."
  }

  assert {
    condition     = length(helm_release.byoc_logs) == 1
    error_message = "Enabling BYOC with a cluster should deploy the BYOC Logs chart."
  }

  assert {
    condition     = length(aws_s3_bucket.byoc_logs) == 1
    error_message = "BYOC Logs requires its own S3 bucket for indexed log storage."
  }

  assert {
    condition     = random_password.byoc_logs_db[0].length == 24
    error_message = "The BYOC Logs database password should be 24 characters, not the 8 RDS allows as a minimum, got: ${random_password.byoc_logs_db[0].length}"
  }

  assert {
    condition     = length(aws_eks_pod_identity_association.byoc_logs) == 1
    error_message = "BYOC Logs's service account needs a Pod Identity association to reach S3."
  }

  assert {
    condition     = helm_release.byoc_logs[0].version == "0.7.0"
    error_message = "The BYOC Logs chart should be the newest stable entry in the Helm index, skipping prereleases, got: ${helm_release.byoc_logs[0].version}"
  }

  # 32 characters is the AWS limit for an ALB name.
  assert {
    condition     = length("${var.prefix}-${var.uid}-datadog-byoc-logs") <= 32
    error_message = "The BYOC Logs internal load balancer name exceeds the 32-character ALB limit."
  }
}

# BYOC Logs without a cluster mints the API key and builds nothing; pinned so that stays deliberate.
run "byoc_without_cluster_mints_key_but_builds_nothing" {
  command = plan

  variables {
    cluster_enabled  = false
    enable_byoc_logs = true
  }

  assert {
    condition     = contains(keys(datadog_api_key.this), "byoc-logs")
    error_message = "The BYOC Logs API key is gated only on enable_byoc_logs."
  }

  assert {
    condition     = !datadog_api_key.this["byoc-logs"].remote_config_read_enabled
    error_message = "The BYOC Logs API key only sends logs; Remote Configuration should be off for it."
  }

  assert {
    condition     = length(helm_release.byoc_logs) == 0
    error_message = "BYOC Logs must not deploy without a cluster to deploy it into."
  }

  assert {
    condition     = length(aws_s3_bucket.byoc_logs) == 0
    error_message = "BYOC Logs's bucket must not be created without a cluster."
  }
}

# Regression test for cluster_enabled (readme.md "Terraform Implementation Details /
# variables.tf"): on a greenfield build cluster_name is unknown until apply,
# so every gate reads var.cluster_enabled. null stands in for the unknown name, and BYOC Logs is
# left off because a literal null trips
# aws_eks_pod_identity_association; see readme.md "Terraform Implementation Details / tests / What
# the mocked tests cannot see".
run "greenfield_cluster_name_unknown_still_gates_on_the_flag" {
  command = plan

  variables {
    cluster_enabled = true
    cluster_name    = null
  }

  assert {
    condition     = length(helm_release.datadog_operator) == 1
    error_message = "Cluster-facing resources must be gated on var.cluster_enabled, not on var.cluster_name being set."
  }

  assert {
    condition     = contains(keys(datadog_api_key.this), "kubernetes-operator")
    error_message = "The operator's API key must be gated on var.cluster_enabled, not on var.cluster_name being set."
  }
}

run "server_enabled_installs_the_agent_once_per_os" {
  command = plan

  variables {
    create_server = true
    server_os     = ["linux", "windows"]
  }

  assert {
    condition     = keys(aws_ssm_association.server_install) == ["linux", "windows"]
    error_message = "Expected one agent-installation association per OS, got: ${join(", ", keys(aws_ssm_association.server_install))}"
  }

  assert {
    condition     = aws_ssm_association.server_install["linux"].association_name == "datadog-agent-installation-linux_quicklab-ab12"
    error_message = "Unexpected association name: ${aws_ssm_association.server_install["linux"].association_name}"
  }

  assert {
    condition     = length(aws_ssm_association.datadog_agent_log_permissions) == 1
    error_message = "A linux server running the Agent should get the log-permissions association, with or without BYOC Logs."
  }
}

# The OpenTelemetry collector replaces the Datadog Agent rather than joining it, so both
# agent-facing associations are suppressed even though create_server is on.
run "server_with_otelcol_skips_agent_installation" {
  command = plan

  variables {
    create_server           = true
    server_os               = ["linux"]
    observability_collector = "otelcol"
    cluster_enabled         = true
    cluster_name            = "quicklab-ab12-cluster"
    enable_byoc_logs        = true
    vpc_id                  = "vpc-0123456789abcdef0"
  }

  assert {
    condition     = length(aws_ssm_association.server_install) == 0
    error_message = "observability_collector = \"otelcol\" should suppress Datadog Agent installation."
  }

  assert {
    condition     = length(aws_ssm_association.datadog_agent_byoc_logs) == 0
    error_message = "observability_collector = \"otelcol\" should suppress the BYOC Logs log-tailing association too."
  }

  assert {
    condition     = length(aws_ssm_association.datadog_agent_log_permissions) == 0
    error_message = "observability_collector = \"otelcol\" should suppress the log-permissions association too."
  }

  assert {
    condition     = length(datadog_action_connection.datadog) == 0
    error_message = "observability_collector = \"otelcol\" should suppress the action connection that only the server Agent workflow uses."
  }
}

# The log-tailing association's gate must match its ingress data source's gate; the pair of runs
# below pins them together.
run "byoc_log_tailing_with_server_cluster_and_byoc" {
  command = plan

  variables {
    create_server    = true
    server_os        = ["linux"]
    cluster_enabled  = true
    cluster_name     = "quicklab-ab12-cluster"
    enable_byoc_logs = true
    vpc_id           = "vpc-0123456789abcdef0"
  }

  assert {
    condition     = length(aws_ssm_association.datadog_agent_byoc_logs) == 1
    error_message = "A server plus a cluster plus BYOC should create the BYOC Logs log-tailing association."
  }

  assert {
    condition     = contains([for t in aws_ssm_association.datadog_agent_byoc_logs[0].targets : t.key], "tag:os")
    error_message = "The BYOC Logs log-tailing association should target servers by os, or it also runs on the cluster's nodes."
  }
}

run "byoc_log_tailing_without_a_cluster" {
  command = plan

  variables {
    create_server    = true
    server_os        = ["linux"]
    cluster_enabled  = false
    enable_byoc_logs = true
  }

  assert {
    condition     = length(aws_ssm_association.datadog_agent_byoc_logs) == 0
    error_message = "Without a cluster there is no BYOC Logs ingress to tail, and creating the association indexes an empty data source."
  }
}

# With the OpenTelemetry collector the Operator, the DatadogAgent and the Operator's API key are
# left out; the application key stays
# because BYOC Logs's deregistration reads it.
run "cluster_with_otelcol_skips_the_operator" {
  command = plan

  variables {
    observability_collector = "otelcol"
    cluster_enabled         = true
    cluster_name            = "quicklab-ab12-cluster"
    enable_byoc_logs        = true
    vpc_id                  = "vpc-0123456789abcdef0"
  }

  assert {
    condition     = length(helm_release.datadog_operator) + length(terraform_data.datadog_agent_secrets) + length(local_file.datadog_agent_manifest) + length(terraform_data.datadog_agent_manifest) == 0
    error_message = "observability_collector = \"otelcol\" should suppress the Datadog Operator and the DatadogAgent."
  }

  assert {
    condition     = !contains(keys(datadog_api_key.this), "kubernetes-operator") && contains(keys(datadog_application_key.this), "kubernetes-operator")
    error_message = "With \"otelcol\", only the kubernetes-operator application key (for BYOC Logs) should remain, got API keys: ${join(", ", keys(datadog_api_key.this))}"
  }

  assert {
    condition     = length(helm_release.byoc_logs) == 1
    error_message = "BYOC Logs doesn't need the Operator and should still deploy with \"otelcol\"."
  }
}

run "unknown_collector_is_rejected" {
  command = plan

  variables {
    observability_collector = "ddot"
  }

  expect_failures = [var.observability_collector]
}
