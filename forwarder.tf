# This file is part of QuickLab, which creates simple, observable labs.
# https://github.com/jeff-d/quicklab
#
# SPDX-FileCopyrightText: © 2025 Jeffrey M. Deininger <9385180+jeff-d@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later

module "datadog_forwarder" {
  source  = "DataDog/log-lambda-forwarder-datadog/aws"
  version = "~> 1.0"
  tags    = local.cloud_resource_tags # tag the AWS resources this module creates

  # Parameters reference: https://docs.datadoghq.com/logs/guide/forwarder/?tab=manual#parameters

  create_dd_api_key_secret = false
  dd_api_key_secret_arn    = module.datadog_secrets["api-key-log-forwarder"].secret_arn
  dd_site                  = var.datadog_site
  # the ALB listens on HTTP:80 only; see readme.md "Terraform Implementation Details / forwarder.tf"
  dd_url    = var.enable_byoc_logs ? try(data.aws_lb.byoc_logs_ingress[0].dns_name, null) : null
  dd_port   = var.enable_byoc_logs ? "80" : null
  dd_no_ssl = var.enable_byoc_logs ? "true" : null

  dd_forwarder_bucket_name = "${var.prefix}-${var.uid}-${local.module}-forwarder-${data.aws_region.current.region}" #? how to treat as a prefix to avoid name-collision provision failures

  # Lambda function
  function_name = "${var.prefix}-${var.uid}-datadog-forwarder"
  layer_version = "93" # default: "latest" #! 94 is broken due to python 3.14 upgrade: https://github.com/DataDog/terraform-aws-log-lambda-forwarder-datadog/pull/22
  # reserved_concurrency  = 10
  log_retention_in_days = 1
  dd_max_workers        = null
  dd_enhanced_metrics   = false  # adds additional custom metrics used to inspect the Forwarder function's performance
  dd_log_level          = "WARN" # log level for the Forwarder function. DEBUG|INFO|WARN|ERROR|CRITICAL (default: "WARN")

  # Log transmission
  dd_use_compression   = true
  dd_compression_level = 9
  # dd_multiline_log_regex_pattern = "\d{2}\/\d{2}\/\d{4}" # use to detect multi-line logs from S3 beginning with pattern “11/10/2014”
  # dd_tags = join(",", [for k, v in local.datadog_tags : "${k}:${v}" if v != null]) # a comma-separated string of key:value pairs to tag the telemetry forwarded to Datadog.

  # Log scrubbing
  redact_email = false
  redact_ip    = false

  # Log filtering
  exclude_at_match = null

  # Advanced
  #
  # tag 'enrichment' is done by the Datadog backend by default for S3 and Cloudwatch
  # tag collisions can occur if AWS tags on the bucket or log group exist for Datadog reserved tag keys (e.g. service, env, host, team)  
  # dd_enrich_s3_tags = false 
  dd_enrich_cloudwatch_tags = true

  # tag 'fetching' is done by the Forwarder during transmission (increases Forwarder overhead)
  # tags_cache_ttl_seconds = 60 # (integer) default: 300
  # dd_fetch_lambda_tags         = false
  dd_fetch_step_functions_tags = true

  dd_step_functions_trace_enabled = true

  # EventBridge and DLQ
  dd_store_failed_events          = true
  dd_schedule_retry_failed_events = true
  # dd_schedule_retry_interval = 6 # (integer) default: 6

}
