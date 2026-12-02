#!/usr/bin/env bats

# Combined smoke + integration test suite for docker-port-forward.
#
# Smoke tests (the block marked "CLI smoke tests") run without a Docker
# daemon and cover help, metadata, and flag validation.
#
# Integration tests ("feature integration tests") require a reachable Docker
# daemon and automatically skip when one is not available. They spin up a
# disposable target container (nginx:alpine or redis:alpine) and drive the
# CLI end-to-end, verifying real container state.
#
# Run with:
#   bats test.bats                      # both smoke and integration
#   bats test.bats -f 'smoke'           # to limit by name substring

bats_require_minimum_version 1.5.0

export SYSTEM_NAME="$(uname -s | tr '[:upper:]' '[:lower:]')"

ARCH="$(uname -m)"
case "$ARCH" in
  x86_64) ARCH="amd64" ;;
  aarch64) ARCH="arm64" ;;
  arm64) ARCH="arm64" ;;
esac
export DOCKER_PORT_FORWARD="${BATS_TEST_DIRNAME}/build/${SYSTEM_NAME}/docker-port-forward-${ARCH}"
export INTEGRATION_LABEL="dpf-bats-integration"

# ---------------------------------------------------------------------------
# bats helpers
# ---------------------------------------------------------------------------

flunk() {
  {
    if [[ "$#" -eq 0 ]]; then
      cat -
    else
      echo "$*"
    fi
  }
  return 1
}

assert_equal() {
  if [[ "$1" != "$2" ]]; then
    {
      echo "expected: $1"
      echo "actual:   $2"
    } | flunk
  fi
}

assert_exit_status() {
  exit_status="$1"
  if [[ "$status" -ne "$exit_status" ]]; then
    {
      echo "expected exit status: $exit_status"
      echo "actual exit status:   $status"
    } | flunk
  fi
}

assert_failure() {
  if [[ "$status" -eq 0 ]]; then
    echo "output: $output"
    flunk "expected failed exit status"
  elif [[ "$#" -gt 0 ]]; then
    assert_output "$1"
  fi
}

assert_success() {
  if [[ "$status" -ne 0 ]]; then
    echo "output: $output"
    flunk "command failed with exit status $status"
  elif [[ "$#" -gt 0 ]]; then
    assert_output "$1"
  fi
}

