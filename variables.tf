# This file is part of QuickLab, which creates simple, observable labs.
# https://github.com/jeff-d/quicklab
#
# SPDX-FileCopyrightText: © 2025 Jeffrey M. Deininger <9385180+jeff-d@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later

variable "prefix" {
  type        = string
  description = "Prefix of every resource name the module creates, as `<prefix>-<uid>-…`."
  default     = null
}
variable "uid" {
  type        = string
  description = "QuickLab Lab ID, the second part of every resource name."
  default     = null
}
variable "vpc_id" {
  type        = string
  default     = null
  description = "ID of the VPC hosting CloudPrem. Only read when `cluster_enabled` and `create_byoc_k8s_deployments` are both true; omit otherwise."
}
variable "datadog_site" {
  type        = string
  description = "Datadog site parameter in domain form (e.g. datadoghq.com), not the region code (e.g. US1). Reference: https://docs.datadoghq.com/getting_started/site/#access-the-datadog-site"

  validation {
    condition = contains([
      "datadoghq.com", "us3.datadoghq.com", "us5.datadoghq.com",
      "datadoghq.eu", "uk1.datadoghq.com",
      "ddog-gov.com", "us2.ddog-gov.com",
      "ap1.datadoghq.com", "ap2.datadoghq.com",
    ], var.datadog_site)
    error_message = "Must be a Datadog site parameter in domain form (e.g. datadoghq.com), not a region code (e.g. US1). Reference: https://docs.datadoghq.com/getting_started/site/#access-the-datadog-site"
  }
}
variable "cloud_resource_tags" {
  description = "Tags added to every AWS resource."
  type        = map(string)
  default     = {}
}
variable "datadog_tags" {
  description = "Tags added to every Datadog resource and to collected telemetry."
  type        = map(string)
  default     = {}
}
variable "integration_role_name" {
  type        = string
  description = "Name of the cross-account IAM role for the Datadog AWS integration. The default name gets the `<prefix>-<uid>-` prefix; any other name is used as given."
  default     = "DatadogIntegrationRole"
}
variable "autosubscribe_log_sources" {
  type        = list(string)
  description = "Log-ready AWS services to subscribe automatically to the Datadog Forwarder Lambda function."
  default     = []
}
variable "create_server" {
  type        = bool
  description = "Whether the caller creates QuickLab servers. Gates the module's server resources, together with `server_os`."
  default     = false
}
variable "server_os" {
  type        = list(string)
  description = "Operating systems of the QuickLab servers: `linux` and/or `windows`."
  default     = []
  validation {
    condition     = alltrue([for os in var.server_os : contains(["linux", "windows"], os)])
    error_message = "These list items must be \"linux\" and/or \"windows\" (case-sensitive)."
  }
}
variable "observability_collector" {
  type        = string
  description = "The collector on QuickLab servers: \"ddagent\" (the Datadog Agent, installed by this module) or \"otelcol\" (the OpenTelemetry Collector, installed by the caller)."
  default     = "ddagent"

  validation {
    condition     = contains(["ddagent", "otelcol"], var.observability_collector)
    error_message = "Must be \"ddagent\" or \"otelcol\"."
  }
}
variable "cluster_name" {
  type        = string
  default     = null
  description = "Name of the EKS cluster to integrate with Datadog. Set to null (or omit) when no QuickLab cluster is provisioned."
}
variable "apm_instrumentation_namespaces" {
  type        = list(string)
  default     = []
  description = "Namespaces single-step instrumentation injects into. Empty (the default) instruments the whole cluster."
}
variable "cluster_enabled" {
  type        = bool
  default     = false
  description = "Whether the caller's Cluster component is enabled. Gates the module's cluster resources. Pass the caller's `create_cluster`, not a value derived from `cluster_name`, which is unknown until apply (see the readme)."
}
variable "create_byoc_k8s_deployments" {
  type        = bool
  description = "Deploys CloudPrem, Datadog's bring-your-own-cloud log store, in the cluster. Requires `cluster_enabled`."
  default     = false
}
variable "cloudprem_retention" {
  type        = number
  default     = 7
  description = "Days to retain logs in the CloudPrem index, in both its retention settings and the S3 bucket's lifecycle rule. Must be positive."

  validation {
    condition     = var.cloudprem_retention > 0
    error_message = "Must be a positive number of days: an S3 lifecycle expiration of 0 deletes objects immediately."
  }
}
variable "cloudprem_chart_version" {
  type        = string
  default     = null
  description = "CloudPrem Helm chart version. Null uses the newest chart from `helm.datadoghq.com`."
}
variable "enable_cloud_security" {
  type        = bool
  description = "Whether to enable Datadog Cloud Security products."
  default     = false
}
variable "kubeconfig_ready" {
  type        = any
  default     = null
  description = "Reference carrier, never read: orders `helm_release.datadog_operator`, `helm_release.cloudprem` and `terraform_data.cloudprem_secrets` after the Cluster component writes its kubeconfig (see the readme)."
}
variable "lbc_ready" {
  type        = any
  default     = null
  description = "Reference carrier, never read: orders `terraform_data.cloudprem_secrets` after the Cluster component's aws-load-balancer-controller release, so the controller outlives the CloudPrem release on destroy (see the readme)."
}
variable "karpenter_ready" {
  type        = any
  default     = null
  description = "Reference carrier, never read: orders `terraform_data.cloudprem_secrets` after the Cluster component's Karpenter NodePool and EC2NodeClass. Null when the cluster is disabled or `cluster_autoscaler` is not `karpenter` (see the readme)."
}
