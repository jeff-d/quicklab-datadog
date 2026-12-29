# This file is part of QuickLab, which creates simple, observable labs.
# https://github.com/jeff-d/quicklab
#
# SPDX-FileCopyrightText: © 2025 Jeffrey M. Deininger <9385180+jeff-d@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later


data "aws_partition" "current" {}

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  module       = "datadog"
  datadog_tags = merge(var.datadog_tags, { "quicklab-id" = var.uid })

  quicklab_cluster_enabled = var.cluster_enabled # the caller's flag, not derived from cluster_name

  datadog_api_keys = {
    for k, v in {
      agent-installation  = { remote_config = true }
      workflow-automation = {}
      log-forwarder       = {}
      byoc-logs           = { enabled = var.enable_byoc_logs }
      kubernetes-operator = { enabled = local.cluster_agent, remote_config = true }
    } : k => merge({ enabled = true, remote_config = false }, v) if try(v.enabled, true)
  }

  datadog_app_keys = {
    for k, v in {
      workflow-automation = { actions = true, scopes = ["agent_upgrade_write", "fleet_policies_write", "cloud_cost_management_read"] }
      agent-installation  = { enabled = local.cluster_agent, scopes = ["timeseries_query"] }
      kubernetes-operator = { enabled = local.quicklab_cluster_enabled, scopes = ["remote_configuration_read", "logs_read_data", "logs_modify_indexes"] } # BYOC logs reads this key during deregistration
    } : k => merge({ enabled = true, actions = false }, v) if try(v.enabled, true)
  }
}

resource "datadog_api_key" "this" {
  for_each                   = local.datadog_api_keys
  name                       = "${var.prefix}-${var.uid}-${each.key}"
  remote_config_read_enabled = each.value.remote_config
}

resource "datadog_application_key" "this" {
  for_each = local.datadog_app_keys
  name     = "${var.prefix}-${var.uid}-${each.key}"
  scopes   = each.value.scopes
}

resource "datadog_app_key_registration" "this" {
  for_each = { for k, v in local.datadog_app_keys : k => v if v.actions }
  id       = datadog_application_key.this[each.key].id
}

module "datadog_secrets" {
  for_each = merge(
    { for name in keys(local.datadog_api_keys) : "api-key-${name}" => name },
    { for name in keys(local.datadog_app_keys) : "app-key-${name}" => name }
  )
  source  = "terraform-aws-modules/secrets-manager/aws"
  version = "~> 2.1.0"

  name                     = "${var.prefix}-${var.uid}-${local.module}-${each.key}"
  description              = "Datadog ${startswith(each.key, "app-key") ? "Application" : "API"} Key: ${each.value}"
  recovery_window_in_days  = 0
  secret_string_wo         = startswith(each.key, "app-key") ? datadog_application_key.this[each.value].key : datadog_api_key.this[each.value].key
  secret_string_wo_version = 1 # increment to manually rotate on next apply (rare, as secrets will be removed and replaced when changing var.observability_backend)
  block_public_policy      = true

  tags = merge(var.cloud_resource_tags, { Name = "${var.prefix}-${var.uid}-${local.module}-${each.key}-secret" })
}

# waits until IAM shows the role's policies, before Datadog assumes the role; see readme.md "Terraform Implementation Details / main.tf"
# datadog_integration_aws_account depends on this, so it must not be listed here.
resource "terraform_data" "datadog_aws_integration_ready" {
  depends_on = [
    aws_iam_role_policy_attachment.datadog_cur_access,
    aws_iam_role_policy_attachment.datadog_aws_integration,
  ]

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"] # bash, for -o pipefail
    command     = <<-EOT
    set -euo pipefail
    ATTEMPTS=0
    MAX_ATTEMPTS=30
    while true; do
      ATTACHED=$(aws iam list-attached-role-policies --role-name "$ROLE_NAME" --query "AttachedPolicies[].PolicyArn" --output text 2>/dev/null | tr '\t' '\n' || true)
      MISSING=""
      for ARN in $POLICY_ARNS; do
        grep -qxF "$ARN" <<<"$ATTACHED" || MISSING="$MISSING $ARN"
      done
      if [ -z "$MISSING" ]; then
        echo "All IAM policies are attached to role $ROLE_NAME"
        break
      fi
      ATTEMPTS=$((ATTEMPTS + 1))
      if [ "$ATTEMPTS" -ge "$MAX_ATTEMPTS" ]; then
        echo "Timed out waiting for$MISSING to be attached to $ROLE_NAME" >&2
        exit 1
      fi
      sleep 10
    done
    EOT
    environment = {
      ROLE_NAME   = aws_iam_role.datadog_aws_integration.name
      POLICY_ARNS = join(" ", concat([aws_iam_policy.datadog_cur_access.arn], aws_iam_policy.datadog_aws_integration[*].arn))
    }
  }
}