assert_output() {
  local expected
  if [[ $# -eq 0 ]]; then
    expected="$(cat -)"
  else
    expected="$1"
  fi
  assert_equal "$expected" "$output"
}

assert_output_contains() {
  if [[ "$output" != *"$1"* ]]; then
    echo "output: $output"
    flunk "expected output to contain: $1"
  fi
}

refute_output_contains() {
  local unexpected="$1"
  if [[ "$output" == *"$unexpected"* ]]; then
    echo "output: $output"
    flunk "expected output NOT to contain: $unexpected"
  fi
}

# require_docker skips the current test when no Docker daemon is reachable.
require_docker() {
  if [ "${DOCKER_AVAILABLE:-0}" != "1" ]; then
    skip "Docker daemon not reachable"
  fi
}

# free_port prints an unused TCP port on 127.0.0.1 by asking the kernel for one.
free_port() {
  python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'
}

# wait_http waits up to the given seconds for the URL to return 200 OK.
wait_http() {
  local url="$1"
  local timeout="${2:-10}"
  local deadline=$(($(date +%s) + timeout))
  while [ "$(date +%s)" -lt "$deadline" ]; do
    if curl -fsS -m 2 "$url" >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.2
  done
  return 1
}

# target_id prints the full id of $TARGET.
target_id() {
  docker inspect -f '{{.Id}}' "$TARGET"
}

# helpers_for_target prints the count of helper containers for the current
# $TARGET filtered by state (e.g., "running", "" for all).
helpers_for_target() {
  local state_filter=()
  if [ -n "${1:-}" ]; then
    state_filter+=("--filter" "status=${1}")
  fi
  docker ps -aq "${state_filter[@]}" \
    --filter "label=com.dokku.port-forward=true" \
    --filter "label=com.dokku.port-forward.target=$(target_id)" \
    | wc -l | tr -d ' '
}

# start_nginx_target starts the standard nginx:alpine target used by most
# integration tests. Exports $TARGET.
start_nginx_target() {
  export TARGET="bats-target-${BATS_TEST_NUMBER}-$$"
  docker rm -f "$TARGET" >/dev/null 2>&1 || true
  docker run -d --name "$TARGET" --label "${INTEGRATION_LABEL}=true" nginx:alpine >/dev/null
}

# start_redis_target starts a redis:alpine target (unprivileged port 6379)
# for the auto-detect test. Exports $TARGET.
start_redis_target() {
  export TARGET="bats-redis-${BATS_TEST_NUMBER}-$$"
  docker rm -f "$TARGET" >/dev/null 2>&1 || true
  docker run -d --name "$TARGET" --label "${INTEGRATION_LABEL}=true" redis:alpine >/dev/null
}

# ---------------------------------------------------------------------------
# setup / teardown
# ---------------------------------------------------------------------------

setup_file() {
  export DOCKER_AVAILABLE=0
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    export DOCKER_AVAILABLE=1
    docker pull nginx:alpine >/dev/null
    docker pull redis:alpine >/dev/null
  fi
}

setup() {
  export TARGET=""
}

teardown() {
  # Remove every helper container this test created + the target (if any).
  if [ "${DOCKER_AVAILABLE:-0}" = "1" ]; then
    docker ps -aq --filter "label=${INTEGRATION_LABEL}=true" | xargs -r docker rm -f >/dev/null 2>&1 || true
    if [ -n "$TARGET" ]; then
      docker rm -f "$TARGET" >/dev/null 2>&1 || true
    fi
    docker network ls -q --filter "label=${INTEGRATION_LABEL}=true" | xargs -r docker network rm >/dev/null 2>&1 || true
  fi
}

# ---------------------------------------------------------------------------
# CLI smoke tests (no Docker daemon required)
# ---------------------------------------------------------------------------

@test "smoke: binary exists" {
  [ -x "$DOCKER_PORT_FORWARD" ]
}

@test "smoke: help prints usage" {
  run "$DOCKER_PORT_FORWARD" --help
  assert_success
  assert_output_contains "port-forward"
  assert_output_contains "Forward one or more local ports to a container"
}

@test "smoke: port-forward --help documents detach, name, and label" {
  run "$DOCKER_PORT_FORWARD" port-forward --help
  assert_success
  assert_output_contains "--address"
  assert_output_contains "--detach"
  assert_output_contains "--helper-image"
  assert_output_contains "--label"
  assert_output_contains "--name"
  assert_output_contains "--restart"
  assert_output_contains "--log-driver"
  assert_output_contains "--log-opt"
  assert_output_contains "--skip-preflight"
  assert_output_contains "--tcp-half-close-timeout"
  assert_output_contains "<target>"
  assert_output_contains "ports..."
}

@test "smoke: docker-cli-plugin-metadata emits valid JSON" {
  run "$DOCKER_PORT_FORWARD" docker-cli-plugin-metadata
  assert_success
  assert_output_contains '"SchemaVersion"'
  assert_output_contains '"Vendor"'
  assert_output_contains '"ShortDescription"'
}

@test "smoke: port-forward with no args errors" {
  run "$DOCKER_PORT_FORWARD" port-forward
  assert_exit_status 2
  assert_output_contains "This command requires 1 and at most 2 arguments: <target> [ports...]"
}

@test "smoke: port-forward rejects invalid port spec" {
  run "$DOCKER_PORT_FORWARD" port-forward container/foo bad-port
  assert_failure
  assert_output_contains "invalid remote port"
}

@test "smoke: port-forward rejects unknown protocol suffix" {
  run "$DOCKER_PORT_FORWARD" port-forward container/foo 53:53/sctp
  assert_failure
  assert_output_contains "unsupported protocol"
}

@test "smoke: port-forward rejects invalid --pull value" {
  run "$DOCKER_PORT_FORWARD" port-forward --pull bogus container/foo 8080:80
  assert_failure
  assert_output_contains "invalid --pull value"
}

@test "smoke: port-forward rejects invalid --restart value" {
  run "$DOCKER_PORT_FORWARD" port-forward --detach --restart sometimes container/foo 8080:80
  assert_failure
  assert_output_contains "invalid restart policy: unknown policy 'sometimes'"
}

@test "smoke: port-forward rejects --restart without --detach" {
  run "$DOCKER_PORT_FORWARD" port-forward --restart always container/foo 8080:80
  assert_failure
  assert_output_contains "conflicting options: cannot specify both --restart and an attached (auto-removed) helper; use --detach"
}

@test "smoke: port-forward rejects --log-opt with the none log driver" {
  run "$DOCKER_PORT_FORWARD" port-forward --log-driver none --log-opt a=b container/foo 8080:80
  assert_failure
  assert_output_contains "invalid logging opts for driver none"
}

@test "smoke: port-forward rejects a non-IP address in a port spec" {
  run "$DOCKER_PORT_FORWARD" port-forward container/foo example.com:8080:80
  assert_failure
  assert_output_contains 'invalid address "example.com"'
}

@test "smoke: port-forward rejects an unbracketed IPv6 address in a port spec" {
  run "$DOCKER_PORT_FORWARD" port-forward container/foo ::1:8080:80
  assert_failure
  assert_output_contains "IPv6 addresses must be enclosed in brackets"
}

@test "smoke: port-forward rejects a hostname in --address" {
  run "$DOCKER_PORT_FORWARD" port-forward --address example.com container/foo 8080:80
  assert_failure
  assert_output_contains 'invalid --address value "example.com": must be an IP address, "localhost" or "*"'
}

@test "smoke: port-forward rejects --address '*' combined with other addresses" {
  run "$DOCKER_PORT_FORWARD" port-forward --address '*' --address 127.0.0.1 container/foo 8080:80
  assert_failure
  assert_output_contains 'invalid --address value "*": cannot be combined with other addresses'
}

@test "smoke: port-forward rejects a negative --tcp-half-close-timeout" {
  run "$DOCKER_PORT_FORWARD" port-forward --tcp-half-close-timeout -1s container/foo 8080:80
  assert_failure
  assert_output_contains 'invalid --tcp-half-close-timeout value "-1s": must not be negative'
}

@test "smoke: port-forward rejects invalid --label format" {
  run "$DOCKER_PORT_FORWARD" port-forward --label badformat container/foo 8080:80
  assert_failure
  assert_output_contains "invalid --label value"
}

@test "smoke: port-forward rejects empty service name" {
  run "$DOCKER_PORT_FORWARD" port-forward service/ 8080:80
  assert_failure
  assert_output_contains "service name is empty"
}

@test "smoke: version prints something" {
  run "$DOCKER_PORT_FORWARD" version
  assert_success
}

@test "smoke: docker-cli-plugin-metadata is hidden from --help" {
  run /bin/bash -c "'$DOCKER_PORT_FORWARD' --help 2>&1"
  assert_success
  refute_output_contains "docker-cli-plugin-metadata"
}

@test "smoke: plugin arg stripping routes to port-forward" {
  run env DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND="docker" "$DOCKER_PORT_FORWARD" pf --help
  assert_success
  assert_output_contains "port-forward"
  assert_output_contains "<target>"
}

@test "smoke: plugin arg stripping routes cleanup subcommand" {
  run env DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND="docker" "$DOCKER_PORT_FORWARD" pf cleanup --help
  assert_success
  assert_output_contains "--dry-run"
}

@test "smoke: direct invocation without plugin prefix still works" {
  run "$DOCKER_PORT_FORWARD" port-forward --help
  assert_success
  assert_output_contains "<target>"
}

@test "smoke: list --help prints flags" {
  run "$DOCKER_PORT_FORWARD" port-forward list --help
  assert_success
  assert_output_contains "--name"
  assert_output_contains "--stale"
  assert_output_contains "--target"
  assert_output_contains "List port-forward helper containers"
}

@test "smoke: cleanup --help prints flags" {
  run "$DOCKER_PORT_FORWARD" port-forward cleanup --help
  assert_success
  assert_output_contains "--dry-run"
  assert_output_contains "--name"
  assert_output_contains "--stale"
  assert_output_contains "--target"
  assert_output_contains "Remove leftover port-forward helper containers"
}

@test "smoke: invalid --source-range is rejected before docker is contacted" {
  run "$DOCKER_PORT_FORWARD" port-forward --source-range 10.0.0.0/8,192.168.0.0/16 container/missing 8080:80
  assert_failure
  assert_output_contains 'invalid --source-range value "10.0.0.0/8,192.168.0.0/16": must be an IP address or CIDR'
}

# ---------------------------------------------------------------------------
# CLI interface tests (no Docker daemon required)
# ---------------------------------------------------------------------------

# PF_ALL_FLAGS sets every port-forward flag at once
PF_ALL_FLAGS=(
  --address 0.0.0.0 -d --container-running-timeout 5s --env-file e.env
  --label a=b -f c.yml --helper-image img --log-driver json-file
  --log-opt a=b --name n --network net --profile p --project-directory .
  -p proj --pull missing --skip-preflight --restart no
  --tcp-half-close-timeout 1s --udp-timeout 5s
  --quiet --no-color --no-input --no-pager
)

# BAD_SOURCE_RANGE fails port-forward before docker is contacted
BAD_SOURCE_RANGE=(--source-range "10.0.0.0/8,192.168.0.0/16")
BAD_SOURCE_RANGE_ERROR='invalid --source-range value "10.0.0.0/8,192.168.0.0/16"'

@test "[cli] version" {
  run "$DOCKER_PORT_FORWARD" version
  echo "output: $output"
  echo "status: $status"
  [[ "$status" -eq 0 ]]
  [[ -n "$output" ]]
}

@test "[cli] --version" {
  run "$DOCKER_PORT_FORWARD" --version
  echo "output: $output"
  echo "status: $status"
  [[ "$status" -eq 0 ]]
  [[ -n "$output" ]]
}

@test "[cli] port-forward help lists every flag" {
  local invocation
  for invocation in "port-forward --help" "help port-forward" "pf --help"; do
    # shellcheck disable=SC2086
    run env DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND=docker "$DOCKER_PORT_FORWARD" $invocation
    echo "invocation: $invocation"
    echo "output: $output"
    echo "status: $status"
    [[ "$status" -eq 0 ]]
    for flag in --address --container-running-timeout --env-file --label --helper-image \
      --log-driver --log-opt --name --network --profile --project-directory --pull \
      --skip-preflight --source-range --restart --tcp-half-close-timeout --udp-timeout \
      --no-color --no-input --debug --no-pager; do
      [[ "$output" == *"$flag "* ]]
    done
    [[ "$output" == *"-d, --detach"* ]]
    [[ "$output" == *"-f, --file"* ]]
    [[ "$output" == *"-p, --project-name"* ]]
    [[ "$output" == *"-q, --quiet"* ]]
    [[ "$output" == *"<target>"* ]]
  done
}

@test "[cli] list and cleanup help list every flag" {
  run "$DOCKER_PORT_FORWARD" port-forward list --help
  echo "output: $output"
  [[ "$status" -eq 0 ]]
  for flag in --name --stale --target --no-color --quiet; do
    [[ "$output" == *"$flag "* ]]
  done

  run "$DOCKER_PORT_FORWARD" port-forward cleanup --help
  echo "output: $output"
  [[ "$status" -eq 0 ]]
  for flag in --dry-run --name --stale --target --no-color --quiet; do
    [[ "$output" == *"$flag "* ]]
  done
}

@test "[cli] port-forward accepts existing flags" {
  run "$DOCKER_PORT_FORWARD" port-forward "${PF_ALL_FLAGS[@]}" "${BAD_SOURCE_RANGE[@]}" container/missing 8080:80 5432:5432 53:53/udp
  echo "output: $output"
  echo "status: $status"
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"$BAD_SOURCE_RANGE_ERROR"* ]]
}

