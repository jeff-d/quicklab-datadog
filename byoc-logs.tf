# This file is part of QuickLab, which creates simple, observable labs.
# https://github.com/jeff-d/quicklab
#
# SPDX-FileCopyrightText: © 2025 Jeffrey M. Deininger <9385180+jeff-d@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later

data "aws_vpc" "quicklab" {
  count = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0
  id    = var.vpc_id
}

data "http" "datadog_helm_index" {
  count = (local.quicklab_cluster_enabled && var.enable_byoc_logs) || local.cluster_agent ? 1 : 0
  url   = "https://helm.datadoghq.com/index.yaml"

  retry {
    attempts     = 3
    min_delay_ms = 1000
    max_delay_ms = 5000
  }
}

data "aws_subnets" "private" {
  count = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0

  filter {
    name   = "vpc-id"
    values = [var.vpc_id]
  }

  filter {
    name   = "tag:Name"
    values = ["*private*"]
  }
}

locals {
  byoc_logs = {
    namespace         = "dd"
    helm_release      = "cloudprem"
    cluster_id        = "${var.prefix}-${var.uid}-byoc-logs-${data.aws_partition.current.partition}-${data.aws_region.current.region}"
    fullname_override = ""
    name_override     = ""
    internal_lb_name  = "${var.prefix}-${var.uid}-${local.module}-byoc-logs" # limit 32 characters
  }
  byoc_logs_indexer_url = "http://${local.byoc_logs.helm_release}-indexer.${local.byoc_logs.namespace}.svc.cluster.local:7280"
  byoc_logs_chart_version = local.quicklab_cluster_enabled && var.enable_byoc_logs ? [
    for c in yamldecode(data.http.datadog_helm_index[0].response_body).entries["cloudprem"] : c.version if !strcontains(c.version, "-")
  ][0] : null
}

resource "local_file" "byoc_logs_values" {
  count = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0

  content = templatefile(
    "${path.module}/templates/byoc-logs-values.tftpl",
    {
      DATADOG_SITE         = var.datadog_site
      INDEX_RETENTION      = var.byoc_logs_retention
      AWS_ACCOUNT_ID       = data.aws_caller_identity.current.account_id
      CLUSTER_ID           = local.byoc_logs.cluster_id
      FULLNAME_OVERRIDE    = local.byoc_logs.fullname_override
      NAME_OVERRIDE        = local.byoc_logs.name_override
      SERVICE_ACCOUNT_NAME = "${var.prefix}-${var.uid}-${local.module}-byoc-logs"
      S3_BUCKET_ID         = aws_s3_bucket.byoc_logs[0].id
      INTERNAL_LB_NAME     = local.byoc_logs.internal_lb_name
      VPC_CIDR             = data.aws_vpc.quicklab[0].cidr_block
    }
  )
  filename        = "${path.module}/templates/byoc-logs-values.yaml"
  file_permission = "0600"
}

resource "helm_release" "byoc_logs" {
  count = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0
  # byoc_logs_deregister is a create-time no-op; the edge orders the destroy (readme.md "Terraform Implementation Details / byoc-logs.tf")
  depends_on = [var.kubeconfig_ready, terraform_data.byoc_logs_secrets, module.byoc_logs_db,
  local_file.byoc_logs_values, terraform_data.byoc_logs_deregister]

  name       = local.byoc_logs.helm_release
  repository = "https://helm.datadoghq.com/" # https://artifacthub.io/packages/helm/datadog/cloudprem
  chart      = "cloudprem"
  version    = local.byoc_logs_chart_version

  lint             = true
  upgrade_install  = true
  namespace        = local.byoc_logs.namespace
  create_namespace = true
  timeout          = 600 # create time: ~8 minutes
  atomic           = true
  wait_for_jobs    = true

  values = [local_file.byoc_logs_values[0].content]
}

