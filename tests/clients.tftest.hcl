# Exercise the root graph without AWS credentials, remote state or an apply.
mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
  mock_data "aws_availability_zones" {
    defaults = { names = ["eu-north-1a", "eu-north-1b"] }
  }
}

variables {
  cognito_domain_prefix = "example-login"
  alert_emails          = ["test@example.org"]
  google_client_id      = ""
  google_client_secret  = ""
  project               = "example"
  environment           = "test"
  region                = "eu-north-1"
}

override_resource {
  target          = aws_cognito_user_pool_client.backoffice
  override_during = plan
  values          = { id = "test-bo" }
}

override_resource {
  target          = aws_cognito_user_pool_client.mobile
  override_during = plan
  values          = { id = "test-mobile" }
}

override_resource {
  target          = aws_cloudfront_distribution.main
  override_during = plan
  values          = { domain_name = "app.example.org" }
}

run "client_isolation" {
  command = plan

  assert {
    condition = {
      for setting in local.beanstalk_settings : setting.name => setting.value
      if endswith(setting.name, "_CLIENT_ID")
      } == {
      COGNITO_BACKOFFICE_CLIENT_ID = "test-bo"
      COGNITO_MOBILE_CLIENT_ID     = "test-mobile"
    }
    error_message = "Beanstalk must receive each app client's own ID."
  }

  assert {
    condition = one([
      for origin in aws_cloudfront_distribution.main.origin : origin.domain_name
      if origin.origin_id == local.backend_origin_id
    ]) == "${aws_elastic_beanstalk_environment.backend.cname_prefix}.eu-north-1.elasticbeanstalk.com"
    error_message = "The API origin must follow the regional Beanstalk hostname."
  }
}

run "cloudfront_routing" {
  command = plan

  override_resource {
    target          = aws_cloudfront_function.angular_routes
    override_during = plan
    values          = { arn = "arn:aws:cloudfront::123456789012:function/example-test-angular-routes" }
  }

  assert {
    condition     = length(aws_cloudfront_distribution.main.custom_error_response) == 0
    error_message = "Distribution-wide error pages can replace API status codes and problem details with Angular HTML."
  }

  assert {
    condition = length(aws_cloudfront_distribution.main.ordered_cache_behavior) == 1 && alltrue([
      for api in aws_cloudfront_distribution.main.ordered_cache_behavior :
      api.path_pattern == "/api/*" && api.target_origin_id == local.backend_origin_id &&
      api.cache_policy_id == data.aws_cloudfront_cache_policy.caching_disabled.id &&
      api.origin_request_policy_id == data.aws_cloudfront_origin_request_policy.all_viewer_except_host.id &&
      length(api.function_association) == 0 && length(api.lambda_function_association) == 0
    ])
    error_message = "All API and Swagger requests must reach Beanstalk uncached with viewer credentials and no SPA rewrites."
  }

  assert {
    condition = (
      aws_cloudfront_distribution.main.default_root_object == "index.html" &&
      one(aws_cloudfront_distribution.main.default_cache_behavior).target_origin_id == local.frontend_origin_id &&
      aws_cloudfront_function.angular_routes.publish &&
      aws_cloudfront_function.angular_routes.code == file("${path.module}/cloudfront/angular-routes.js") &&
      one(one(aws_cloudfront_distribution.main.default_cache_behavior).function_association) == {
        event_type   = "viewer-request"
        function_arn = aws_cloudfront_function.angular_routes.arn
      }
    )
    error_message = "The S3 behavior must run the published Angular router before cache lookup."
  }

  assert {
    condition     = length(one(aws_cloudfront_distribution.media.default_cache_behavior).function_association) == 0
    error_message = "Catalog images must bypass the Angular router."
  }
}

