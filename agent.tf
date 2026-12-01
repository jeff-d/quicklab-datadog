locals {
  server_agent = var.create_server && var.observability_collector == "ddagent"
}

# install datadog agent via configuration management
resource "aws_ssm_association" "server_install" {
  for_each         = local.server_agent ? toset(var.server_os) : []
  name             = "arn:${data.aws_partition.current.partition}:ssm:${data.aws_region.current.region}:865078226113:document/datadog-agent-installation-${each.value}"
  association_name = "datadog-agent-installation-${each.value}_${var.prefix}-${var.uid}"
  parameters = merge(
    {
      action = "InstallOrUpgrade"                                        #! no default action specified for Windows document
      apikey = try(datadog_api_key.this["agent-installation"].key, null) #! secret leaks in: SSM State Manager -> Association ID -> Parameters
      site   = var.datadog_site
      # hostname = null                             
      tags = join(",", [for k, v in local.datadog_tags : "${k}:${v}" if v != null]) # a comma-separated string of key:value pairs
    }
  )

  targets {
    key    = "tag:os"
    values = [each.value]
  }

  targets {
    key    = "tag:quicklab-id"
    values = [var.uid]
  }

  lifecycle {
    replace_triggered_by = [datadog_api_key.this["agent-installation"].key, terraform_data.datadog_tags]
  }
}

# store datadog tags values in a resource to use with lifecycle replacement logic for the aws_ssm_association
resource "terraform_data" "datadog_tags" {
  input = var.datadog_tags
}

resource "aws_ssm_association" "datadog_agent_byoc_logs" {
  count            = local.quicklab_cluster_enabled && local.server_agent && var.enable_byoc_logs && contains(var.server_os, "linux") ? 1 : 0
  name             = "AWS-RunShellScript"
  association_name = "datadog-agent-byoc-logs_${var.prefix}-${var.uid}"

  # quicklab-id alone also matches the cluster's nodes
  targets {
    key    = "tag:os"
    values = ["linux"]
  }

  targets {
    key    = "tag:quicklab-id"
    values = [var.uid]
  }

  # waits for the Agent's unit, then sets its logs endpoint; see readme.md "Terraform Implementation Details / agent.tf"
  parameters = {
    commands = join("\n", [
      "for i in $(seq 60); do systemctl cat datadog-agent >/dev/null 2>&1 && break; sleep 10; done",
      "sudo touch /etc/datadog-agent/environment",
      "sudo sed -i '/^DD_LOGS_CONFIG_/d' /etc/datadog-agent/environment",
      "printf 'DD_LOGS_CONFIG_LOGS_DD_URL=http://${data.aws_lb.byoc_logs_ingress[0].dns_name}:80\\nDD_LOGS_CONFIG_FORCE_USE_HTTP=true\\nDD_LOGS_CONFIG_EXPECTED_TAGS_DURATION=87600h\\n' | sudo tee -a /etc/datadog-agent/environment",
      "sudo systemctl restart datadog-agent"
    ])
  }

  depends_on = [aws_secretsmanager_secret_version.byoc_logs_ingress_endpoint]
}

# grants the Agent the host permissions Fleet Automation can't set; see readme.md "Terraform Implementation Details / agent.tf"
resource "aws_ssm_association" "datadog_agent_log_permissions" {
  count            = local.server_agent && contains(var.server_os, "linux") ? 1 : 0
  name             = "AWS-RunShellScript"
  association_name = "datadog-agent-log-permissions_${var.prefix}-${var.uid}"

  targets {
    key    = "tag:os"
    values = ["linux"]
  }

  targets {
    key    = "tag:quicklab-id"
    values = [var.uid]
  }

  parameters = {
    commands = join("\n", [
      "for i in $(seq 60); do systemctl cat datadog-agent >/dev/null 2>&1 && break; sleep 10; done",
      "sudo usermod -aG systemd-journal dd-agent",
      "sudo sed -i '/^log_group\\s*=/d' /etc/audit/auditd.conf",
      "echo 'log_group = dd-agent' | sudo tee -a /etc/audit/auditd.conf",
      "sudo service auditd restart",
      "sudo systemctl restart datadog-agent"
    ])
  }
}

# enable Workflows to work with the Datadog API
#! no Datadog Action Connection resource exists in datadog terraform provider 3.83.0
resource "datadog_action_connection" "http" {
  name = "${var.prefix}-${var.uid}-actions-${local.module}-http"

  http {
    base_url = "https://api.${var.datadog_site}"

    token_auth {

      token {
        type  = "SECRET"
        name  = "apikey"
        value = datadog_api_key.this["workflow-automation"].key
      }

      header {
        name  = "DD-API-KEY"
        value = "{{ apikey }}"
      }

      token {
        type  = "SECRET"
        name  = "appkey" # token names must match regexp: "^[A-Za-z][A-Za-z\\\\d]*$\"
        value = datadog_application_key.this["workflow-automation"].key
      }

      header {
        name  = "DD-APPLICATION-KEY"
        value = "{{ appkey }}"
      }

      header {
        name  = "Accept"
        value = "application/json"
      }

    }
  }

  lifecycle { ignore_changes = [http] } #! suppresses supurious plan diff, but prevents detection of actual token change (must ignore whole http object due to lack of support for splat or index expressions)
}

