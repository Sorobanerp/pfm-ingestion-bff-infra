# =============================================================================
# pfm-ingestion-bff-infra — Environment: dev
# ADR-009: Scale-to-Zero Bootstrap (desired=0, min=0, max=0)
# Target post-ECR image push (FEAT-02/FEAT-03): desired=1, min=1, max=1
# =============================================================================
environment            = "dev"
aws_region             = "us-east-2"
compute_engine         = "ecs_fargate_spot"
enable_cloudwatch_logs = false
dd_trace_sample_rate   = "0.05"
desired_count          = 0 # Post-ECR rollout target: 1
min_capacity           = 0 # Post-ECR rollout target: 1
max_capacity           = 0 # Post-ECR rollout target: 1
