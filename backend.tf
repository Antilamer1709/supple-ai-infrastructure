# Elastic Beanstalk environment for the Spring Boot backend (supple-ai-backend).
# Terraform manages the infrastructure only; scripts/deploy-backend.sh uploads and deploys the JAR.

# --- IAM ---------------------------------------------------------------------

data "aws_iam_policy_document" "ec2_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "backend_instance" {
  name               = "${local.name}-backend-instance"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume_role.json
}

resource "aws_iam_role_policy_attachment" "backend_instance" {
  for_each = toset([
    "arn:aws:iam::aws:policy/AWSElasticBeanstalkWebTier",
    # Session Manager shell access instead of SSH
    "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore",
  ])

  role       = aws_iam_role.backend_instance.name
  policy_arn = each.value
}

data "aws_iam_policy_document" "backend_instance" {
  statement {
    sid       = "ReadDatabasePassword"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_db_instance.main.master_user_secret[0].secret_arn]
  }

  statement {
    sid       = "DownloadAppVersions"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.artifacts.arn}/*"]
  }

  # Users reads one provider page and both role groups' members (a handful of accounts);
  # the audit log looks one account up by sub the same way, and the dashboard reads the
  # pool's estimated user count
  statement {
    sid       = "ReadUserPool"
    actions   = ["cognito-idp:ListUsers", "cognito-idp:ListUsersInGroup", "cognito-idp:DescribeUserPool"]
    resources = [aws_cognito_user_pool.main.arn]
  }

  # Account deletion (the app's "delete my account" and the Users screen's Delete) removes the
  # user from the pool. Admin membership writes are granted separately below.
  statement {
    sid       = "DeleteUserPoolUsers"
    actions   = ["cognito-idp:AdminDeleteUser"]
    resources = [aws_cognito_user_pool.main.arn]
  }

  # Super admins manage admin access from Users. IAM has no group condition for these
  # actions: backend code names only admin, keeping superadmin membership console-only.
  statement {
    sid       = "ManageAdminGroup"
    actions   = ["cognito-idp:AdminAddUserToGroup", "cognito-idp:AdminRemoveUserFromGroup"]
    resources = [aws_cognito_user_pool.main.arn]
  }

  # Admins upload and remove catalog images (media.tf); the media distribution serves them,
  # so the app never reads the objects back
  statement {
    sid       = "WriteMedia"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.media.arn}/*"]
  }

  # Micrometer pushes the allowlisted meters (monitoring.tf). PutMetricData has no resource
  # ARN, so the namespace condition is what keeps the app out of every other namespace.
  statement {
    sid       = "PublishMetrics"
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = [local.backend_metrics_namespace]
    }
  }
}

resource "aws_iam_role_policy" "backend_instance" {
  name   = "app-access"
  role   = aws_iam_role.backend_instance.id
  policy = data.aws_iam_policy_document.backend_instance.json
}

resource "aws_iam_instance_profile" "backend" {
  name = "${local.name}-backend"
  role = aws_iam_role.backend_instance.name
}

data "aws_iam_policy_document" "beanstalk_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["elasticbeanstalk.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "sts:ExternalId"
      values   = ["elasticbeanstalk"]
    }
  }
}

# Used by Beanstalk itself for enhanced health, managed platform updates and version cleanup
resource "aws_iam_role" "beanstalk_service" {
  name               = "${local.name}-beanstalk-service"
  assume_role_policy = data.aws_iam_policy_document.beanstalk_assume_role.json
}

resource "aws_iam_role_policy_attachment" "beanstalk_service" {
  for_each = toset([
    "arn:aws:iam::aws:policy/service-role/AWSElasticBeanstalkEnhancedHealth",
    "arn:aws:iam::aws:policy/AWSElasticBeanstalkManagedUpdatesCustomerRolePolicy",
  ])

  role       = aws_iam_role.beanstalk_service.name
  policy_arn = each.value
}

# Beanstalk reads the notification topic's attributes whenever it re-applies the environment's
# configuration (managed platform updates included). The managed policies don't grant it, and
# without it the update fails with "not authorized to perform: SNS:GetTopicAttributes".
data "aws_iam_policy_document" "beanstalk_service_alerts" {
  statement {
    sid       = "ReadAlertTopic"
    actions   = ["sns:GetTopicAttributes"]
    resources = [aws_sns_topic.alerts.arn]
  }
}

resource "aws_iam_role_policy" "beanstalk_service_alerts" {
  name   = "alert-topic"
  role   = aws_iam_role.beanstalk_service.id
  policy = data.aws_iam_policy_document.beanstalk_service_alerts.json
}

# --- Application versions ----------------------------------------------------

resource "aws_s3_bucket" "artifacts" {
  bucket = "${local.name}-artifacts-${local.account_id}"
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_elastic_beanstalk_application" "backend" {
  name        = "${local.name}-backend"
  description = "Spring Boot API for the Supple AI back-office"

  # Keep the last 10 versions and delete older JARs from the artifacts bucket
  appversion_lifecycle {
    service_role          = aws_iam_role.beanstalk_service.arn
    max_count             = 10
    delete_source_from_s3 = true
  }
}

# --- Environment -------------------------------------------------------------

data "aws_elastic_beanstalk_solution_stack" "corretto25" {
  most_recent = true
  name_regex  = "^64bit Amazon Linux 2023 v4\\.[0-9.]+ running Corretto 25$"
}

locals {
  beanstalk_settings = [
    # One instance with an Elastic IP and no load balancer. Add a load balancer before
    # going live (README.md, "Before going live").
    { namespace = "aws:elasticbeanstalk:environment", name = "EnvironmentType", value = "SingleInstance" },
    { namespace = "aws:elasticbeanstalk:environment", name = "ServiceRole", value = aws_iam_role.beanstalk_service.arn },
    { namespace = "aws:ec2:instances", name = "InstanceTypes", value = var.backend_instance_type },
    { namespace = "aws:ec2:vpc", name = "VPCId", value = module.vpc.vpc_id },
    # Sorted, because Beanstalk reports them sorted and any other order is a change on every plan
    { namespace = "aws:ec2:vpc", name = "Subnets", value = join(",", sort(module.vpc.public_subnets)) },

    # Only our security group (port 80 from CloudFront). Beanstalk's default group
    # would open port 80 to the whole internet.
    { namespace = "aws:autoscaling:launchconfiguration", name = "SecurityGroups", value = aws_security_group.backend.id },
    { namespace = "aws:autoscaling:launchconfiguration", name = "DisableDefaultEC2SecurityGroup", value = "true" },
    { namespace = "aws:autoscaling:launchconfiguration", name = "IamInstanceProfile", value = aws_iam_instance_profile.backend.name },
    { namespace = "aws:autoscaling:launchconfiguration", name = "DisableIMDSv1", value = "true" },
    { namespace = "aws:autoscaling:launchconfiguration", name = "RootVolumeType", value = "gp3" },

    # Without a load balancer Beanstalk never calls this URL; it takes effect once one is added
    { namespace = "aws:elasticbeanstalk:application", name = "Application Healthcheck URL", value = "/actuator/health" },
    { namespace = "aws:elasticbeanstalk:healthreporting:system", name = "SystemType", value = "enhanced" },
    # Publish two enhanced-health metrics to CloudWatch every 60 s, for the 5xx alarm and the
    # dashboard. Each is a billed custom metric (monitoring.tf has the free-tier count);
    # EnvironmentHealth is always published and free. A literal string in the key order Beanstalk
    # reports it back in: jsonencode sorts the keys, which would be a change on every plan.
    {
      namespace = "aws:elasticbeanstalk:healthreporting:system", name = "ConfigDocument"
      value     = "{\"Version\":1,\"CloudWatchMetrics\":{\"Environment\":{\"ApplicationRequests5xx\":60,\"ApplicationLatencyP95\":60}}}"
    },
    # Deploy, health and platform-update events go to the alerts topic, so they reach every
    # address in alert_emails
    { namespace = "aws:elasticbeanstalk:sns:topics", name = "Notification Topic ARN", value = aws_sns_topic.alerts.arn },

    # Minor and patch platform updates on Sunday nights (UTC)
    { namespace = "aws:elasticbeanstalk:managedactions", name = "ManagedActionsEnabled", value = "true" },
    { namespace = "aws:elasticbeanstalk:managedactions", name = "PreferredStartTime", value = "Sun:03:00" },
    { namespace = "aws:elasticbeanstalk:managedactions", name = "ServiceRoleForManagedUpdates", value = aws_iam_role.beanstalk_service.arn },
    { namespace = "aws:elasticbeanstalk:managedactions:platformupdate", name = "UpdateLevel", value = "minor" },

    # Replace the app in place: about a minute of downtime per deploy
    { namespace = "aws:elasticbeanstalk:command", name = "DeploymentPolicy", value = "AllAtOnce" },

    { namespace = "aws:elasticbeanstalk:cloudwatch:logs", name = "StreamLogs", value = "true" },
    { namespace = "aws:elasticbeanstalk:cloudwatch:logs", name = "RetentionInDays", value = "30" },
    { namespace = "aws:elasticbeanstalk:cloudwatch:logs", name = "DeleteOnTerminate", value = "true" },

    # The prod profile requires the explicit service settings below.
    { namespace = "aws:elasticbeanstalk:application:environment", name = "SERVER_PORT", value = "5000" },
    { namespace = "aws:elasticbeanstalk:application:environment", name = "SPRING_PROFILES_ACTIVE", value = "prod" },
    { namespace = "aws:elasticbeanstalk:application:environment", name = "SPRING_DATASOURCE_URL", value = "jdbc:postgresql://${aws_db_instance.main.endpoint}/${aws_db_instance.main.db_name}" },
    { namespace = "aws:elasticbeanstalk:application:environment", name = "SPRING_DATASOURCE_USERNAME", value = aws_db_instance.main.username },
    { namespace = "aws:elasticbeanstalk:application:environment", name = "COGNITO_ISSUER_URI", value = "https://${aws_cognito_user_pool.main.endpoint}" },
    { namespace = "aws:elasticbeanstalk:application:environment", name = "COGNITO_DOMAIN", value = local.cognito_domain },
    { namespace = "aws:elasticbeanstalk:application:environment", name = "COGNITO_BACKOFFICE_CLIENT_ID", value = aws_cognito_user_pool_client.backoffice.id },
    { namespace = "aws:elasticbeanstalk:application:environment", name = "COGNITO_MOBILE_CLIENT_ID", value = aws_cognito_user_pool_client.mobile.id },
    # Catalog images (media.tf). The backend's defaults are the local S3Mock with path-style
    # access, so all four are set here, the real regional S3 endpoint included.
    { namespace = "aws:elasticbeanstalk:application:environment", name = "SUPPLE_MEDIA_BUCKET", value = aws_s3_bucket.media.bucket },
    { namespace = "aws:elasticbeanstalk:application:environment", name = "SUPPLE_MEDIA_BASE_URL", value = "https://${aws_cloudfront_distribution.media.domain_name}" },
    { namespace = "aws:elasticbeanstalk:application:environment", name = "SUPPLE_MEDIA_ENDPOINT", value = "https://s3.${var.region}.amazonaws.com" },
    { namespace = "aws:elasticbeanstalk:application:environment", name = "SUPPLE_MEDIA_PATH_STYLE_ACCESS", value = "false" },
    # Half the instance's memory for the heap. The rest holds the JVM's non-heap memory (about
    # a quarter on top of the heap) and Linux with Beanstalk's agents (300-400 MB), so a full
    # heap still keeps the instance under enhanced health's 90%-of-memory Warning.
    { namespace = "aws:elasticbeanstalk:application:environment", name = "JAVA_TOOL_OPTIONS", value = "-XX:MaxRAMPercentage=50" },
    # Push heap and DB-pool metrics to CloudWatch (SuppleAI/Backend) and log JSON lines with
    # the request's context; local runs keep plain-text logs and no export (monitoring.tf)
    { namespace = "aws:elasticbeanstalk:application:environment", name = "MANAGEMENT_CLOUDWATCH_METRICS_EXPORT_ENABLED", value = "true" },
    { namespace = "aws:elasticbeanstalk:application:environment", name = "LOGGING_STRUCTURED_FORMAT_CONSOLE", value = "ecs" },

    # The "password" key of the RDS-managed secret, fetched when the instance starts or
    # the app is deployed
    { namespace = "aws:elasticbeanstalk:application:environmentsecrets", name = "SPRING_DATASOURCE_PASSWORD", value = "${aws_db_instance.main.master_user_secret[0].secret_arn}:password" },
  ]
}

resource "aws_elastic_beanstalk_environment" "backend" {
  name                = "${local.name}-backend"
  application         = aws_elastic_beanstalk_application.backend.name
  tier                = "WebServer"
  cname_prefix        = local.name
  solution_stack_name = data.aws_elastic_beanstalk_solution_stack.corretto25.name

  dynamic "setting" {
    for_each = local.beanstalk_settings

    content {
      namespace = setting.value.namespace
      name      = setting.value.name
      value     = setting.value.value
    }
  }

  lifecycle {
    # The deploy script changes the version; managed platform updates change the stack
    ignore_changes = [version_label, solution_stack_name]

    postcondition {
      condition     = self.cname == local.backend_cname
      error_message = "The Beanstalk CNAME must match the CloudFront API origin (${local.backend_cname})."
    }
  }

  depends_on = [
    aws_iam_role_policy_attachment.backend_instance,
    aws_iam_role_policy_attachment.beanstalk_service,
    aws_iam_role_policy.backend_instance,
  ]
}
