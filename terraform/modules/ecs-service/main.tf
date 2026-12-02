resource "aws_iam_role" "ecs_execution_role" {
  count       = var.compute_engine == "ecs_fargate_spot" ? 1 : 0
  name        = "${var.service_name}-ecs-exec-${var.environment}"
  description = "ECS Task Execution Role for ${var.service_name} (${var.environment})"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_execution_role_policy" {
  count      = var.compute_engine == "ecs_fargate_spot" ? 1 : 0
  role       = aws_iam_role.ecs_execution_role[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role_policy" "ecs_execution_secrets" {
  count = var.compute_engine == "ecs_fargate_spot" ? 1 : 0
  name  = "${var.service_name}-ecs-exec-secrets-${var.environment}"
  role  = aws_iam_role.ecs_execution_role[0].id

  # trivy:ignore:AVD-AWS-0057 Execution role requires prefix access to pfm/* secrets encrypted by KMS master key
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "DatadogAndKafkaSecretsAccess"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret",
          "kms:Decrypt"
        ]
        Resource = [
          "arn:aws:secretsmanager:${var.aws_region}:*:secret:pfm/*",
          var.kms_master_key_arn
        ]
      }
    ]
  })
}

resource "aws_iam_role" "ecs_task_role" {
  count       = var.compute_engine == "ecs_fargate_spot" ? 1 : 0
  name        = "${var.service_name}-ecs-task-${var.environment}"
  description = "Least Privilege Task Role for ${var.service_name} (${var.environment})"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "ecs_task_least_privilege" {
  count = var.compute_engine == "ecs_fargate_spot" ? 1 : 0
  name  = "${var.service_name}-ecs-task-policy-${var.environment}"
  role  = aws_iam_role.ecs_task_role[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowEncryptedStatementsBucketPutGet"
        Effect = "Allow"
        Action = [
          "s3:PutObject",
          "s3:GetObject",
          "s3:ListBucket"
        ]
        Resource = [
          var.statements_bucket_arn,
          "${var.statements_bucket_arn}/*"
        ]
      },
      {
        Sid    = "TenantEnvelopeEncryptionKmsAccess"
        Effect = "Allow"
        Action = [
          "kms:Encrypt",
          "kms:Decrypt",
          "kms:GenerateDataKey",
          "kms:DescribeKey"
        ]
        Resource = [var.kms_master_key_arn]
      },
      {
        Sid    = "UpstashAndDatadogSecretsAccess"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret"
        ]
        Resource = [
          "arn:aws:secretsmanager:${var.aws_region}:*:secret:pfm/*"
        ]
      }
    ]
  })
}

resource "aws_cloudwatch_log_group" "ecs_logs" {
  count             = var.compute_engine == "ecs_fargate_spot" && var.enable_cloudwatch_logs ? 1 : 0
  name              = "/ecs/${var.service_name}-${var.environment}"
  retention_in_days = 7

  tags = {
    Environment = var.environment
    ManagedBy   = "OpenTofu"
  }
}

locals {
  firelens_enabled      = var.enable_firelens && !var.enable_cloudwatch_logs && var.datadog_api_key_secret_arn != ""
  datadog_agent_enabled = var.enable_datadog_agent && var.datadog_api_key_secret_arn != ""

  datadog_agent_container = {
    name              = "datadog-agent"
    image             = var.datadog_agent_image
    essential         = false
    cpu               = 128
    memoryReservation = 256
    portMappings = [
      { containerPort = 4317, hostPort = 4317, protocol = "tcp" },
      { containerPort = 4318, hostPort = 4318, protocol = "tcp" },
      { containerPort = 8126, hostPort = 8126, protocol = "tcp" }
    ]
    environment = [
      { name = "DD_SITE", value = "us3.datadoghq.com" },
      { name = "DD_ENV", value = var.environment },
      { name = "DD_ECS_FARGATE", value = "true" },
      { name = "DD_APM_ENABLED", value = "true" },
      { name = "DD_APM_NON_LOCAL_TRAFFIC", value = "true" },
      { name = "DD_OTLP_CONFIG_RECEIVER_PROTOCOLS_GRPC_ENDPOINT", value = "127.0.0.1:4317" },
      { name = "DD_OTLP_CONFIG_RECEIVER_PROTOCOLS_HTTP_ENDPOINT", value = "127.0.0.1:4318" },
      { name = "DD_LOGS_ENABLED", value = "true" },
      { name = "DD_LOGS_CONFIG_CONTAINER_COLLECT_ALL", value = "true" },
      { name = "DD_PROCESS_AGENT_ENABLED", value = "false" }
    ]
    secrets = [
      { name = "DD_API_KEY", valueFrom = var.datadog_api_key_secret_arn }
    ]
  }

  # Fluent Bit log router: ships app stdout to Datadog (us3). Its own logs are not forwarded (no logConfiguration).
  log_router_container = {
    name      = "log_router"
    image     = var.fluentbit_image
    essential = false
    user      = "0"
    firelensConfiguration = {
      type = "fluentbit"
      options = {
        enable-ecs-log-metadata = "true"
      }
    }
    memoryReservation = 50
  }
}

