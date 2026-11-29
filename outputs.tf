# This file is part of QuickLab, which creates simple, observable labs.
# https://github.com/jeff-d/quicklab
#
# SPDX-FileCopyrightText: © 2025 Jeffrey M. Deininger <9385180+jeff-d@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later

data "datadog_ip_ranges" "org" {}

data "datadog_organization_settings" "this" {}

output "agent_endpoints" {
  description = "IPv4 ranges of the endpoints the Agents send data to, from Datadog's published IP ranges."
  value       = data.datadog_ip_ranges.org.agents_ipv4
}

output "org_name" {
  description = "Name of the Datadog organization the credentials belong to."
  value       = data.datadog_organization_settings.this.name
}

output "org_id" {
  description = "ID of the Datadog organization."
  value       = data.datadog_organization_settings.this.id
}

output "org_public_id" {
  description = "Public ID of the Datadog organization."
  value       = data.datadog_organization_settings.this.public_id
}

output "collection_bucket_name" {
  description = "S3 bucket where the Forwarder saves failed deliveries."
  value       = module.datadog_forwarder.forwarder_bucket_name
}

output "byoc_logs_db_password" {
  description = "Password of the BYOC Logs database."
  value       = try(random_password.byoc_logs_db[0].result, null)
  sensitive   = true
}

output "byoc_logs_ingress_endpoint" {
  description = "DNS name of the BYOC Logs Ingress ALB."
  value       = try(data.aws_lb.byoc_logs_ingress[0].dns_name, null)
}

output "byoc_logs_indexer_endpoint" {
  description = "Internal Kubernetes service endpoint of the BYOC Logs indexer."
  value       = local.quicklab_cluster_enabled && var.enable_byoc_logs ? "http://${local.byoc_logs.helm_release}-indexer.${local.byoc_logs.namespace}.svc.cluster.local:7280" : null
}