@test "[cli] port-forward accepts shorthand clusters" {
  run "$DOCKER_PORT_FORWARD" port-forward -pdev -qd -f x.yml --name -d "${BAD_SOURCE_RANGE[@]}" container/missing 8080:80
  echo "output: $output"
  echo "status: $status"
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"$BAD_SOURCE_RANGE_ERROR"* ]]
  [[ "$output" != *"(from flag)"* ]]
}

@test "[cli] port-forward -d means --detach, not --debug" {
  run "$DOCKER_PORT_FORWARD" port-forward --debug "${BAD_SOURCE_RANGE[@]}" container/missing 8080:80
  echo "output: $output"
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"--debug=true (from flag)"* ]]

  run "$DOCKER_PORT_FORWARD" port-forward -d "${BAD_SOURCE_RANGE[@]}" container/missing 8080:80
  echo "output: $output"
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"$BAD_SOURCE_RANGE_ERROR"* ]]
  [[ "$output" != *"(from flag)"* ]]

  run env DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND=docker "$DOCKER_PORT_FORWARD" pf -d "${BAD_SOURCE_RANGE[@]}" container/missing 8080:80
  echo "output: $output"
  [[ "$status" -eq 1 ]]
  [[ "$output" != *"(from flag)"* ]]
}

@test "[cli] list and cleanup accept existing flags" {
  DOCKER_HOST=unix:///nonexistent run "$DOCKER_PORT_FORWARD" port-forward list --name n --stale --target t --quiet --no-color
  echo "output: $output"
  echo "status: $status"
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"failed to connect to the docker API"* ]]

  DOCKER_HOST=unix:///nonexistent run "$DOCKER_PORT_FORWARD" port-forward cleanup --dry-run --name n --stale --target t --quiet --no-color
  echo "output: $output"
  echo "status: $status"
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"failed to connect to the docker API"* ]]
}

