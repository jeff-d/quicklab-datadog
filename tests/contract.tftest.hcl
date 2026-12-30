# This file is part of QuickLab, which creates simple, observable labs.
# https://github.com/jeff-d/quicklab
#
# SPDX-FileCopyrightText: © 2025 Jeffrey M. Deininger <9385180+jeff-d@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later

# The module's input contract: what it accepts and, more importantly, what it refuses.

mock_provider "aws" { source = "./tests/mocks/aws" }
mock_provider "datadog" { source = "./tests/mocks/datadog" }
mock_provider "helm" {}
mock_provider "http" { source = "./tests/mocks/http" }

variables {
  prefix       = "quicklab"
  uid          = "ab12"
  datadog_site = "datadoghq.com"
}

## datadog_site

run "rejects_a_region_code_in_place_of_a_site" {
  command = plan

  variables {
    datadog_site = "US1"
  }

  expect_failures = [var.datadog_site]
}

run "rejects_a_site_domain_that_does_not_exist" {
  command = plan

  # Plausible and wrong: Datadog publishes datadoghq.eu and us3.datadoghq.com, but no
  # us3.datadoghq.eu.
  variables {
    datadog_site = "us3.datadoghq.eu"
  }

  expect_failures = [var.datadog_site]
}

run "accepts_a_published_site_parameter" {
  command = plan

  variables {
    datadog_site = "us3.datadoghq.com"
  }

  assert {
    condition     = length(aws_iam_role.datadog_aws_integration.name) > 0
    error_message = "A published site parameter should plan cleanly."
  }
}

run "rejects_a_govcloud_site" {
  command = plan

  variables {
    datadog_site = "ddog-gov.com"
  }

  expect_failures = [var.datadog_site]
}

run "accepts_the_uk1_site" {
  command = plan

  variables {
    datadog_site = "uk1.datadoghq.com"
  }

  assert {
    condition     = length(aws_iam_role.datadog_aws_integration.name) > 0
    error_message = "uk1.datadoghq.com is a published site and the forwarder module accepts it from 2.0.2, so it should plan cleanly."
  }
}

## server_os

run "rejects_an_unsupported_server_os" {
  command = plan

  variables {
    create_server = true
    server_os     = ["macos"]
  }

  expect_failures = [var.server_os]
}

# The original can(contains(...)) condition was vacuous; see readme.md "Terraform Implementation
# Details / tests / The contract tests".
run "rejects_an_unsupported_os_alongside_a_supported_one" {
  command = plan

  variables {
    create_server = true
    server_os     = ["linux", "macos"]
  }

  expect_failures = [var.server_os]
}

run "rejects_a_case_variant_of_a_supported_os" {
  command = plan

  variables {
    create_server = true
    server_os     = ["Linux"]
  }

  expect_failures = [var.server_os]
}

run "accepts_both_supported_operating_systems" {
  command = plan

  variables {
    create_server = true
    server_os     = ["linux", "windows"]
  }

  assert {
    condition     = length(aws_ssm_association.server_install) == 2
    error_message = "Both supported operating systems should be accepted."
  }
}

## byoc_logs_retention
#
# A zero-day lifecycle expiration deletes objects as soon as they land.

run "rejects_zero_byoc_logs_retention" {
  command = plan

  variables {
    byoc_logs_retention = 0
  }

  expect_failures = [var.byoc_logs_retention]
}

run "rejects_negative_byoc_logs_retention" {
  command = plan

  variables {
    byoc_logs_retention = -1
  }

  expect_failures = [var.byoc_logs_retention]
}

## The secrets the caller reads by name
#
# See readme.md "Terraform Implementation Details / byoc-logs.tf / Two secrets are an interface
# for the caller".

run "names_the_ingress_endpoint_secret_the_way_the_caller_does" {
  command = plan

  variables {
    cluster_enabled  = true
    cluster_name     = "quicklab-ab12-cluster"
    enable_byoc_logs = true
    vpc_id           = "vpc-0123456789abcdef0"
  }

  assert {
    condition     = aws_secretsmanager_secret.byoc_logs_ingress_endpoint[0].name == "quicklab-ab12-byoc-logs-ingress-endpoint"
    error_message = "The ingress endpoint secret should be named <prefix>-<uid>-byoc-logs-ingress-endpoint, the name the caller's collector configuration reads, got: ${aws_secretsmanager_secret.byoc_logs_ingress_endpoint[0].name}"
  }
}

run "names_the_collectors_api_key_secret_the_way_the_caller_does" {
  command = plan

  assert {
    condition     = module.datadog_secrets["api-key-agent-installation"].secret_name == "quicklab-ab12-datadog-api-key-agent-installation"
    error_message = "The agent-installation API key secret should be named <prefix>-<uid>-datadog-api-key-agent-installation, the name the caller's collector configuration reads, got: ${module.datadog_secrets["api-key-agent-installation"].secret_name}"
  }
}

## The config workflow's hostname input
#
# The input has no default, so a trigger that omits the hostname fails; see readme.md "Terraform
# Implementation Details / agent.tf / The config workflow's hostname input has no default".

run "the_config_workflow_requires_the_agent_hostname" {
  command = apply

  plan_options {
    target = [datadog_workflow_automation.agent_config]
  }

  variables {
    create_server = true
    server_os     = ["linux"]
  }

  assert {
    condition = length([
      for p in jsondecode(datadog_workflow_automation.agent_config[0].spec_json).inputSchema.parameters :
      p if p.name == "datadog_agent_hostname" && !contains(keys(p), "defaultValue")
    ]) == 1
    error_message = "The workflow's datadog_agent_hostname input should exist and have no defaultValue."
  }
}

run "the_config_workflow_calls_the_api_on_the_datadog_site" {
  command = apply

  plan_options {
    target = [datadog_workflow_automation.agent_config]
  }

  variables {
    create_server = true
    server_os     = ["linux"]
    datadog_site  = "datadoghq.eu"
  }

  assert {
    condition     = strcontains(datadog_workflow_automation.agent_config[0].spec_json, "https://api.datadoghq.eu/api/unstable/fleet/deployments/configure")
    error_message = "The workflow's Fleet Automation request should go to the API host of datadog_site, not to api.datadoghq.com."
  }
}

## The Datadog action connection

run "the_action_connection_follows_the_datadog_site" {
  command = plan

  variables {
    datadog_site  = "us3.datadoghq.com"
    create_server = true
    server_os     = ["linux"]
  }

  assert {
    condition     = datadog_action_connection.datadog[0].datadog.api_key.datacenter == "us3.datadoghq.com"
    error_message = "The Datadog action connection's datacenter should be the module's datadog_site."
  }
}

## Required and optional inputs
#
# prefix, uid and datadog_site are the module's required inputs; this run sets nothing else.

run "prefix_uid_and_datadog_site_are_the_required_inputs" {
  command = plan

  assert {
    condition     = length(datadog_api_key.this) == 3
    error_message = "The module should plan with no inputs beyond prefix, uid, and datadog_site."
  }
}
