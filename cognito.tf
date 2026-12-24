locals {
  google_enabled = var.google_client_id != "" && var.google_client_secret != ""
  cognito_domain = "https://${aws_cognito_user_pool_domain.main.domain}.auth.${var.region}.amazoncognito.com"

  mobile_callback_url = "${local.mobile_url_scheme}://callback"
  swagger_callbacks = [
    "${local.app_url}/api/swagger-ui/oauth2-redirect.html",
    "http://localhost:5000/api/swagger-ui/oauth2-redirect.html",
  ]
}

# One pool for admins and regular users. Anyone can sign up; superadmin membership
# is console-only, and super admins manage the admin group from the back office.
resource "aws_cognito_user_pool" "main" {
  name           = local.name
  user_pool_tier = "ESSENTIALS"
  # Stops `terraform destroy` (or a mistaken replacement) from deleting every user
  deletion_protection = "ACTIVE"

  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]

  username_configuration {
    case_sensitive = false
  }

  admin_create_user_config {
    allow_admin_create_user_only = false
  }

  password_policy {
    minimum_length                   = 8
    require_lowercase                = true
    require_uppercase                = true
    require_numbers                  = true
    require_symbols                  = true
    temporary_password_validity_days = 7
  }

  account_recovery_setting {
    recovery_mechanism {
      name     = "verified_email"
      priority = 1
    }
  }

  # Cognito's built-in sender: about 50 emails a day, enough for a few users.
  # Switch to SES when sign-ups outgrow it.
  email_configuration {
    email_sending_account = "COGNITO_DEFAULT"
  }

  # The code email's subject and HTML body come from email.tf (docs/verification-email.md)
  verification_message_template {
    default_email_option = "CONFIRM_WITH_CODE"
    email_subject        = local.verification_email_subject
    email_message        = local.verification_email_message
  }

  mfa_configuration = "OFF"

  lifecycle {
    precondition {
      condition     = length(split("{####}", local.verification_email_message)) == 2
      error_message = "The verification email must contain the {####} code placeholder exactly once."
    }
    precondition {
      condition     = length(local.verification_email_message) <= 20000
      error_message = "The verification email is longer than Cognito's 20,000-character limit."
    }
  }
}

# The backend grants ROLE_ADMIN to back-office tokens with this group or superadmin,
# so the name must be exactly "admin". Super admins add and remove its members from the back
# office (the instance role's ManageAdminGroup statement in backend.tf).
resource "aws_cognito_user_group" "admin" {
  name         = "admin"
  user_pool_id = aws_cognito_user_pool.main.id
  description  = "Back-office administrators"
}

# The backend maps it to ROLE_SUPERADMIN, which includes admin access and alone may change the
# admin group, so the name must be exactly "superadmin". Terraform never manages its members:
# a person adds them by hand in the console, and the backend never writes to this group.
resource "aws_cognito_user_group" "superadmin" {
  name         = "superadmin"
  user_pool_id = aws_cognito_user_pool.main.id
  description  = "Back-office super admins: manage who is an admin. Members are added by hand in the console"
}

# Google's built-in social provider (not a generic OIDC one: those get only 50 free monthly users)
resource "aws_cognito_identity_provider" "google" {
  count = local.google_enabled ? 1 : 0

  user_pool_id  = aws_cognito_user_pool.main.id
  provider_name = "Google"
  provider_type = "Google"

  provider_details = {
    client_id        = var.google_client_id
    client_secret    = var.google_client_secret
    authorize_scopes = "openid email profile"
    # Cognito fills these in itself; listing them keeps the plan free of diffs
    attributes_url                = "https://people.googleapis.com/v1/people/me?personFields="
    attributes_url_add_attributes = "true"
    authorize_url                 = "https://accounts.google.com/o/oauth2/v2/auth"
    oidc_issuer                   = "https://accounts.google.com"
    token_request_method          = "POST"
    token_url                     = "https://www.googleapis.com/oauth2/v4/token"
  }

  # `picture` is the avatar URL the app shows. Every social provider maps its avatar to it;
  # one without an avatar leaves it unmapped and its users get the default avatar.
  attribute_mapping = {
    username       = "sub"
    email          = "email"
    email_verified = "email_verified"
    given_name     = "given_name"
    family_name    = "family_name"
    picture        = "picture"
  }
}

# Public client for the Angular back-office: authorization code flow with PKCE, no secret
resource "aws_cognito_user_pool_client" "backoffice" {
  name         = "${local.name}-bo"
  user_pool_id = aws_cognito_user_pool.main.id

  generate_secret                      = false
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  # 'profile' releases given_name/family_name and picture, shown in the app's user settings
  # dialog (the picture also in the sidebar)
  allowed_oauth_scopes         = ["phone", "openid", "email", "profile"]
  supported_identity_providers = concat(["COGNITO"], aws_cognito_identity_provider.google[*].provider_name)

  callback_urls = concat(["${local.app_url}/callback", "${local.local_dev_url}/callback"], local.swagger_callbacks)
  logout_urls   = [local.app_url, local.local_dev_url]

  explicit_auth_flows           = ["ALLOW_USER_AUTH", "ALLOW_USER_SRP_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"]
  prevent_user_existence_errors = "ENABLED"
  enable_token_revocation       = true

  access_token_validity  = 60
  id_token_validity      = 60
  refresh_token_validity = 30

  token_validity_units {
    access_token  = "minutes"
    id_token      = "minutes"
    refresh_token = "days"
  }
}

# Public client for the mobile app, created ahead of the app so its developer never needs AWS
# access. It allows both Managed Login in the system browser (code + PKCE, Google included) and
# native sign-in screens through the Cognito SDK or Amplify (USER_AUTH / SRP).
resource "aws_cognito_user_pool_client" "mobile" {
  name         = "${local.name}-mobile"
  user_pool_id = aws_cognito_user_pool.main.id

  generate_secret                      = false
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = ["phone", "openid", "email", "profile"]
  supported_identity_providers         = concat(["COGNITO"], aws_cognito_identity_provider.google[*].provider_name)

  callback_urls = concat([local.mobile_callback_url], local.swagger_callbacks)
  logout_urls   = ["${local.mobile_url_scheme}://signout"]

  explicit_auth_flows           = ["ALLOW_USER_AUTH", "ALLOW_USER_SRP_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"]
  prevent_user_existence_errors = "ENABLED"
  enable_token_revocation       = true

  # Mobile users expect to stay signed in: a 90-day refresh token instead of the back office's 30
  access_token_validity  = 60
  id_token_validity      = 60
  refresh_token_validity = 90

  token_validity_units {
    access_token  = "minutes"
    id_token      = "minutes"
    refresh_token = "days"
  }
}

# Managed Login (version 2), the current Cognito sign-in and sign-up pages
resource "aws_cognito_user_pool_domain" "main" {
  domain                = var.cognito_domain_prefix
  user_pool_id          = aws_cognito_user_pool.main.id
  managed_login_version = 2
}

# Managed Login shows nothing for a client without a style; this one is Cognito's default look
resource "aws_cognito_managed_login_branding" "backoffice" {
  user_pool_id                = aws_cognito_user_pool.main.id
  client_id                   = aws_cognito_user_pool_client.backoffice.id
  use_cognito_provided_values = true
}

resource "aws_cognito_managed_login_branding" "mobile" {
  user_pool_id                = aws_cognito_user_pool.main.id
  client_id                   = aws_cognito_user_pool_client.mobile.id
  use_cognito_provided_values = true
}
