# Admin roles

`cognito.tf` creates two empty Cognito groups, `admin` and `superadmin`. The backend maps them to its admin and super admin roles by name, and a super admin also gets admin access, so one group is enough for each person. The names must stay exactly as they are. Terraform never manages either group's members:

- **`superadmin`**: a person adds and removes members by hand in the Cognito console (setup step 11 in the README). Nothing else ever changes this group.
- **`admin`**: super admins make users admins, and remove admin access, on the back office's Users screen; the backend then changes the group.

The backend's own rules (who may do what, the audit entries) are in `../supple-ai-backend/docs/admin-roles.md`.

## App clients

Both public clients use the same pool. Beanstalk gets `COGNITO_ISSUER_URI` from that pool,
`COGNITO_BACKOFFICE_CLIENT_ID` from `aws_cognito_user_pool_client.backoffice` and
`COGNITO_MOBILE_CLIENT_ID` from `aws_cognito_user_pool_client.mobile`. This binds internal
requests to back-office sign-ins and the secure mobile API to mobile sign-ins. Replacing
a client updates the matching environment variable without granting any new IAM permissions.

Both clients allow the Swagger authorization-code callback at
`/api/swagger-ui/oauth2-redirect.html` on the HTTPS application origin and on
`http://localhost:5000` for local Cognito testing. The existing Angular and native mobile
callbacks and sign-out URLs remain in place. The `mobile_redirect_urls` output contains
only the native redirects. Beanstalk receives the Managed Login base URL as `COGNITO_DOMAIN`
for browser sign-in. The separate `COGNITO_ISSUER_URI` identifies the pool that signs tokens.

Both clients now depend on the CloudFront domain for callbacks. Reading the API origin
from the Beanstalk resource would create a dependency cycle through either client. CloudFront instead
uses the [regional Beanstalk hostname](https://docs.aws.amazon.com/elasticbeanstalk/latest/dg/customdomains.html)
derived from the configured prefix and region. A postcondition on the environment checks
that the assigned hostname matches the origin.

## Instance-role permissions

`ReadUserPool` in `backend.tf` grants `ListUsers`, `ListUsersInGroup` and `DescribeUserPool` on the pool ARN. A Users page reads the members of both groups, so it can tell admins from super admins.

`ManageAdminGroup` grants `cognito-idp:AdminAddUserToGroup` and `cognito-idp:AdminRemoveUserFromGroup` on the same pool ARN. IAM has no condition key for the group these actions name, and the pool is their only resource, so the policy can't limit them to `admin`. Keeping `superadmin` console-only therefore depends on the backend: it names only `admin` in these calls, refuses every request that targets a super admin, and lets only super admins make the request.

`DeleteUserPoolUsers` grants `AdminDeleteUser` for [account deletion](account-deletion.md). The backend limits who may delete whom by role; another super admin's account can only be deleted in the console.

## Token lifetime

Both app clients issue access and ID tokens for 60 minutes. A membership change shows in the person's next token; an access token already issued keeps its groups until it expires. Nothing signs a removed admin out. A new admin signs in to the back office again to get the admin screens. Deleting an account stops its token refreshes but doesn't invalidate the access token it already has.
