# Admin roles

Terraform creates two empty Cognito groups in `cognito.tf`: `admin` and `superadmin`. Super admin membership is managed only by a person in the Cognito console. The backend treats superadmin as including admin access, so membership in both is unnecessary. Super admins grant or remove ordinary admin membership through the back-office Users screen. Terraform never manages group members.

## Instance-role permissions

`ReadUserPool` in `backend.tf` grants `ListUsers`, `ListUsersInGroup` and `DescribeUserPool` on the pool ARN. User pages read each role group, so they can distinguish admins and super admins.

`ManageAdminGroup` grants `cognito-idp:AdminAddUserToGroup` and `cognito-idp:AdminRemoveUserFromGroup` on that same pool ARN. IAM offers no group condition key for these actions; it cannot restrict them to the admin group. Backend code names only `admin`, rejects super admin targets and authorizes only super admin callers. Keeping superadmin membership console-only depends on that application boundary.

`DeleteUserPoolUsers` separately grants `AdminDeleteUser` for [account deletion](account-deletion.md). The backend restricts deletion by role; nobody may delete another super admin through the back office, though own-account deletion remains allowed.

## Token lifetime

Both app clients issue access and ID tokens for 60 minutes. Membership changes appear in the next token; an existing access token retains its permissions until expiry. There is no forced sign-out on admin removal. A new admin signs in again to refresh the back-office page's role. Removing an account stops future token refreshes but does not invalidate its existing access token.
