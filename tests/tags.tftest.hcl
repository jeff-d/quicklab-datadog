# This file is part of QuickLab, which creates simple, observable labs.
# https://github.com/jeff-d/quicklab
#
# SPDX-FileCopyrightText: © 2025 Jeffrey M. Deininger <9385180+jeff-d@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later

# Every taggable AWS resource the root module declares carries cloud_resource_tags, in a build with
# everything on. The resources inside the four module calls are out of reach of a root-module test;
# see readme.md "Terraform Implementation Details / tests".

mock_provider "aws" { source = "./tests/mocks/aws" }
mock_provider "datadog" { source = "./tests/mocks/datadog" }
mock_provider "helm" {}
mock_provider "http" { source = "./tests/mocks/http" }

variables {
  prefix                    = "quicklab"
  uid                       = "ab12"
  datadog_site              = "datadoghq.com"
  cloud_resource_tags       = { probe = "1" }
  autosubscribe_log_sources = ["cloudtrail"]
  create_server             = true
  server_os                 = ["linux"]
  cluster_enabled           = true
  cluster_name              = "quicklab-ab12-cluster"
  enable_byoc_logs          = true
  vpc_id                    = "vpc-0123456789abcdef0"
}

run "every_taggable_resource_carries_the_cloud_resource_tags" {
  command = plan

  assert {
    condition = length([
      for name, tags in {
        "aws_iam_policy.datadog_aws_integration"      = aws_iam_policy.datadog_aws_integration[0].tags
        "aws_iam_role.datadog_aws_integration"        = aws_iam_role.datadog_aws_integration.tags
        "aws_iam_policy.datadog_cur_access"           = aws_iam_policy.datadog_cur_access.tags
        "aws_s3_bucket.cur"                           = aws_s3_bucket.cur.tags
        "aws_bcmdataexports_export.datadog_cur"       = aws_bcmdataexports_export.datadog_cur.tags
        "aws_s3_bucket.trail"                         = aws_s3_bucket.trail[0].tags
        "aws_cloudtrail.this"                         = aws_cloudtrail.this[0].tags
        "aws_iam_policy.datadog_cloudtrail_policy"    = aws_iam_policy.datadog_cloudtrail_policy[0].tags
        "aws_s3_bucket.byoc_logs"                     = aws_s3_bucket.byoc_logs[0].tags
        "aws_iam_policy.byoc_logs"                    = aws_iam_policy.byoc_logs[0].tags
        "aws_iam_role.byoc_logs_pod_identity"         = aws_iam_role.byoc_logs_pod_identity[0].tags
        "aws_eks_pod_identity_association.byoc_logs"  = aws_eks_pod_identity_association.byoc_logs[0].tags
        "aws_secretsmanager_secret.byoc_logs_ingress" = aws_secretsmanager_secret.byoc_logs_ingress_endpoint[0].tags
        "aws_ssm_association.server_install"          = aws_ssm_association.server_install["linux"].tags
        "aws_ssm_association.datadog_agent_log_perms" = aws_ssm_association.datadog_agent_log_permissions[0].tags
        "aws_ssm_association.datadog_agent_byoc_logs" = aws_ssm_association.datadog_agent_byoc_logs[0].tags
      } : name if lookup(tags, "probe", null) != "1"
    ]) == 0
    error_message = "These resources don't carry cloud_resource_tags: ${join(", ", [
      for name, tags in {
        "aws_iam_policy.datadog_aws_integration"      = aws_iam_policy.datadog_aws_integration[0].tags
        "aws_iam_role.datadog_aws_integration"        = aws_iam_role.datadog_aws_integration.tags
        "aws_iam_policy.datadog_cur_access"           = aws_iam_policy.datadog_cur_access.tags
        "aws_s3_bucket.cur"                           = aws_s3_bucket.cur.tags
        "aws_bcmdataexports_export.datadog_cur"       = aws_bcmdataexports_export.datadog_cur.tags
        "aws_s3_bucket.trail"                         = aws_s3_bucket.trail[0].tags
        "aws_cloudtrail.this"                         = aws_cloudtrail.this[0].tags
        "aws_iam_policy.datadog_cloudtrail_policy"    = aws_iam_policy.datadog_cloudtrail_policy[0].tags
        "aws_s3_bucket.byoc_logs"                     = aws_s3_bucket.byoc_logs[0].tags
        "aws_iam_policy.byoc_logs"                    = aws_iam_policy.byoc_logs[0].tags
        "aws_iam_role.byoc_logs_pod_identity"         = aws_iam_role.byoc_logs_pod_identity[0].tags
        "aws_eks_pod_identity_association.byoc_logs"  = aws_eks_pod_identity_association.byoc_logs[0].tags
        "aws_secretsmanager_secret.byoc_logs_ingress" = aws_secretsmanager_secret.byoc_logs_ingress_endpoint[0].tags
        "aws_ssm_association.server_install"          = aws_ssm_association.server_install["linux"].tags
        "aws_ssm_association.datadog_agent_log_perms" = aws_ssm_association.datadog_agent_log_permissions[0].tags
        "aws_ssm_association.datadog_agent_byoc_logs" = aws_ssm_association.datadog_agent_byoc_logs[0].tags
      } : name if lookup(tags, "probe", null) != "1"
    ])}"
  }
}
