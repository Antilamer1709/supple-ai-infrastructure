#!/usr/bin/env bash
# Exercises the deploy script with local stubs. No backend checkout or AWS access is needed.
set -euo pipefail

INFRA_DIR="$(cd "$(dirname "$0")/.." && pwd)"
FIXTURE="$(mktemp -d)"
trap 'rm -rf "$FIXTURE"' EXIT
mkdir -p "$FIXTURE/bin" "$FIXTURE/backend"

cat >"$FIXTURE/bin/terraform" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == -chdir=* && "$2" == output && "$3" == -raw ]]
case "$4" in
  region) echo eu-north-1 ;;
  beanstalk_application_name) echo fixture-app ;;
  beanstalk_environment_name) echo fixture-env ;;
  artifacts_bucket) echo fixture-bucket ;;
  cloudfront_url) echo https://app.example.test ;;
  *) exit 1 ;;
esac
STUB

cat >"$FIXTURE/bin/git" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  rev-parse) echo 123abcd ;;
  status) ;;
  log) echo "Fixture commit" ;;
  *) exit 1 ;;
esac
STUB

cat >"$FIXTURE/backend/mvnw" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
[[ -z "${SPRING_PROFILES_ACTIVE+x}" ]]
echo "mvnw $*" >> "$CALLS"
mkdir -p target
touch target/fixture.jar
STUB

cat >"$FIXTURE/bin/aws" <<'STUB'
#!/usr/bin/env python3
import json
import os
import sys
from pathlib import Path

service, action, *args = sys.argv[1:]
calls = Path(os.environ["CALLS"])
with calls.open("a") as log:
    print(service, action, file=log)

def option(name):
    return args[args.index(name) + 1]

if (service, action) == ("elasticbeanstalk", "describe-configuration-settings"):
    assert option("--application-name") == "fixture-app"
    assert option("--environment-name") == "fixture-env"
    assert option("--region") == "eu-north-1"
    assert option("--query") == (
        "ConfigurationSettings[?DeploymentStatus=='deployed'].OptionSettings[] | "
        "[?Namespace=='aws:elasticbeanstalk:application:environment' && OptionName=='SPRING_PROFILES_ACTIVE'].Value"
    )
    assert option("--output") == "json"

    namespace = "aws:elasticbeanstalk:application:environment"
    profile = "SPRING_PROFILES_ACTIVE"
    scenario = os.environ["SCENARIO"]
    if scenario == "unreadable":
        sys.exit("lookup failure fixture marker")

    def settings(status, values):
        return {"DeploymentStatus": status, "OptionSettings": [
            {"Namespace": namespace, "OptionName": profile, "Value": value} for value in values
        ]}

    configurations = {
        "deployed": [settings("deployed", ["prod"])],
        "pending-only": [settings("pending", ["prod"])],
        "failed-draft": [settings("failed", ["keycloak"]), settings("deployed", ["prod"])],
        "draft-with-missing-deployed": [settings("pending", ["prod"]), settings("deployed", [])],
        "empty": [],
        "blank": [settings("deployed", [""])],
        "duplicate": [settings("deployed", ["prod", "prod"])],
        "duplicate-with-blank": [settings("deployed", ["prod", ""])],
        "wrong": [settings("deployed", ["keycloak"])],
        "mixed": [settings("deployed", ["prod,keycloak"])],
        "padded": [settings("deployed", [" prod "])],
        "other-options": [{"DeploymentStatus": "deployed", "OptionSettings": [
            {"Namespace": namespace + "secrets", "OptionName": profile, "Value": "prod"},
            {"Namespace": namespace, "OptionName": "OTHER_OPTION", "Value": "prod"},
            {"Namespace": namespace + "secrets", "OptionName": "SPRING_DATASOURCE_PASSWORD",
             "Value": "secret fixture marker"}
        ]}],
    }[scenario]
    # Evaluate the verified query against each fixture, including its draft and unrelated options.
    print(json.dumps([
        setting["Value"]
        for config in configurations if config["DeploymentStatus"] == "deployed"
        for setting in config["OptionSettings"]
        if setting["Namespace"] == namespace and setting["OptionName"] == profile
    ], indent=4))
elif (service, action) == ("elasticbeanstalk", "update-environment"):
    calls.with_suffix(".version").write_text(option("--version-label"))
elif (service, action) == ("elasticbeanstalk", "describe-environments"):
    print({
        "Environments[0].Status": lambda: "Ready",
        "Environments[0].VersionLabel": calls.with_suffix(".version").read_text,
        "Environments[0].HealthStatus": lambda: "Ok",
    }[option("--query")]())
else:
    assert (service, action) in {("s3", "cp"), ("elasticbeanstalk", "create-application-version")}
STUB

chmod +x "$FIXTURE/bin/"* "$FIXTURE/backend/mvnw"
export PATH="$FIXTURE/bin:$PATH"
export BACKEND_DIR="$FIXTURE/backend" CALLS="$FIXTURE/calls"
unset SPRING_PROFILES_ACTIVE

run_case() {
  local scenario="$1" expected="$2" skip_tests="$3" maven_call="mvnw -B clean package" result=0
  : > "$CALLS"
  SCENARIO="$scenario" SKIP_TESTS="$skip_tests" bash "$INFRA_DIR/scripts/deploy-backend.sh" \
    >"$FIXTURE/output" 2>&1 || result=$?
  if [[ "$result" -ne "$expected" ]]; then
    cat "$FIXTURE/output" >&2
    echo "error: $scenario exited $result, expected $expected" >&2
    exit 1
  fi
  if [[ "$skip_tests" == 1 ]]; then
    maven_call="$maven_call -DskipTests"
  fi
  {
    echo "$maven_call"
    echo "elasticbeanstalk describe-configuration-settings"
    if [[ "$expected" -eq 0 ]]; then
      echo "s3 cp"
      echo "elasticbeanstalk create-application-version"
      echo "elasticbeanstalk update-environment"
      echo "elasticbeanstalk describe-environments"
      echo "elasticbeanstalk describe-environments"
      echo "elasticbeanstalk describe-environments"
    fi
  } | diff -u - "$CALLS"

  if [[ "$expected" -ne 0 ]]; then
    grep -q 'SPRING_PROFILES_ACTIVE' "$FIXTURE/output"
    grep -qi 'apply the reviewed Terraform change first' "$FIXTURE/output"
  fi
  if [[ "$scenario" == "unreadable" ]]; then
    grep -q 'elasticbeanstalk:DescribeConfigurationSettings' "$FIXTURE/output"
  fi
  if grep -q 'fixture marker' "$FIXTURE/output"; then
    echo "error: $scenario exposed a value from the lookup" >&2
    exit 1
  fi
}

run_case deployed 0 0
run_case failed-draft 0 1
run_case pending-only 1 1
for scenario in draft-with-missing-deployed empty blank duplicate duplicate-with-blank wrong mixed padded other-options unreadable; do
  run_case "$scenario" 1 0
done
echo "Backend deploy profile checks passed."