@test "[cli] usage errors" {
  run "$DOCKER_PORT_FORWARD" port-forward --nonexistent-flag container/missing
  echo "output: $output"
  [[ "$status" -eq 2 ]]
  [[ "$output" == *"unknown flag"* ]]

  run "$DOCKER_PORT_FORWARD"
  echo "output: $output"
  [[ "$status" -eq 2 ]]
  [[ "$output" == *"port-forward"* ]]

  run -127 "$DOCKER_PORT_FORWARD" nonexistent-command
  echo "output: $output"
  [[ "$status" -eq 127 ]]
  [[ "$output" == *"Unknown command"* ]]
}

@test "[cli] docker-cli-plugin-metadata is hidden and quiet" {
  run "$DOCKER_PORT_FORWARD" --help
  [[ "$status" -eq 0 ]]
  [[ "$output" != *"docker-cli-plugin-metadata"* ]]

  run /bin/bash -c "'$DOCKER_PORT_FORWARD' docker-cli-plugin-metadata 2>&1 >/dev/null"
  echo "stderr: $output"
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
}

@test "[cli] FORCE_COLOR colors output" {
  FORCE_COLOR=1 run "$DOCKER_PORT_FORWARD" port-forward "${BAD_SOURCE_RANGE[@]}" container/missing 8080:80
  echo "output: $output"
  [[ "$status" -eq 1 ]]
  [[ "$output" == *$'\e['* ]]
}