resource "aws_ecs_task_definition" "service" {
  count                    = var.compute_engine == "ecs_fargate_spot" ? 1 : 0
  family                   = "${var.service_name}-${var.environment}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.cpu
  memory                   = var.memory
  execution_role_arn       = aws_iam_role.ecs_execution_role[0].arn
  task_role_arn            = aws_iam_role.ecs_task_role[0].arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode(concat(local.firelens_enabled ? [local.log_router_container] : [], local.datadog_agent_enabled ? [local.datadog_agent_container] : [], [
    {
      name      = var.service_name
      image     = "${var.image_repository}:${var.image_tag}"
      essential = true
      portMappings = [
        {
          name          = var.port_name
          containerPort = var.container_port
          hostPort      = var.container_port
          protocol      = "tcp"
        }
      ]
      logConfiguration = jsondecode(var.enable_cloudwatch_logs ? jsonencode({
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.ecs_logs[0].name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "bff"
        }
        }) : local.firelens_enabled ? jsonencode({
        logDriver = "awsfirelens"
        options = {
          Name       = "datadog"
          Host       = "http-intake.logs.us3.datadoghq.com"
          TLS        = "on"
          provider   = "ecs"
          dd_service = var.service_name
          dd_source  = var.dd_source
          dd_tags    = "env:${var.environment},version:${var.image_tag}"
        }
        secretOptions = [
          {
            name      = "apikey"
            valueFrom = var.datadog_api_key_secret_arn
          }
        ]
      }) : "null")
      environment = [
        { name = "APP_ENV", value = var.environment },
        { name = "CLOUDWATCH_LOGS_ENABLED", value = "false" },
        { name = "PORT", value = tostring(var.container_port) },
        { name = "SERVER_PORT", value = tostring(var.container_port) },
        { name = "CORE_LEDGER_GRPC_ADDR", value = "pfm-core-ledger-java.pfm-${var.environment}.internal:18200" },
        { name = "CORE_LEDGER_HTTP_URL", value = "http://pfm-core-ledger-java.pfm-${var.environment}.internal:18200" },
        { name = "FORECAST_GRPC_ADDR", value = "pfm-forecast-engine-go.pfm-${var.environment}.internal:18110" },
        { name = "FORECAST_ENGINE_HTTP_URL", value = "http://pfm-forecast-engine-go.pfm-${var.environment}.internal:18110" },
        { name = "S3_STATEMENTS_BUCKET", value = var.statements_bucket_name },
        { name = "ALLOWED_ORIGINS", value = "https://pulse.sorobanerp.com,http://localhost:3000" },
        { name = "KAFKA_SECURITY_PROTOCOL", value = "SASL_SSL" },
        { name = "DD_SERVICE", value = var.service_name },
        { name = "DD_ENV", value = var.environment },
        { name = "DD_VERSION", value = var.image_tag },
        { name = "DD_LOGS_INJECTION", value = "true" },
        { name = "DD_TRACE_SAMPLE_RATE", value = var.dd_trace_sample_rate },
        { name = "DD_SITE", value = "us3.datadoghq.com" },
        { name = "OTEL_SERVICE_NAME", value = var.service_name },
        { name = "OTEL_EXPORTER_OTLP_ENDPOINT", value = "http://127.0.0.1:4318" },
        { name = "OTEL_TRACES_SAMPLER", value = "parentbased_traceidratio" },
        { name = "OTEL_RESOURCE_ATTRIBUTES", value = "env=${var.environment},version=${var.image_tag}" },
        { name = "DD_CREDENTIAL_ARN", value = var.datadog_api_key_secret_arn }
      ]
      secrets = concat(
        var.datadog_api_key_secret_arn != "" ? [
          {
            name      = "DD_API_KEY"
            valueFrom = var.datadog_api_key_secret_arn
          }
        ] : [],
        var.kafka_secret_arn != "" ? [
          {
            name      = "KAFKA_BROKER"
            valueFrom = "${var.kafka_secret_arn}:KAFKA_BROKER::"
          },
          {
            name      = "KAFKA_USERNAME"
            valueFrom = "${var.kafka_secret_arn}:KAFKA_USERNAME::"
          },
          {
            name      = "KAFKA_PASSWORD"
            valueFrom = "${var.kafka_secret_arn}:KAFKA_PASSWORD::"
          },
          {
            name      = "KAFKA_SASL_MECHANISM"
            valueFrom = "${var.kafka_secret_arn}:KAFKA_SASL_MECHANISM::"
          }
        ] : []
      )
    }
  ]))

  tags = {
    Environment = var.environment
    ManagedBy   = "OpenTofu"
  }
}

