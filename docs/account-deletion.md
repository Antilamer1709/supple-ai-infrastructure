# Account deletion

A user can delete their own account from the mobile app, and admins can delete plain users and themselves from Users; super admins may also delete admins. Another super admin can only be deleted in the console. See [admin roles](admin-roles.md). Either way the backend erases the user's onboarding answers and removes the account from the Cognito user pool. The API contract and what is kept are documented in the backend (`../supple-ai-backend/docs/account-deletion.md`); this page covers the infrastructure side.

## Permission

The backend instance role has a `DeleteUserPoolUsers` policy statement in `backend.tf`, scoped to the application's Cognito pool ARN:

| Permission                    | Purpose                                                   |
| ----------------------------- | --------------------------------------------------------- |
| `cognito-idp:AdminDeleteUser` | Remove an account, with its group memberships, from the pool. |

The separate `ManageAdminGroup` statement also permits admin-group add/remove; superadmin membership stays console-only. The backend finds the account's username with `ListUsers` (the `ReadUserPool` statement) before deleting it, because federated accounts are named `<provider>_<id>`, not by their email. Super admins manage the `admin` group from the back office, so a deleted admin who signs up again is an ordinary user until a super admin adds them back.

## Effects outside the database

- **Sign-in.** Cognito stops refreshing the deleted account's tokens at once, but the backend validates access tokens on its own, so one already issued keeps working until it expires (at most 60 minutes, the app clients' access-token lifetime in `cognito.tf`). The same delay applies when someone is removed from the `admin` group.
- **Re-registration.** The same email or Google account can sign up again right away and gets a new `sub`.
- **Logs.** Request log lines carry the user's `sub` (`userSub`). They aren't scrubbed; the Beanstalk log group expires them after 30 days (`RetentionInDays` in `backend.tf`).
- **Database backups.** RDS automated backups still contain the erased answers and age estimate until they age out after `db_backup_retention_days` (1 day by default). The final snapshot taken on `terraform destroy` isn't expired automatically.

The [troubleshooting guide](../README.md#troubleshooting-the-first-apply) covers a missing permission.
