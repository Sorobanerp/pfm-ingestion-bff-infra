# =============================================================================
# pfm-ingestion-bff-infra — Environment: dev
# FEAT-02B: Active Rollout (desired=1, min=1, max=1) with Arm64 ECR Image
# =============================================================================
environment            = "dev"
aws_region             = "us-east-2"
compute_engine         = "ecs_fargate_spot"
image_repository       = "366476833548.dkr.ecr.us-east-2.amazonaws.com/pfm/pfm-ingestion-bff-go"
image_tag              = "dev-v1"
enable_cloudwatch_logs = false
dd_trace_sample_rate   = "0.05"
desired_count          = 1
min_capacity           = 1
max_capacity           = 1