@test "[cli] --no-color disables colors" {
  FORCE_COLOR=1 run "$DOCKER_PORT_FORWARD" port-forward --no-color "${BAD_SOURCE_RANGE[@]}" container/missing 8080:80
  echo "output: $output"
  [[ "$status" -eq 1 ]]
  [[ "$output" != *$'\e['* ]]

  FORCE_COLOR=1 run "$DOCKER_PORT_FORWARD" --no-color port-forward "${BAD_SOURCE_RANGE[@]}" container/missing 8080:80
  [[ "$status" -eq 1 ]]
  [[ "$output" != *$'\e['* ]]

  FORCE_COLOR=1 NO_COLOR=1 run "$DOCKER_PORT_FORWARD" port-forward "${BAD_SOURCE_RANGE[@]}" container/missing 8080:80
  [[ "$status" -eq 1 ]]
  [[ "$output" != *$'\e['* ]]

  FORCE_COLOR=1 DOCKER_PORT_FORWARD_NO_COLOR=1 run "$DOCKER_PORT_FORWARD" port-forward "${BAD_SOURCE_RANGE[@]}" container/missing 8080:80
  [[ "$status" -eq 1 ]]
  [[ "$output" != *$'\e['* ]]
}

# ---------------------------------------------------------------------------
# Feature integration tests (require a Docker daemon)
# ---------------------------------------------------------------------------

@test "integration: detached forward stays up and serves traffic" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-detach-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success
  assert_output_contains "Started detached helper \"$NAME\""

  run docker inspect --format '{{.State.Running}}' "$NAME"
  assert_success
  assert_output "true"

  if ! wait_http "http://127.0.0.1:${PORT}/" 10; then
    flunk "curl to forwarded port ${PORT} never succeeded"
  fi
}

@test "integration: --quiet hides detached forward progress" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-detach-quiet-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --quiet \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success
  refute_output_contains "Started detached helper"
  refute_output_contains "Forwarding"

  run docker inspect --format '{{.State.Running}}' "$NAME"
  assert_success
  assert_output "true"
}

@test "integration: detached helper defaults to unless-stopped restart policy" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-restart-default-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success

  run docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$NAME"
  assert_success
  assert_output "unless-stopped"
}

@test "integration: --restart sets the helper restart policy" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-restart-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --restart on-failure:2 \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success

  run docker inspect -f '{{.HostConfig.RestartPolicy.Name}}:{{.HostConfig.RestartPolicy.MaximumRetryCount}}' "$NAME"
  assert_success
  assert_output "on-failure:2"
}

@test "integration: --log-driver and --log-opt configure the helper logging" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-log-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --log-driver json-file \
    --log-opt max-size=1m \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success

  run docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "max-size"}}' "$NAME"
  assert_success
  assert_output "json-file 1m"
}

@test "integration: --skip-preflight forwards a port below 1024" {
  require_docker
  start_nginx_target
  LOW=987
  NAME="dpf-bats-lowport-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --skip-preflight \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "127.0.0.1:$LOW:80"
  if [[ "$output" == *"port is already allocated"* || "$output" == *"address already in use"* ]]; then
    skip "host port $LOW is already in use"
  fi
  assert_success

  run docker inspect -f '{{(index (index .HostConfig.PortBindings "80/tcp") 0).HostPort}}' "$NAME"
  assert_success
  assert_output "$LOW"

  if ! wait_http "http://127.0.0.1:${LOW}/" 10; then
    flunk "curl to forwarded port ${LOW} never succeeded"
  fi
}

@test "integration: empty host IP spec binds all interfaces" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-allif-spec-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" ":$PORT:80"
  assert_success

  run docker inspect -f '{{len (index .HostConfig.PortBindings "80/tcp")}} {{(index (index .HostConfig.PortBindings "80/tcp") 0).HostIp}}|' "$NAME"
  assert_success
  assert_output "1 |"

  if ! wait_http "http://127.0.0.1:${PORT}/" 10; then
    flunk "curl to forwarded port ${PORT} never succeeded"
  fi
}

@test "integration: --address '*' binds all interfaces" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-allif-flag-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --address '*' \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success

  run docker inspect -f '{{len (index .HostConfig.PortBindings "80/tcp")}} {{(index (index .HostConfig.PortBindings "80/tcp") 0).HostIp}}|' "$NAME"
  assert_success
  assert_output "1 |"

  run docker inspect -f '{{index .Config.Labels "com.dokku.port-forward.addresses"}}' "$NAME"
  assert_success
  assert_output "*"

  if ! wait_http "http://127.0.0.1:${PORT}/" 10; then
    flunk "curl to forwarded port ${PORT} never succeeded"
  fi
}

@test "integration: --tcp-half-close-timeout sets socat -t on TCP forwards" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-halfclose-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --tcp-half-close-timeout 100000000s \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success

  run docker inspect -f '{{index .Config.Cmd 0}}' "$NAME"
  assert_success
  assert_output_contains "socat -t 100000000 TCP-LISTEN:80"

  if ! wait_http "http://127.0.0.1:${PORT}/" 10; then
    flunk "curl to forwarded port ${PORT} never succeeded"
  fi
}