resource "terraform_data" "byoc_logs_secrets" {
  count = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0
  # anchors the caller's cluster-resource edges; see readme.md "Terraform Implementation Details / variables.tf"
  depends_on       = [var.kubeconfig_ready, var.lbc_ready, var.karpenter_ready]
  triggers_replace = [var.cluster_name, local.byoc_logs.namespace]

  provisioner "local-exec" {
    when    = create
    command = <<-EOT
    export KUBECONFIG=~/.kube/$CLUSTER_NAME
    kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
    kubectl create secret generic datadog-secret --namespace $NAMESPACE --from-literal api-key=$DD_API_KEY --dry-run=client -o yaml | kubectl apply -f -
    kubectl create secret generic cloudprem-metastore-uri --namespace $NAMESPACE --from-literal QW_METASTORE_URI="postgres://$USERNAME:$PASSWORD@$ADDRESS:$PORT/$DATABASE" --dry-run=client -o yaml | kubectl apply -f -
    EOT
    environment = {
      NAMESPACE    = local.byoc_logs.namespace
      CLUSTER_NAME = var.cluster_name
      DD_API_KEY   = try(datadog_api_key.this["byoc-logs"].key, null)
      USERNAME     = module.byoc_logs_db[0].db_instance_username
      PASSWORD     = urlencode(random_password.byoc_logs_db[0].result) # urlencode to prevent issues with special chars in the connection string
      ADDRESS      = module.byoc_logs_db[0].db_instance_address
      PORT         = module.byoc_logs_db[0].db_instance_port
      DATABASE     = module.byoc_logs_db[0].db_instance_name
    }
  }

  # removes the secrets, then waits for the pods to exit; see readme.md "Terraform Implementation Details / byoc-logs.tf"
  provisioner "local-exec" {
    when    = destroy
    command = <<-EOT
    export KUBECONFIG=~/.kube/$CLUSTER_NAME
    kubectl delete secret datadog-secret --namespace $NAMESPACE --ignore-not-found
    kubectl delete secret cloudprem-metastore-uri --namespace $NAMESPACE --ignore-not-found
    kubectl wait --for=delete pod --all --namespace $NAMESPACE --timeout=360s
    EOT
    environment = {
      CLUSTER_NAME = self.triggers_replace[0]
      NAMESPACE    = self.triggers_replace[1]
    }
  }

}

# deregisters the cluster from Datadog at destroy; see readme.md "Terraform Implementation Details / byoc-logs.tf"
resource "terraform_data" "byoc_logs_deregister" {
  count      = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0
  depends_on = [module.datadog_secrets]

  # destroy-time values, without the keys; see readme.md "Terraform Implementation Details / byoc-logs.tf"
  triggers_replace = {
    site           = var.datadog_site
    cluster_id     = local.byoc_logs.cluster_id
    region         = data.aws_region.current.region
    api_key_secret = "${var.prefix}-${var.uid}-${local.module}-api-key-byoc-logs"
    app_key_secret = "${var.prefix}-${var.uid}-${local.module}-app-key-kubernetes-operator"
  }

  provisioner "local-exec" {
    when       = destroy
    on_failure = continue
    command    = <<-EOT
    set +e
    API_KEY=$(aws secretsmanager get-secret-value --region "$REGION" --secret-id "$API_KEY_SECRET" --query SecretString --output text 2>/dev/null)
    APP_KEY=$(aws secretsmanager get-secret-value --region "$REGION" --secret-id "$APP_KEY_SECRET" --query SecretString --output text 2>/dev/null)
    if [ -z "$API_KEY" ] || [ -z "$APP_KEY" ]; then
      echo "WARNING: Datadog keys unavailable; leaving BYOC cluster $CLUSTER_ID registered" >&2
      exit 0
    fi
    BASE="https://api.$DD_SITE/api/unstable/logs/cloudprem/clusters"
    # prefix match, not equality; see readme.md "Terraform Implementation Details / byoc-logs.tf"
    MATCHES=$(curl -sS -m 30 -H "DD-API-KEY: $API_KEY" -H "DD-APPLICATION-KEY: $APP_KEY" "$BASE" \
      | jq -r --arg p "$CLUSTER_ID" '.clusters[]? | select(.name | startswith($p)) | "\(.id) \(.connection_status)"')
    if [ -z "$MATCHES" ]; then
      echo "No BYOC cluster registration matching $CLUSTER_ID; nothing to deregister"
      exit 0
    fi
    echo "$MATCHES" | while read -r ID STATUS; do
      [ -z "$ID" ] && continue
      if [ "$STATUS" != "reverse_inactive" ]; then
        echo "WARNING: BYOC cluster $ID still reports $STATUS; deleting anyway" >&2
      fi
      CODE=$(curl -sS -o /dev/null -w '%%{http_code}' -m 30 -X DELETE \
        -H "DD-API-KEY: $API_KEY" -H "DD-APPLICATION-KEY: $APP_KEY" "$BASE/$ID")
      echo "Deregistered BYOC cluster $ID (was $STATUS, HTTP $CODE)"
    done
    exit 0
    EOT
    environment = {
      DD_SITE        = self.triggers_replace.site
      CLUSTER_ID     = self.triggers_replace.cluster_id
      REGION         = self.triggers_replace.region
      API_KEY_SECRET = self.triggers_replace.api_key_secret
      APP_KEY_SECRET = self.triggers_replace.app_key_secret
    }
  }
}

