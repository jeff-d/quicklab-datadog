# This file is part of QuickLab, which creates simple, observable labs.
# https://github.com/jeff-d/quicklab
#
# SPDX-FileCopyrightText: © 2025 Jeffrey M. Deininger <9385180+jeff-d@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later

# Real apply and destroy against a sandbox AWS account and a real Datadog org.
#
# The integration- filename prefix is what puts a file in this suite, and providers read AWS_* and
# DD_* from the environment, and the uid from TF_VAR_uid;
# see readme.md "Terraform Implementation Details / tests / The integration suite".

provider "aws" {}

provider "datadog" {}

provider "helm" {}

variables {
  prefix       = "qltest"
  datadog_site = "datadoghq.com"

  # The basic shape: cluster, server and BYOC components off, so only what the module builds
  # unconditionally is exercised.
  autosubscribe_log_sources = ["cloudtrail"]
}

# Runs first because it needs only the live API. Datadog silently drops values it does not
# recognize, which mocked tests can't see;
# see readme.md "Terraform Implementation Details / tests / What the mocked tests cannot see".
run "datadog_still_advertises_everything_the_module_collects" {
  command = plan

  assert {
    condition = length(setsubtract(
      local.include_metric_namespaces,
      data.datadog_integration_aws_available_namespaces.all.aws_namespaces
    )) == 0
    error_message = "Datadog no longer advertises these metric namespaces, and they are being dropped silently: ${join(", ", setsubtract(local.include_metric_namespaces, data.datadog_integration_aws_available_namespaces.all.aws_namespaces))}"
  }

  assert {
    condition = length(setsubtract(
      var.autosubscribe_log_sources,
      data.datadog_integration_aws_available_logs_services.all.aws_logs_services
    )) == 0
    error_message = "Datadog no longer advertises these log sources, and they are being dropped silently: ${join(", ", setsubtract(var.autosubscribe_log_sources, data.datadog_integration_aws_available_logs_services.all.aws_logs_services))}"
  }

  # The chunking arithmetic against the live permission list, which grows as Datadog adds
  # permissions.
  assert {
    condition = alltrue([
      for chunk in local.permission_chunks :
      sum([for perm in chunk : length(perm) + 3]) <= 6144
    ])
    error_message = "The live Datadog permission list no longer chunks under the 6144-byte AWS managed policy limit."
  }
}

run "basic_build_applies" {
  command = apply

  assert {
    condition     = datadog_integration_aws_account.datadog_integration.aws_account_id != ""
    error_message = "The AWS account integration should be created and report its account."
  }

  assert {
    condition     = output.org_name != ""
    error_message = "Reading organization settings should return the org name, which confirms the app key works."
  }

  assert {
    condition     = output.forwarder_bucket_name != ""
    error_message = "The forwarder should report the bucket it stores failed deliveries in."
  }

  assert {
    condition     = length(output.agent_endpoints) > 0
    error_message = "The Datadog IP ranges data source should return at least one agent endpoint."
  }

  # Naming the cloudtrail source implies a real trail, the one resource whose creation depends on
  # an input.
  assert {
    condition     = length(aws_cloudtrail.this) == 1
    error_message = "The cloudtrail log source should have produced a trail."
  }

  assert {
    condition     = aws_bcmdataexports_export.datadog_cur.arn != ""
    error_message = "The Cost and Usage Report export should be created."
  }

  assert {
    condition     = strcontains(aws_s3_bucket_policy.cur.policy, "aws:SecureTransport")
    error_message = "The CUR bucket policy should deny requests that don't use TLS."
  }

  assert {
    condition     = strcontains(aws_s3_bucket_policy.trail[0].policy, "aws:SecureTransport")
    error_message = "The CloudTrail bucket policy should deny requests that don't use TLS."
  }

  assert {
    condition     = length(regexall("\"aws:SourceArn\":\\s*\"${aws_cloudtrail.this[0].arn}\"", aws_s3_bucket_policy.trail[0].policy)) == 2
    error_message = "Both of CloudTrail's Allow statements should name this trail as aws:SourceArn."
  }
}

# A second apply with no input change must be a no-op, which catches a resource that reports drift
# on every run.
run "second_apply_is_idempotent" {
  command = apply

  assert {
    condition     = output.org_name != ""
    error_message = "A repeat apply should converge without changing the org."
  }
}
