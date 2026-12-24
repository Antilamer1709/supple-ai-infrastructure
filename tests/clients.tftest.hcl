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
  alert_emails         = ["test@example.org"]
  google_client_id     = ""
  google_client_secret = ""
  project              = "example"
  environment          = "test"
  region               = "eu-north-1"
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