module "byoc_logs_db" {
  count   = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0
  source  = "terraform-aws-modules/rds/aws"
  version = "~> 6.0"

  identifier = "${var.prefix}-${var.uid}-${local.module}-byoc-logs"

  engine                     = "postgres"
  engine_version             = "17.9"
  auto_minor_version_upgrade = false
  family                     = "postgres17"
  instance_class             = "db.t3.micro"
  allocated_storage          = 20
  storage_type               = "gp3"

  db_name                     = "byoc_logs"
  username                    = "byoc_logs"
  password                    = random_password.byoc_logs_db[0].result
  manage_master_user_password = false # Terraform sets the password, which the metastore URI embeds (see readme)

  db_subnet_group_name   = data.aws_vpc.quicklab[0].id
  create_db_subnet_group = true
  subnet_ids             = data.aws_subnets.private[0].ids
  vpc_security_group_ids = [module.byoc_logs_security_group[0].security_group_id]

  backup_retention_period = 0
  multi_az                = false
  skip_final_snapshot     = true
  deletion_protection     = false

  tags = merge(local.cloud_resource_tags, {})
}

resource "random_password" "byoc_logs_db" {
  count            = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0
  length           = 8
  override_special = "!#$%&*()-_=+[]{}<>:?" # RDS rejects '/', '@', '"' and space in MasterUserPassword. 
}

module "byoc_logs_security_group" {
  count   = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0
  source  = "terraform-aws-modules/security-group/aws"
  version = "~> 5.3.1"

  name        = "${var.prefix}-${var.uid}-${local.module}-byoc-logs-db-sg"
  description = "Complete PostgreSQL example security group"
  vpc_id      = var.vpc_id

  # ingress
  ingress_with_cidr_blocks = [
    {
      from_port   = 5432
      to_port     = 5432
      protocol    = "tcp"
      description = "PostgreSQL access from within VPC"
      cidr_blocks = data.aws_vpc.quicklab[0].cidr_block
    },
  ]

  tags = { Name = join("-", [var.prefix, var.uid, "sg-postgres"]) }
}

resource "aws_s3_bucket" "byoc_logs" {
  count = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0

  bucket        = "${var.prefix}-${var.uid}-${local.module}-byoc-logs-${data.aws_region.current.region}"
  force_destroy = true

  tags = merge(local.cloud_resource_tags,
    {
      Name    = "${var.prefix}-${var.uid}-byoc-logs"
      service = "byoc-logs"
    }
  )
}

resource "aws_s3_bucket_public_access_block" "byoc_logs" {
  count  = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0
  bucket = aws_s3_bucket.byoc_logs[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "byoc_logs" {
  count  = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0
  bucket = aws_s3_bucket.byoc_logs[0].id

  rule {
    id     = "default retention"
    status = "Enabled"
    expiration { days = var.byoc_logs_retention }
    filter {} # empty object '{}' applies to all bucket objects
  }
}

resource "aws_iam_policy" "byoc_logs" {
  count = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0

  name        = "${var.prefix}-${var.uid}-${local.module}-byoc-logs-policy"
  path        = "/"
  description = "BYOC Logs IAM Policy for S3 access. Ref: https://docs.datadoghq.com/cloudprem/configure/aws_config/#iam-permissions-for-s3"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:ListBucket"
        ]
        Resource = [
          aws_s3_bucket.byoc_logs[0].arn
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject",
          "s3:ListMultipartUploadParts",
          "s3:AbortMultipartUpload"
        ]
        Resource = [
          "${aws_s3_bucket.byoc_logs[0].arn}/*"
        ]
      }
    ]
  })

  tags = merge(local.cloud_resource_tags, {})
}

