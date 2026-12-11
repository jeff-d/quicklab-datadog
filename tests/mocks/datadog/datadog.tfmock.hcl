# This file is part of QuickLab, which creates simple, observable labs.
# https://github.com/jeff-d/quicklab
#
# SPDX-FileCopyrightText: © 2025 Jeffrey M. Deininger <9385180+jeff-d@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later

# Filters, not decorations; see readme.md "Terraform Implementation Details / tests / The Datadog
# data sources have to be mocked with real values".

mock_data "datadog_integration_aws_available_namespaces" {
  defaults = {
    # Mirrors local.include_metric_namespaces, so by default nothing is dropped.
    aws_namespaces = [
      "AWS/KMS",
      "AWS/CertificateManager", "AWS/SecretsManager",
      "AWS/Bedrock", "AWS/Bedrock-AgentCore", "AWS/Bedrock/Agents", "AWS/Bedrock/Batch",
      "AWS/Bedrock/DataAutomation", "AWS/Bedrock/KnowledgeBases", "AWS/BedrockMantle",
      "AWS/ML", "AWS/SageMaker", "/aws/sagemaker/TrainingJobs",
      "AWS/ApiGateway", "AWS/Lambda",
      "AWS/DocDB", "AWS/DynamoDB", "AWS/ElastiCache", "AWS/ES", "AWS/RDS", "AWS/Redshift",
      "AWS/S3",
      "AWS/ElasticMapReduce", "AWS/Firehose", "AWS/Kafka", "AWS/Kinesis",
      "AWS/KinesisAnalytics", "AWS/States",
      "AWS/ApplicationELB", "AWS/CloudFront", "AWS/ELB", "AWS/NATGateway",
      "AWS/NetworkELB", "AWS/PrivateLinkEndpoints", "AWS/PrivateLinkServices",
      "AWS/Route53", "AWS/StorageGateway", "AWS/TransitGateway", "AWS/VPN", "WAF",
      "AWS/WAFV2",
      "AWS/AutoScaling", "AWS/EBS", "AWS/EC2", "AWS/EC2Spot", "AWS/ECR", "AWS/ECS",
      "AWS/EFS", "AWS/EKS", "AWS/IoT",
      "AWS/Events", "AWS/SES", "AWS/SNS", "AWS/SQS",
      "AWS/WorkSpaces",
    ]
  }
}

mock_data "datadog_integration_aws_available_logs_services" {
  defaults = {
    aws_logs_services = [
      "apigw-access-logs", "apigw-execution-logs", "appsync", "batch", "cloudfront",
      "cloudtrail", "codebuild", "dms", "docdb", "ecs",
      "eks", "eks-container-insights", "elb", "elbv2", "lambda",
      "lambda-edge", "mwaa", "network-firewall", "pcs", "rds",
      "redshift", "redshift-serverless", "route53", "route53-resolver", "s3",
      "ssm", "states", "verified-access", "vpc", "vpn",
      "waf",
    ]
  }
}

mock_data "datadog_integration_aws_iam_permissions" {
  defaults = {
    # Small and realistic; tests/iam.tftest.hcl overrides it with a synthetic list sized to force
    # several chunks.
    iam_permissions = [
      "apigateway:GET",
      "autoscaling:Describe*",
      "cloudtrail:DescribeTrails",
      "cloudwatch:Describe*",
      "cloudwatch:Get*",
      "cloudwatch:List*",
      "ec2:Describe*",
      "s3:GetBucketLogging",
      "s3:GetBucketTagging",
      "tag:GetResources",
    ]
  }
}

mock_data "datadog_ip_ranges" {
  defaults = {
    agents_ipv4 = ["3.233.144.0/20"]
  }
}

mock_data "datadog_organization_settings" {
  defaults = {
    id        = "11111111-2222-3333-4444-555555555555"
    name      = "example"
    public_id = "11111111-2222-3333-4444-555555555555"
  }
}
