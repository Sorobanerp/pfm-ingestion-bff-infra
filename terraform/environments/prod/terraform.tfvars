# =============================================================================
# pfm-ingestion-bff-infra — Environment: prod
# ADR-009: Scale-to-Zero Bootstrap (desired=0, min=0, max=0)
# Target post-ECR image push (FEAT-02/FEAT-03): desired=1, min=1, max=3
# =============================================================================
environment            = "prod"
aws_region             = "us-east-2"
compute_engine         = "ecs_fargate_spot"
image_repository       = "366476833548.dkr.ecr.us-east-2.amazonaws.com/pfm/pfm-ingestion-bff-go"
image_tag              = "prod-latest"
enable_cloudwatch_logs = false
dd_trace_sample_rate   = "0.20"
desired_count          = 0 # Post-ECR rollout target: 1
min_capacity           = 0 # Post-ECR rollout target: 1
max_capacity           = 0 # Post-ECR rollout target: 3
