#---------------------------------------------------------------------------
# CloudWatch metric stream to New Relic
#
# New Relic's AWS integration created this stream, with its Firehose delivery
# stream and IAM roles, in a CloudFormation stack in each account. Left as
# created, it streams almost every CloudWatch metric, and AWS bills for each
# one. Terraform adopts only the stream (the import block below) to stream
# just the metrics New Relic uses:
#
# - AWS/SQS: queue backlog and dead-letter queue alerts
# - ECS/ContainerInsights: a11y sleep and wake alerts
# - AWS/ApplicationELB: the metrics the "AWS ALB" dashboard charts
# - AWS/ECS, VMI/Puma and VMI/Activity: service CPU and memory, and our own
#   autoscaling metrics
# - vmi-admin: the Admin Portal's own metrics
# - AWS/RDS: database load, connections, memory and Aurora capacity
#
# Before charting or alerting on any other AWS metric in New Relic, add it
# here. The rest of the CloudFormation stack is left to New Relic's template;
# updating that stack could reset these filters, so re-apply this afterwards.
#---------------------------------------------------------------------------

locals {
  # Names New Relic's stack gave each account's stream, delivery stream and
  # stream role. They're written out rather than looked up because the
  # nightly drift check plans this layer, and its role can't list IAM roles
  # or read Firehose.
  newrelic_metric_streams = {
    "850027065051" = {
      stream   = "NewRelic-Metric-Stream-Prod"
      firehose = "NewRelic-Delivery-Stream-Prod"
      role     = "MetricsStreamRole-c4900aa0"
    }
    "929368846564" = {
      stream   = "NewRelic-Metric-Stream"
      firehose = "NewRelic-Delivery-Stream"
      role     = "MetricsStreamRole-96fff3a0"
    }
  }
  newrelic_metric_stream = {
    for account_id, stream in local.newrelic_metric_streams : account_id => stream
    if account_id == data.aws_caller_identity.current.account_id
  }

  # Namespaces streamed in full, and those limited to some metrics.
  newrelic_metric_stream_filters = {
    "AWS/SQS"               = []
    "ECS/ContainerInsights" = []
    "AWS/ECS"               = []
    "VMI/Puma"              = []
    "VMI/Activity"          = []
    "vmi-admin"             = []
    "AWS/ApplicationELB" = [
      "ActiveConnectionCount",
      "HTTPCode_ELB_4XX_Count",
      "HTTPCode_ELB_5XX_Count",
      "HTTPCode_Target_3XX_Count",
      "HTTPCode_Target_4XX_Count",
      "HTTPCode_Target_5XX_Count",
      "NewConnectionCount",
      "RejectedConnectionCount",
      "RequestCount",
      "TargetResponseTime",
      "UnHealthyHostCount",
    ]
    "AWS/RDS" = [
      "ACUUtilization",
      "CPUUtilization",
      "CommitLatency",
      "DBLoad",
      "DatabaseConnections",
      "Deadlocks",
      "FreeableMemory",
      "MaximumUsedTransactionIDs",
      "ServerlessDatabaseCapacity",
    ]
  }
}

import {
  for_each = local.newrelic_metric_stream

  to = aws_cloudwatch_metric_stream.newrelic[each.key]
  id = each.value.stream
}

resource "aws_cloudwatch_metric_stream" "newrelic" {
  for_each = local.newrelic_metric_stream

  name          = each.value.stream
  firehose_arn  = "arn:aws:firehose:${data.aws_region.current.name}:${each.key}:deliverystream/${each.value.firehose}"
  role_arn      = "arn:aws:iam::${each.key}:role/service-role/${each.value.role}"
  output_format = "opentelemetry0.7"

  dynamic "include_filter" {
    for_each = local.newrelic_metric_stream_filters

    content {
      namespace    = include_filter.key
      metric_names = include_filter.value
    }
  }

  lifecycle {
    # Deleting it would cut off every AWS metric New Relic gets, and it
    # belongs to New Relic's CloudFormation stack.
    prevent_destroy = true
    # Leave the stack's tags alone.
    ignore_changes = [tags, tags_all]
  }
}