# Workflow creates Fleet Automation configuration deployment
resource "datadog_workflow_automation" "agent_config" {
  count       = local.server_agent ? 1 : 0
  name        = "Manage Datadog Agent Configuration"
  description = "Updates the configuration of scoped Datadog Agents on a schedule via a Fleet Automation configuration deployment."
  published   = true
  tags        = [for k, v in local.datadog_tags : "${k}:${v}" if v != null] # a list of key:value pairs

  spec_json = jsonencode(
    {

      connectionEnvs = [{
        connections = [{
          connectionId = datadog_action_connection.http.id
          label        = datadog_action_connection.http.name
        }]
        env = "default"
      }]

      handle = "manage-datadog-agent-config"

      inputSchema = {
        parameters = [
          {
            name        = "this_quicklab_id"
            label       = "Quicklab ID"
            type        = "STRING"
            description = "the id of this quicklab"
          },
          {
            name         = "datadog_agent_hostname"
            label        = "Datadog agent hostname"
            type         = "STRING"
            description  = "the hostname identified by the Datadog agent"
            defaultValue = "default-value"
          }
        ]
      }

      steps = [
        {
          actionId        = "com.datadoghq.http.request"
          connectionLabel = datadog_action_connection.http.name
          name            = "Create_Fleet_Automation_Deployment" #! "name Enable Logs via Fleet Automation is invalid. Name cannot be empty, must be unique, and can only contain alphanumeric characters and underscores. It cannot start with a number."
          parameters = [
            {
              name = "body"
              value = {
                data = {
                  attributes = {
                    config_operations = [
                      {
                        file_op   = "merge-patch"
                        file_path = "/datadog.yaml"
                        patch = {
                          process_config = {
                            process_collection = {
                              enabled = true
                            }
                          }
                          logs_enabled = true
                          logs_config = {
                            # logs_dd_url                  = try("https://${data.aws_lb.byoc_logs_ingress[0].dns_name}", null) #! (August, 2026) setting logs_dd_url is not supported in fleet automation: https://github.com/DataDog/dd-source/blob/84e3366b38b818ff147c662af5e59e09bb35f550/domains/remote-config/shared/libs/config-validator/schemas/INSTALLER_CONFIG/datadog.json#L616
                            file_wildcard_selection_mode = "by_modification_time"
                          }
                        }
                      },
                      {
                        # the same sources the otelcol server collects
                        file_op   = "merge-patch"
                        file_path = "/conf.d/logs.d/conf.yaml"
                        patch = {
                          logs = [
                            { type = "journald", path = "/var/log/journal", service = "journald", source = "journald" },
                            { type = "file", path = "/var/log/audit/audit.log", service = "linux-audit-logs", source = "linux-audit-logs" }, # https://docs.datadoghq.com/integrations/linux-audit-logs/: the log pipeline matches on this service and source
                            { type = "file", path = "/var/log/dnf.log", service = "dnf", source = "dnf", start_position = "beginning" },     # beginning, not the default end: the Agent starts after dnf has run at boot
                          ]
                        }
                      },
                    ]
                    filter_query = "quicklab-id:{{ Trigger.this_quicklab_id }} AND hostname:{{ Trigger.datadog_agent_hostname }}"
                  }
                  type = "deployment"
                }
              }
            },
            {
              name = "requestHeaders"
              value = [
                {
                  key   = "Content-Type"
                  value = ["application/json"]
                }
              ]
            },
            {
              name  = "url"
              value = "https://api.datadoghq.com/api/unstable/fleet/deployments/configure"
            },
            {
              name  = "verb"
              value = "POST"
            }
          ]
          display = {
            bounds = {
              x = 0
              y = 192
            }
          }
        }
      ]

      triggers = [
        {
          monitorTrigger = {
            rateLimit = {
              count    = 100
              interval = "86400s" # the number of seconds ending with an s. For example, 1 day is 86400s
            }
          }
          startStepNames = ["Create_Fleet_Automation_Deployment"]
        }
      ]

    }
  )
}

# Audit Trail Monitor to trigger Workflow
resource "datadog_monitor" "new_datadog_agent" {
  count = local.server_agent ? 1 : 0

  name             = "New Datadog Agent Installed"
  type             = "audit alert"
  priority         = "5" # (string) Integer from 1 (high) to 5 (low)
  new_host_delay   = 0
  new_group_delay  = 0
  evaluation_delay = 0 #? necessary for audit alerts? 
  include_tags     = true
  query            = <<EOT
            audits("@evt.name:\"Datadog Agent\" @metadata.event_name:\"Agent Installed\" @action:created status:info !@metadata.agent_metadata.install_method_tool:datadog-operator").rollup("count").by("@metadata.host_metadata.hostname").last("1m") > 0 
          EOT

  # wrapping message in monitor variables prevents additional workflow trigger on Monitor recovery
  message = "{{#is_alert}} Let's fire @workflow-manage-datadog-agent-config(this_quicklab_id=\"${var.uid}\",datadog_agent_hostname=\"{{[@metadata.host_metadata.hostname].name}}\") {{/is_alert}}"

  monitor_thresholds { critical = 0 }

  tags = [for k, v in local.datadog_tags : "${k}:${v}" if v != null] # a list of key:value pairs
}
