# This file is part of QuickLab, which creates simple, observable labs.
# https://github.com/jeff-d/quicklab
#
# SPDX-FileCopyrightText: © 2025 Jeffrey M. Deininger <9385180+jeff-d@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later


data "aws_partition" "current" {}

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  module              = "datadog"
  cloud_resource_tags = merge(var.cloud_resource_tags, {})
  datadog_tags        = merge(var.datadog_tags, { "quicklab-id" = var.uid })

  quicklab_cluster_enabled = var.cluster_enabled # the caller's flag, not derived from cluster_name

  datadog_secrets = {
    api_keys = concat(["agent-installation", "workflow-automation", "log-forwarder"], var.enable_byoc_logs ? ["byoc-logs"] : [], local.cluster_agent ? ["kubernetes-operator"] : [])
    app_keys = concat(["workflow-automation"], local.quicklab_cluster_enabled ? ["kubernetes-operator"] : []) # BYOC logs reads the kubernetes-operator application key during deregistration
  }
}

resource "datadog_api_key" "this" {
  for_each                   = toset(local.datadog_secrets.api_keys)
  name                       = "${var.prefix}-${var.uid}-${each.value}"
  remote_config_read_enabled = true
}

resource "datadog_application_key" "this" {
  for_each = toset(local.datadog_secrets.app_keys)
  name     = "${var.prefix}-${var.uid}-${each.value}"

  # add scopes to restrict user permissions
  # scopes = [] 
}

resource "datadog_app_key_registration" "this" {
  for_each = toset(local.datadog_secrets.app_keys)
  id       = datadog_application_key.this[each.value].id
}

module "datadog_secrets" {
  for_each = merge(
    { for name in local.datadog_secrets.api_keys : "api-key-${name}" => name },
    { for name in local.datadog_secrets.app_keys : "app-key-${name}" => name }
  )
  source  = "terraform-aws-modules/secrets-manager/aws"
  version = "~> 2.1.0"

  name                     = "${var.prefix}-${var.uid}-${local.module}-${each.key}"
  description              = "Datadog ${startswith(each.key, "app-key") ? "Application" : "API"} Key: ${each.value}"
  recovery_window_in_days  = 0
  secret_string_wo         = startswith(each.key, "app-key") ? datadog_application_key.this[each.value].key : datadog_api_key.this[each.value].key
  secret_string_wo_version = 1 # increment to manually rotate on next apply (rare, as secrets will be removed and replaced when changing var.observability_backend)
  block_public_policy      = true
  #? source_policy_documents = [data.aws_iam_policy_document.secret_resource_policy.json]

  tags = { Name = "${var.prefix}-${var.uid}-${local.module}-${each.key}-secret" }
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
      ATTACHED=$(aws iam list-attached-role-policies --role-name "$ROLE_NAME" --query "length(AttachedPolicies[?PolicyArn=='$POLICY_ARN'])" --output text 2>/dev/null || echo "0")
      if [ "$ATTACHED" != "0" ]; then
        echo "IAM policy $POLICY_ARN is attached to role $ROLE_NAME"
        break
      fi
      ATTEMPTS=$((ATTEMPTS + 1))
      if [ "$ATTEMPTS" -ge "$MAX_ATTEMPTS" ]; then
        echo "Timed out waiting for $POLICY_ARN to be attached to $ROLE_NAME" >&2
        exit 1
      fi
      sleep 10
    done
    EOT
    environment = {
      ROLE_NAME  = aws_iam_role.datadog_aws_integration.name
      POLICY_ARN = aws_iam_policy.datadog_cur_access.arn
    }
  }
}

/*

#! UNUSED

data "aws_iam_policy_document" "secret_resource_policy" {
  statement {
    sid    = "DatadogActionsReadSecrets"
    effect = "Allow"

    principals {
      type        = "AWS"
      identifiers = [aws_iam_role.datadog_aws_integration.arn]
    }

    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["arn:${data.aws_partition.current.partition}:secretsmanager:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:secret:${var.prefix}-${var.uid}-${local.module}*"]
  }
}

*/