resource "aws_iam_role" "byoc_logs_pod_identity" {
  count = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0

  name = "${var.prefix}-${var.uid}-${local.module}-byoc-logs-pod-identity-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "pods.eks.amazonaws.com"
        }
        Action = [
          "sts:AssumeRole",
          "sts:TagSession"
        ]
      }
    ]
  })

  tags = merge(local.cloud_resource_tags, {})
}

resource "aws_iam_role_policy_attachment" "byoc_logs" {
  count = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0

  policy_arn = aws_iam_policy.byoc_logs[0].arn
  role       = aws_iam_role.byoc_logs_pod_identity[0].name
}

resource "aws_eks_pod_identity_association" "byoc_logs" {
  count = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0

  cluster_name    = var.cluster_name
  namespace       = local.byoc_logs.namespace
  service_account = "${var.prefix}-${var.uid}-${local.module}-byoc-logs"
  role_arn        = aws_iam_role.byoc_logs_pod_identity[0].arn

  tags = merge(local.cloud_resource_tags, {})
}

resource "terraform_data" "byoc_logs_alb_exists" {
  count      = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0
  depends_on = [helm_release.byoc_logs]

  # polls for the ALB the controller creates after the release; see readme.md "Terraform Implementation Details / byoc-logs.tf"
  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    command     = <<-EOT
    set -euo pipefail
    ATTEMPTS=0
    MAX_ATTEMPTS=30
    while true; do
      ARN=$(aws resourcegroupstaggingapi get-resources \
        --region "$REGION" \
        --resource-type-filters elasticloadbalancing:loadbalancer \
        --tag-filters "Key=elbv2.k8s.aws/cluster,Values=$CLUSTER_NAME" "Key=ingress.k8s.aws/stack,Values=$STACK_TAG" "Key=ingress.k8s.aws/resource,Values=LoadBalancer" \
        --query 'ResourceTagMappingList[0].ResourceARN' --output text 2>/dev/null || echo "None")
      if [ "$ARN" != "None" ] && [ -n "$ARN" ]; then
        echo "BYOC Logs ALB found: $ARN"
        break
      fi
      ATTEMPTS=$((ATTEMPTS + 1))
      if [ "$ATTEMPTS" -ge "$MAX_ATTEMPTS" ]; then
        echo "Timed out waiting for BYOC Logs ALB to become discoverable via tags" >&2
        exit 1
      fi
      sleep 10
    done
    EOT
    environment = {
      REGION       = data.aws_region.current.region
      CLUSTER_NAME = var.cluster_name
      STACK_TAG    = "${local.byoc_logs.namespace}/cloudprem-internal"
    }
  }
}

data "aws_lb" "byoc_logs_ingress" {
  count = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0

  tags = {
    "elbv2.k8s.aws/cluster"    = var.cluster_name
    "ingress.k8s.aws/stack"    = "${local.byoc_logs.namespace}/cloudprem-internal"
    "ingress.k8s.aws/resource" = "LoadBalancer"
  }

  depends_on = [terraform_data.byoc_logs_alb_exists]
}

resource "aws_secretsmanager_secret" "byoc_logs_ingress_endpoint" {
  count = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0
  name  = "${var.prefix}-${var.uid}-byoc-logs-ingress-endpoint"

  recovery_window_in_days = 0

  tags = var.cloud_resource_tags
}

resource "aws_secretsmanager_secret_version" "byoc_logs_ingress_endpoint" {
  count         = local.quicklab_cluster_enabled && var.enable_byoc_logs ? 1 : 0
  secret_id     = aws_secretsmanager_secret.byoc_logs_ingress_endpoint[0].id
  secret_string = data.aws_lb.byoc_logs_ingress[0].dns_name
}