resource "aws_ecs_service" "service" {
  count           = var.compute_engine == "ecs_fargate_spot" ? 1 : 0
  name            = "${var.service_name}-${var.environment}"
  cluster         = var.ecs_cluster_arn
  task_definition = aws_ecs_task_definition.service[0].arn
  desired_count   = var.desired_count

  capacity_provider_strategy {
    capacity_provider = "FARGATE_SPOT"
    weight            = 100
    base              = 0
  }

  network_configuration {
    subnets          = var.task_subnet_ids
    security_groups  = var.ecs_tasks_security_group_id != "" ? [var.ecs_tasks_security_group_id] : []
    assign_public_ip = true
  }

  dynamic "load_balancer" {
    for_each = var.target_group_arn != "" ? [1] : []
    content {
      target_group_arn = var.target_group_arn
      container_name   = var.service_name
      container_port   = var.container_port
    }
  }

  dynamic "service_connect_configuration" {
    for_each = var.cloud_map_namespace_arn != "" ? [1] : []
    content {
      enabled   = true
      namespace = var.cloud_map_namespace_arn
      service {
        port_name      = var.port_name
        discovery_name = "${var.service_name}-${var.environment}"
        client_alias {
          port     = var.container_port
          dns_name = "${var.service_name}.pfm-${var.environment}.internal"
        }
      }
    }
  }

  tags = {
    Environment = var.environment
    ManagedBy   = "OpenTofu"
  }
}

resource "aws_appautoscaling_target" "ecs_target" {
  count              = var.compute_engine == "ecs_fargate_spot" && var.max_capacity > 0 ? 1 : 0
  max_capacity       = var.max_capacity
  min_capacity       = var.min_capacity
  resource_id        = "service/${var.ecs_cluster_name}/${aws_ecs_service.service[0].name}"
  scalable_dimension = "ecs:service:DesiredCount"
  service_namespace  = "ecs"
}

resource "aws_appautoscaling_policy" "ecs_cpu_policy" {
  count              = var.compute_engine == "ecs_fargate_spot" && var.max_capacity > 0 ? 1 : 0
  name               = "${var.service_name}-cpu-autoscaling-${var.environment}"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.ecs_target[0].resource_id
  scalable_dimension = aws_appautoscaling_target.ecs_target[0].scalable_dimension
  service_namespace  = aws_appautoscaling_target.ecs_target[0].service_namespace

  target_tracking_scaling_policy_configuration {
    target_value       = 75.0
    scale_in_cooldown  = 300
    scale_out_cooldown = 60
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
  }
}