@test "integration: --source-range refuses clients outside the range" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-source-range-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --source-range 192.0.2.0/24 \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success

  run docker inspect -f '{{index .Config.Cmd 0}}' "$NAME"
  assert_success
  assert_output_contains "TCP-LISTEN:80,fork,reuseaddr,pf=ip4,range=192.0.2.0/24 "

  run docker inspect -f '{{index .Config.Labels "com.dokku.port-forward.source-range"}}' "$NAME"
  assert_success
  assert_output "192.0.2.0/24"

  run "$DOCKER_PORT_FORWARD" port-forward list --name "$NAME"
  assert_success
  assert_output_contains "source-range=192.0.2.0/24"

  # no client here is in a documentation range
  if wait_http "http://127.0.0.1:${PORT}/" 3; then
    flunk "a client outside the source range reached the forwarded port ${PORT}"
  fi

  # re-running with every client in range replaces the helper
  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --source-range 0.0.0.0/0 \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success
  assert_output_contains "source range changed from 192.0.2.0/24 to 0.0.0.0/0"

  if ! wait_http "http://127.0.0.1:${PORT}/" 10; then
    flunk "curl to forwarded port ${PORT} never succeeded"
  fi
}

@test "integration: per-port addresses bind each port on its own address" {
  require_docker
  start_nginx_target
  P1=$(free_port)
  P2=$(free_port)
  NAME="dpf-bats-perport-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "127.0.0.1:$P1:80" "0.0.0.0:$P2:8080"
  assert_success

  run docker inspect -f '{{(index (index .HostConfig.PortBindings "80/tcp") 0).HostIp}}' "$NAME"
  assert_success
  assert_output "127.0.0.1"

  run docker inspect -f '{{(index (index .HostConfig.PortBindings "8080/tcp") 0).HostIp}}' "$NAME"
  assert_success
  assert_output "0.0.0.0"

  if ! wait_http "http://127.0.0.1:${P1}/" 10; then
    flunk "curl to forwarded port ${P1} never succeeded"
  fi
}

@test "integration: list shows the network and address each helper dials" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-list-$$"
  IP=$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' "$TARGET")

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success

  run "$DOCKER_PORT_FORWARD" port-forward list --name "$NAME"
  assert_success
  assert_output_contains "name=$NAME"
  assert_output_contains "network=bridge"
  assert_output_contains "address=$IP"
  refute_output_contains "stale="
}

# connect_target_to_network creates a network for this test and attaches the
# target to it. Extra arguments are passed to `docker network create`.
connect_target_to_network() {
  local network="$1"
  shift
  docker network create --label "${INTEGRATION_LABEL}=true" "$@" "$network" >/dev/null
  docker network connect "$network" "$TARGET"
}

@test "integration: an internal network the target is on is skipped" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-internal-$$"
  # sorts before every other network, so it would be picked were internal
  # networks not skipped
  connect_target_to_network "a-dpf-bats-internal-$$" --internal

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success

  run "$DOCKER_PORT_FORWARD" port-forward list --name "$NAME"
  assert_success
  assert_output_contains "network=bridge"

  run docker port "$NAME"
  assert_success
  assert_output_contains ":${PORT}"

  if ! wait_http "http://127.0.0.1:${PORT}/" 10; then
    flunk "curl to forwarded port ${PORT} never succeeded"
  fi
}

@test "integration: --network joins the named network" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-network-$$"
  connect_target_to_network "a-dpf-bats-network-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --name "$NAME" \
    --network bridge \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success

  run "$DOCKER_PORT_FORWARD" port-forward list --name "$NAME"
  assert_success
  assert_output_contains "network=bridge"

  if ! wait_http "http://127.0.0.1:${PORT}/" 10; then
    flunk "curl to forwarded port ${PORT} never succeeded"
  fi
}

@test "integration: --network refuses an internal network" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-network-internal-$$"
  connect_target_to_network "dpf-bats-network-internal-$$" --internal

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --name "$NAME" \
    --network "dpf-bats-network-internal-$$" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_failure
  assert_output_contains "is internal"

  run docker container inspect "$NAME"
  assert_failure
}

@test "integration: bridge IP drift is reported and fixed by re-running the forward" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-drift-$$"
  OLD_IP=$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' "$TARGET")

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success

  # Stop the target, take its IP with another container, and start it again.
  docker stop -t 1 "$TARGET" >/dev/null
  docker run -d --label "${INTEGRATION_LABEL}=true" nginx:alpine >/dev/null
  docker start "$TARGET" >/dev/null
  NEW_IP=$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' "$TARGET")
  if [ "$OLD_IP" = "$NEW_IP" ]; then
    skip "target kept IP $OLD_IP after restart"
  fi

  run "$DOCKER_PORT_FORWARD" port-forward list --stale
  assert_success
  assert_output_contains "name=$NAME"
  assert_output_contains "target IP changed from $OLD_IP to $NEW_IP"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:80"
  assert_success
  assert_output_contains "Replacing stale helper \"$NAME\""

  run docker inspect -f '{{index .Config.Labels "com.dokku.port-forward.target-address"}}' "$NAME"
  assert_success
  assert_output "$NEW_IP"

  if ! wait_http "http://127.0.0.1:${PORT}/" 10; then
    flunk "curl to forwarded port ${PORT} never succeeded after replacement"
  fi
}

