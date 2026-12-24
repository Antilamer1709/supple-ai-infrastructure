# Production backend configuration

Terraform sets `SPRING_PROFILES_ACTIVE=prod` on Elastic Beanstalk and supplies the backend's
[eleven production service settings](../../supple-ai-backend/README.md#configuration). Ten are regular
application environment settings. Beanstalk injects `SPRING_DATASOURCE_PASSWORD` through the
environment secrets namespace using the `password` field of the RDS-managed secret. The application
uses its instance role for AWS calls.

The deployment script reads the currently deployed configuration before uploading the JAR. It
selects the profile from the ordinary application environment namespace and ignores pending or failed
drafts. That read uses the deploying identity's `elasticbeanstalk:DescribeConfigurationSettings`
permission. Once the application starts with `prod`, its early configuration validation
checks the required service settings before database initialization.

Terraform's mock plan tests protect the source configuration. The deployment check covers the
running environment at the time of the read. A manual deployment that omits the profile, or removing
it after deployment, can still allow startup with local defaults. The [deployment guide](../README.md#deploying)
describes the order for infrastructure changes and JAR deployments.
