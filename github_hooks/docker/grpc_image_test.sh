#!/usr/bin/env bash
# Checks which docker commands the Makefile runs for the grpc image.
# docker is replaced by a stub, so nothing is built, pulled or pushed.
set -uo pipefail

cd "$(dirname "$0")/.."

STUB=$(mktemp -d) || exit 1
FAILED=0

cat > "$STUB/docker" <<'STUB'
#!/usr/bin/env bash
echo "docker $*" >> "$DOCKER_LOG"
case "$*" in
  "pull "*/grpc:*)
    [ "$GRPC_PULL" = hit ] && exit 0
    [ "$GRPC_PULL" = late ] && [ "$(grep -c '^docker pull .*/grpc:' "$DOCKER_LOG")" -gt 1 ] && exit 0
    exit 1 ;;
  "push "*/grpc:*) exit "${GRPC_PUSH_EXIT:-0}" ;;
  *" --output "*) mkdir -p "$GRPC_BUNDLE_DIR/app/vendor/bundle/ruby/4.0.0" ;;
esac
STUB
chmod +x "$STUB/docker"

run() {
  : > "$STUB/log"
  env -u NO_BUILD_CACHE PATH="$STUB:$PATH" DOCKER_LOG="$STUB/log" RAILS_ENV=production \
    REGISTRY_HOST=registry.test GRPC_BUNDLE_DIR="$STUB/bundle" "$@" > "$STUB/out" 2>&1
  STATUS=$?
}

check() {
  local name=$1; shift
  if "$@"; then echo "ok   $name"; else echo "FAIL $name"; sed 's/^/     /' "$STUB/log"; FAILED=1; fi
}

succeeded() { [ "$STATUS" -eq 0 ]; }
ran() { grep -qE -- "$1" "$STUB/log"; }
not_ran() { ! ran "$1"; }
printed() { grep -qE -- "$1" "$STUB/out"; }

run CI=true GRPC_PULL=hit make build
check "published image: build succeeds" succeeded
check "published image: used by the build" ran '--target runner .*GRPC_GEM=registry.test/github_hooks/grpc:'
check "published image: not compiled again" not_ran '--target grpc-bundle '
check "published image: not pushed again" not_ran '^docker push '

run CI=true GRPC_PULL=miss make build
check "missing image: compiled" ran '--target grpc-bundle '
check "missing image: pushed" ran '^docker push registry.test/github_hooks/grpc:'

run CI=true GRPC_PULL=late make build
check "published while compiling: tag not overwritten" not_ran '^docker push '

run CI=true GRPC_PULL=miss GRPC_PUSH_EXIT=1 make build
check "push fails: build still succeeds" succeeded
check "push fails: warning printed" printed 'WARNING: could not push'

for registry in REGISTRY_HOST=ghcr.io/semaphoreio REGISTRY_HOST=; do
  run CI=true GRPC_PULL=hit "$registry" make build NO_BUILD_CACHE=true
  check "uncached build ($registry): succeeds" succeeded
  check "uncached build ($registry): no grpc image" not_ran 'grpc:|GRPC_GEM'
done

run CI= GRPC_PULL=hit make build
check "local build: no grpc image" not_ran 'grpc:|GRPC_GEM'

run CI=true GRPC_PULL=hit make check.ruby.deps
check "dependency check: compiled gem mounted" ran '^docker run .*-v [^ ]*/ruby/4.0.0:/usr/local/bundle '

run CI=true GRPC_PULL=hit make build
check "tag names the architecture" ran "grpc:[0-9a-f]{12}-$(uname -m)"

exit "$FAILED"
