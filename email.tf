# The email Cognito sends with a code: sign-up confirmation, a resent code, an email change and a
# password reset all use this one Polish template (docs/verification-email.md). The logo lives in
# the media bucket, so the email loads it from the media distribution.

locals {
  email_logo_file = "${path.module}/email/logo.png"
  email_logo_url  = "https://${aws_cloudfront_distribution.media.domain_name}/${aws_s3_object.email_logo.key}"

  verification_email_subject = "Twój kod weryfikacyjny Formulated"
  # Indentation is stripped: Cognito counts every character, markup included, against 20,000
  verification_email_message = replace(
    templatefile("${path.module}/email/verification-code.html.tftpl", {
      logo_url = local.email_logo_url
      year     = formatdate("YYYY", plantimestamp())
    }),
    "/\\n[ \\t]+/",
    "\n"
  )
}

# Each version of the logo gets its own key (the start of its MD5), so the year-long immutable
# caching never serves an old one and no CloudFront invalidation is needed. Replacing the file
# uploads the new object, deletes the old one and updates the email in the same apply.
resource "aws_s3_object" "email_logo" {
  bucket        = aws_s3_bucket.media.id
  key           = "email/logo-${substr(filemd5(local.email_logo_file), 0, 8)}.png"
  source        = local.email_logo_file
  source_hash   = filemd5(local.email_logo_file)
  content_type  = "image/png"
  cache_control = "public, max-age=31536000, immutable"
}
