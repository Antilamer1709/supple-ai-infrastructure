output "region" {
  description = "AWS region of the regional resources."
  value       = var.region
}

output "cloudfront_url" {
  description = "Public HTTPS address of the app; the API is under /api and Swagger UI at /api/swagger-ui.html."
  value       = local.app_url
}

output "cloudfront_distribution_id" {
  description = "CloudFront distribution ID, used for cache invalidations."
  value       = aws_cloudfront_distribution.main.id
}

output "frontend_bucket" {
  description = "S3 bucket holding the Angular build."
  value       = aws_s3_bucket.frontend.bucket
}

output "media_bucket" {
  description = "S3 bucket holding the catalog images (ingredients/, ...); the backend's SUPPLE_MEDIA_BUCKET."
  value       = aws_s3_bucket.media.bucket
}

output "media_base_url" {
  description = "HTTPS address of the media distribution that serves the catalog images; the backend's SUPPLE_MEDIA_BASE_URL."
  value       = "https://${aws_cloudfront_distribution.media.domain_name}"
}

output "artifacts_bucket" {
  description = "S3 bucket holding the backend JARs (Beanstalk application versions)."
  value       = aws_s3_bucket.artifacts.bucket
}

output "beanstalk_application_name" {
  description = "Elastic Beanstalk application name."
  value       = aws_elastic_beanstalk_application.backend.name
}

output "beanstalk_environment_name" {
  description = "Elastic Beanstalk environment name."
  value       = aws_elastic_beanstalk_environment.backend.name
}

output "cognito_user_pool_id" {
  description = "Cognito user pool ID."
  value       = aws_cognito_user_pool.main.id
}

output "cognito_issuer_uri" {
  description = "JWT issuer: the frontend's oidcIssuerUri and the backend's COGNITO_ISSUER_URI."
  value       = "https://${aws_cognito_user_pool.main.endpoint}"
}

output "cognito_client_id" {
  description = "Back-office client ID for the frontend and the backend's COGNITO_BACKOFFICE_CLIENT_ID."
  value       = aws_cognito_user_pool_client.backoffice.id
}

output "cognito_mobile_client_id" {
  description = "Mobile app client ID for the mobile guide and the backend's COGNITO_MOBILE_CLIENT_ID."
  value       = aws_cognito_user_pool_client.mobile.id
}

output "mobile_redirect_urls" {
  description = "The mobile app client's sign-in callback and sign-out URLs."
  value = {
    callback = one(aws_cognito_user_pool_client.mobile.callback_urls)
    signout  = one(aws_cognito_user_pool_client.mobile.logout_urls)
  }
}

output "cognito_domain" {
  description = "Cognito login domain (Managed Login pages and the /logout endpoint)."
  value       = "https://${aws_cognito_user_pool_domain.main.domain}.auth.${var.region}.amazoncognito.com"
}

output "database_secret_arn" {
  description = "Secrets Manager secret holding the RDS master user and password."
  value       = aws_db_instance.main.master_user_secret[0].secret_arn
}

output "monitoring_dashboard_url" {
  description = "CloudWatch dashboard with the alarms and the backend, database and CloudFront graphs (docs/monitoring.md)."
  value       = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards/dashboard/${aws_cloudwatch_dashboard.main.dashboard_name}"
}