@test "integration: extra labels are applied to the helper container" {
  require_docker
  start_nginx_target
  PORT=$(free_port)
  NAME="dpf-bats-labels-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    --label team=backend \
    --label env=dev \
    "container/$TARGET" "$PORT:80"
  assert_success

  run docker inspect --format '{{index .Config.Labels "team"}}' "$NAME"
  assert_success
  assert_output "backend"

  run docker inspect --format '{{index .Config.Labels "env"}}' "$NAME"
  assert_success
  assert_output "dev"

  run docker inspect --format '{{index .Config.Labels "com.dokku.port-forward"}}' "$NAME"
  assert_success
  assert_output "true"
}

@test "integration: invalid --label format is rejected before any helper is created" {
  require_docker
  start_nginx_target
  PORT=$(free_port)

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach --label nokey \
    "container/$TARGET" "$PORT:80"
  assert_failure
  assert_output_contains "invalid --label value"

  # No helper should have been created.
  run helpers_for_target
  assert_output "0"
}

@test "integration: multiple ports forwarded through one helper" {
  require_docker
  start_nginx_target
  P1=$(free_port)
  P2=$(free_port)
  NAME="dpf-bats-multi-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$P1:80" "$P2:80"
  assert_success

  # One helper, two reachable bindings.
  run helpers_for_target running
  assert_output "1"

  if ! wait_http "http://127.0.0.1:${P1}/" 10; then flunk "first port not reachable"; fi
  if ! wait_http "http://127.0.0.1:${P2}/" 10; then flunk "second port not reachable"; fi
}