run "production_configuration" {
  command = plan

  assert {
    condition = [
      for setting in local.beanstalk_settings : setting.namespace if setting.name == "SPRING_PROFILES_ACTIVE"
      ] == ["aws:elasticbeanstalk:application:environment"] && [
      for setting in local.beanstalk_settings : setting.value if setting.name == "SPRING_PROFILES_ACTIVE"
    ] == ["prod"]
    error_message = "Beanstalk must set exactly one SPRING_PROFILES_ACTIVE=prod application environment variable."
  }

  assert {
    condition = alltrue([
      for name in [
        "SPRING_DATASOURCE_URL",
        "SPRING_DATASOURCE_USERNAME",
        "COGNITO_ISSUER_URI",
        "COGNITO_DOMAIN",
        "COGNITO_BACKOFFICE_CLIENT_ID",
        "COGNITO_MOBILE_CLIENT_ID",
        "SUPPLE_MEDIA_BUCKET",
        "SUPPLE_MEDIA_BASE_URL",
        "SUPPLE_MEDIA_ENDPOINT",
        "SUPPLE_MEDIA_PATH_STYLE_ACCESS",
        ] : [
        for setting in local.beanstalk_settings : setting.namespace if setting.name == name
      ] == ["aws:elasticbeanstalk:application:environment"]
    ])
    error_message = "Beanstalk must set each required production variable exactly once in the application environment."
  }

  assert {
    condition = [
      for setting in local.beanstalk_settings : setting.namespace if setting.name == "SPRING_DATASOURCE_PASSWORD"
    ] == ["aws:elasticbeanstalk:application:environmentsecrets"]
    error_message = "Beanstalk must inject SPRING_DATASOURCE_PASSWORD once from the secret namespace."
  }

  assert {
    condition = [
      for setting in local.beanstalk_settings : setting.value if setting.name == "SUPPLE_MEDIA_PATH_STYLE_ACCESS"
    ] == ["false"]
    error_message = "The production media client must use virtual-hosted style addressing."
  }
}

run "reject_unexpected_beanstalk_cname" {
  command = plan

  override_resource {
    target          = aws_elastic_beanstalk_environment.backend
    override_during = plan
    values = {
      cname              = "unexpected.example.org"
      autoscaling_groups = ["test-asg"]
    }
  }

  expect_failures = [aws_elastic_beanstalk_environment.backend]
}

run "public_oauth_clients" {
  command = plan

  assert {
    condition = alltrue([
      for client in [aws_cognito_user_pool_client.backoffice, aws_cognito_user_pool_client.mobile] :
      !client.generate_secret && client.allowed_oauth_flows_user_pool_client &&
      client.allowed_oauth_flows == toset(["code"]) && contains(client.allowed_oauth_scopes, "openid")
    ])
    error_message = "Both clients must be public and allow only the OAuth authorization code flow."
  }

  assert {
    condition = aws_cognito_user_pool_client.backoffice.callback_urls == toset([
      "https://app.example.org/callback",
      "http://localhost:4200/callback",
      "https://app.example.org/api/swagger-ui/oauth2-redirect.html",
      "http://localhost:5000/api/swagger-ui/oauth2-redirect.html",
      ]) && aws_cognito_user_pool_client.mobile.callback_urls == toset([
      "formulated://callback",
      "https://app.example.org/api/swagger-ui/oauth2-redirect.html",
      "http://localhost:5000/api/swagger-ui/oauth2-redirect.html",
    ])
    error_message = "Keep exact Swagger redirects and each application's own callback."
  }

  assert {
    condition = output.mobile_redirect_urls == {
      callback = "formulated://callback"
      signout  = "formulated://signout"
    } && aws_cognito_user_pool_client.backoffice.logout_urls == toset(["https://app.example.org", "http://localhost:4200"])
    error_message = "Swagger must not change sign-out URLs or the native mobile output."
  }

  assert {
    condition = output.cognito_domain == "https://example-login.auth.eu-north-1.amazoncognito.com" && one([
      for setting in local.beanstalk_settings : setting.value if setting.name == "COGNITO_DOMAIN"
    ]) == output.cognito_domain
    error_message = "Swagger and the frontend must use the same Managed Login domain."
  }
}
