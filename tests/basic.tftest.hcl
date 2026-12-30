# This file is part of QuickLab, which creates simple, observable labs.
# https://github.com/jeff-d/quicklab
#
# SPDX-FileCopyrightText: © 2025 Jeffrey M. Deininger <9385180+jeff-d@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later

# The basic build: the Datadog overlay with every QuickLab component switched off.

# Providers that reach a network are mocked; random and local run for real, because random can't
# be mocked here.
# See readme.md "Terraform Implementation Details / tests / The random and local providers are
# used for real".
mock_provider "aws" { source = "./tests/mocks/aws" }
mock_provider "datadog" { source = "./tests/mocks/datadog" }
mock_provider "helm" {}
mock_provider "http" { source = "./tests/mocks/http" }

variables {
  prefix = "quicklab"
  uid    = "ab12"

  # Valid in both Datadog's site list and the forwarder module's allowlist; see readme.md
  # "Terraform Implementation Details / tests / Tests pin datadog_site to datadoghq.com".
  datadog_site = "datadoghq.com"
}

run "basic_build" {
  command = plan

  assert {
    condition = keys(datadog_api_key.this) == [
      "agent-installation", "log-forwarder", "workflow-automation",
    ]
    error_message = "A basic build should mint exactly the three baseline API keys, got: ${join(", ", keys(datadog_api_key.this))}"
  }

  assert {
    condition     = keys(datadog_application_key.this) == ["workflow-automation"]
    error_message = "A basic build should mint exactly one application key, got: ${join(", ", keys(datadog_application_key.this))}"
  }

  assert {
    condition     = keys(datadog_app_key_registration.this) == ["workflow-automation"]
    error_message = "Only the workflow-automation application key is registered for Datadog Actions, got: ${join(", ", keys(datadog_app_key_registration.this))}"
  }

  assert {
    condition     = [for k, v in datadog_api_key.this : k if v.remote_config_read_enabled] == ["agent-installation"]
    error_message = "Remote Configuration should be on only for the key the Agents install with, got: ${join(", ", [for k, v in datadog_api_key.this : k if v.remote_config_read_enabled])}"
  }

  assert {
    condition     = alltrue([for k, v in datadog_application_key.this : length(v.scopes) > 0])
    error_message = "Every application key must carry scopes; a key without them has the full access of its owner."
  }

  assert {
    condition     = datadog_application_key.this["workflow-automation"].scopes == toset(["agent_upgrade_write", "fleet_policies_write", "cloud_cost_management_read"])
    error_message = "The workflow-automation application key should carry the Fleet and Cloud Cost Management scopes only, got: ${join(", ", datadog_application_key.this["workflow-automation"].scopes)}"
  }

  # Each key, api and app alike, gets exactly one Secrets Manager secret.
  assert {
    condition     = length(module.datadog_secrets) == 4
    error_message = "Expected 4 secrets (3 API keys + 1 app key), got ${length(module.datadog_secrets)}."
  }
}

run "basic_build_creates_no_component_resources" {
  command = plan

  assert {
    condition     = length(helm_release.datadog_operator) == 0
    error_message = "The Datadog Operator requires cluster_enabled."
  }

  assert {
    condition     = length(helm_release.byoc_logs) == 0
    error_message = "BYOC Logs requires both cluster_enabled and enable_byoc_logs."
  }

  assert {
    condition     = length(aws_s3_bucket.byoc_logs) == 0
    error_message = "The BYOC Logs bucket requires both cluster_enabled and enable_byoc_logs."
  }

  assert {
    condition     = length(aws_ssm_association.server_install) == 0
    error_message = "Agent installation requires create_server."
  }

  assert {
    condition     = length(datadog_action_connection.datadog) == 0
    error_message = "The Datadog action connection holds the workflow keys and only the server Agent workflow uses it, so it requires a server Agent."
  }

  assert {
    condition     = length(aws_cloudtrail.this) == 0
    error_message = "A trail is only created when \"cloudtrail\" is in autosubscribe_log_sources."
  }
}

run "basic_build_creates_the_integration" {
  command = plan

  assert {
    condition     = length(aws_iam_policy.datadog_aws_integration) > 0
    error_message = "The cross-account integration policy should always be created."
  }

  assert {
    condition     = aws_iam_role.datadog_aws_integration.name == "quicklab-ab12-DatadogIntegrationRole"
    error_message = "Unexpected integration role name: ${aws_iam_role.datadog_aws_integration.name}"
  }
}

# Name lengths are asserted against AWS's hard limits rather than eyeballed.
run "generated_names_fit_aws_limits" {
  command = plan

  assert {
    condition     = length(aws_iam_role.datadog_aws_integration.name) <= 64
    error_message = "IAM role names are limited to 64 characters."
  }

  assert {
    condition     = alltrue([for p in aws_iam_policy.datadog_aws_integration : length(p.name) <= 128])
    error_message = "IAM policy names are limited to 128 characters."
  }

  assert {
    condition     = length(aws_s3_bucket.cur.bucket_prefix) <= 37
    error_message = "S3 bucket_prefix is limited to 37 characters so AWS can append a unique suffix within the 63-character bucket name limit."
  }
}