@test "integration: auto-detect ports forwards every non-loopback listener" {
  require_docker
  # Use redis:alpine so the probed port (6379) is unprivileged on the host.
  start_redis_target
  NAME="dpf-bats-auto-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET"
  assert_success
  assert_output_contains "Detected listening ports: 6379"
  assert_output_contains "Forwarding"

  # The helper publishes 6379 on the host with its local port equal to the
  # detected remote port.
  run docker inspect --format '{{(index (index .NetworkSettings.Ports "6379/tcp") 0).HostPort}}' "$NAME"
  assert_success
  assert_output "6379"

  # Basic TCP connectivity via redis PING.
  run bash -c 'printf "PING\r\n" | python3 -c "
import socket,sys
s=socket.create_connection((\"127.0.0.1\", 6379), 5)
s.sendall(sys.stdin.buffer.read())
print(s.recv(100).decode().strip())
s.close()"'
  assert_success
  assert_output_contains "PONG"
}

@test "integration: preflight rejects in-use host port and creates no helper" {
  require_docker
  start_nginx_target

  # Occupy a host port from the test runner itself so preflight's net.Listen
  # observes EADDRINUSE. Using Docker port-publishing would be unreliable on
  # Docker Desktop where host-port binding is proxied through a VM.
  BUSY_PORT=$(free_port)
  local blocker_log="/tmp/dpf-blocker-$$.out"

  # Fully detach the python blocker so bats doesn't wait on its file
  # descriptors (redirect stdio, background, disown).
  nohup python3 -c "
import socket, sys, time
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(('127.0.0.1', ${BUSY_PORT}))
s.listen(1)
print('ready'); sys.stdout.flush()
while True: time.sleep(1)
" </dev/null >"$blocker_log" 2>&1 &
  BLOCKER_PID=$!
  disown "$BLOCKER_PID" 2>/dev/null || true

  # Wait for the blocker to report ready (or time out).
  local i
  for i in $(seq 1 20); do
    grep -q '^ready$' "$blocker_log" 2>/dev/null && break
    sleep 0.1
  done

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$BUSY_PORT:80"

  # Stop the blocker and clean up its log regardless of the assertions below.
  kill "$BLOCKER_PID" 2>/dev/null || true
  rm -f "$blocker_log"

  assert_failure
  assert_output_contains "not available"

  run helpers_for_target
  assert_output "0"
}

@test "integration: overlapping request reuses existing helper and exits 0" {
  require_docker
  start_nginx_target
  PA=$(free_port)
  PB=$(free_port)
  NAME="dpf-bats-idem-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PA:80"
  assert_success

  # Overlap on (PA, 80) plus a new pair (PB, 8080) — should no-op and exit 0.
  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PA:80" "$PB:8080"
  assert_success
  assert_output_contains "no action taken"
  assert_output_contains "$NAME"

  run helpers_for_target running
  assert_output "1"
}

@test "integration: cleanup --name removes only the named helper" {
  require_docker
  start_nginx_target
  P1=$(free_port)
  P2=$(free_port)
  KEEP="dpf-bats-keep-$$"
  DROP="dpf-bats-drop-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach --name "$KEEP" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$P1:80"
  assert_success

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach --name "$DROP" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$P2:80"
  assert_success

  run "$DOCKER_PORT_FORWARD" port-forward cleanup --name "$DROP"
  assert_success
  assert_output_contains "Removed 1 of 1"

  run docker inspect "$DROP"
  assert_failure

  run docker inspect --format '{{.State.Running}}' "$KEEP"
  assert_success
  assert_output "true"
}

@test "integration: cleanup --target scopes removal to one target container" {
  require_docker
  start_nginx_target
  P1=$(free_port)
  NAME="dpf-bats-target-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$P1:80"
  assert_success

  run "$DOCKER_PORT_FORWARD" port-forward cleanup --target "$TARGET"
  assert_success
  assert_output_contains "Removed 1 of 1"

  run docker inspect "$NAME"
  assert_failure
}

@test "integration: cleanup --dry-run lists helpers without removing them" {
  require_docker
  start_nginx_target
  P1=$(free_port)
  NAME="dpf-bats-dryrun-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$P1:80"
  assert_success

  run "$DOCKER_PORT_FORWARD" port-forward cleanup --dry-run --target "$TARGET"
  assert_success
  assert_output_contains "would remove 1"
  assert_output_contains "$NAME"

  run docker inspect --format '{{.State.Running}}' "$NAME"
  assert_success
  assert_output "true"
}

@test "integration: cleanup --name rejects non-port-forward containers" {
  require_docker
  start_nginx_target

  run "$DOCKER_PORT_FORWARD" port-forward cleanup --name "$TARGET"
  assert_failure
  assert_output_contains "is not a port-forward helper"
}

# ---------------------------------------------------------------------------
# UDP support
# ---------------------------------------------------------------------------

# start_udp_echo_target starts a UDP echo server on port 9999 (using
# alpine/socat as both image and implementation) and exports $TARGET.
start_udp_echo_target() {
  export TARGET="bats-udp-${BATS_TEST_NUMBER}-$$"
  docker rm -f "$TARGET" >/dev/null 2>&1 || true
  docker run -d --name "$TARGET" --label "${INTEGRATION_LABEL}=true" \
    alpine/socat -T 3600 UDP-RECVFROM:9999,fork,reuseaddr SYSTEM:cat >/dev/null
}

@test "integration: UDP datagram round-trips through a detached forward" {
  require_docker
  start_udp_echo_target
  PORT=$(free_port)
  NAME="dpf-bats-udp-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:9999/udp"
  assert_success
  assert_output_contains "9999/udp"

  # Helper publishes the UDP port (not TCP).
  run docker inspect --format '{{json .HostConfig.PortBindings}}' "$NAME"
  assert_success
  assert_output_contains "9999/udp"

  # Round-trip a datagram through the forward.
  run bash -c 'python3 -c "
import socket, sys, time
port = int(sys.argv[1])
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(1.0)
payload = b\"dpf-bats-udp\"
deadline = time.time() + 15
while time.time() < deadline:
    s.sendto(payload, (\"127.0.0.1\", port))
    try:
        data, _ = s.recvfrom(4096)
        if data == payload:
            print(\"ok\")
            sys.exit(0)
    except socket.timeout:
        continue
print(\"no reply\", file=sys.stderr)
sys.exit(1)
" '"$PORT"
  assert_success
  assert_output "ok"
}

@test "integration: --udp-timeout is stored in the helper's socat command" {
  require_docker
  start_udp_echo_target
  PORT=$(free_port)
  NAME="dpf-bats-udp-timeout-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach --name "$NAME" \
    --udp-timeout 123s \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PORT:9999/udp"
  assert_success

  # The helper's Cmd should include the custom -T 123 argument for UDP.
  run docker inspect --format '{{index .Config.Cmd 0}}' "$NAME"
  assert_success
  assert_output_contains "-T 123"
  assert_output_contains "UDP-LISTEN:9999"
}

@test "integration: mixed TCP and UDP in one command publishes both protocols" {
  require_docker
  # Target serves HTTP on 80 AND a UDP echo on 9999 via a shell-supervised
  # pair of processes.
  export TARGET="bats-mixed-${BATS_TEST_NUMBER}-$$"
  docker rm -f "$TARGET" >/dev/null 2>&1 || true
  docker run -d --name "$TARGET" --label "${INTEGRATION_LABEL}=true" --entrypoint sh \
    alpine/socat -c \
    "apk add --quiet nginx >/dev/null 2>&1 || true; nginx -g 'daemon off;' & socat -T 3600 UDP-RECVFROM:9999,fork,reuseaddr SYSTEM:cat & wait" >/dev/null

  # Give nginx a moment to boot.
  sleep 1

  PTCP=$(free_port)
  PUDP=$(free_port)
  NAME="dpf-bats-mixed-$$"

  run "$DOCKER_PORT_FORWARD" port-forward \
    --detach --name "$NAME" \
    --label "${INTEGRATION_LABEL}=true" \
    "container/$TARGET" "$PTCP:80" "$PUDP:9999/udp"
  assert_success

  run docker inspect --format '{{json .HostConfig.PortBindings}}' "$NAME"
  assert_success
  assert_output_contains "80/tcp"
  assert_output_contains "9999/udp"
}
