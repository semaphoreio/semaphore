# mcp_server

The `mcp_server` service is a Model Context Protocol (MCP) server implemented with [github.com/mark3labs/mcp-go](https://github.com/mark3labs/mcp-go). It exposes Semaphore workflow, pipeline, and job data to MCP-compatible clients.

## Configuration:

### Claude Code:

In terminal export the env var called MY_MCP_TOKEN with the value of the API token that should be used to connect to Semaphore MCP server. run the following command:

claude mcp add semaphore https://mcp.semaphoreci.com/mcp \
  --scope user --transport http \
  --header "Authorization: Bearer $MY_MCP_TOKEN"

Example prompt: "Help me figure out why have my test failed on Semaphore"

### Codex:

Open your ~/.codex/config.toml (if you’re using the CLI) or via the Codex IDE Extension in VS Code (Gear icon → MCP settings → Open config.toml)

[mcp_servers.semaphore]
url = "https://mcp.semaphoreci.com/mcp"
bearer_token_env_var = "MY_MCP_TOKEN"
startup_timeout_sec = 30
tool_timeout_sec = 300

In terminal export the env var called MY_MCP_TOKEN with the value of the API token that should be used to connect to Semaphore MCP server.

You can then use Semaphore MCP in codex CLI by starting it in that same terminal session, or in VS Code codex extension by starting the VS Code from that terminal session with `code <path-to-working-directory>` command.

_Note_: Due to current limitations of Codex extension for VS Code, if you start VS Code in any other way except from the terminal session where MY_MCP_TOKEN env var has correct value, the Semaphore MCP server will not work.

## Contributor Guide

Refer to [`AGENTS.md`](AGENTS.md) for repository guidelines, project structure, and development workflows.

## Additional docs

- [`MCP OAuth Guide`](OAUTH_FLOW.md) - architecture, sequence flow, endpoint access model, security, and rollout checklist.

## Exposed tools

| Tool | Description |
| ---- | ----------- |
| `echo` | Returns the provided `message` verbatim (handy for smoke tests). |
| `organizations_list` | Lists organizations that the user can access. |
| `projects_list` | List projects that belong to a specific organization. |
| `projects_search` | Search projects inside an organization by project name, repository URL, or description. |
| `workflows_search` | Search recent workflows for a project (most recent first). |
| `pipelines_list` | List pipelines associated with a workflow (most recent first). |
| `pipeline_jobs` | List jobs belonging to a specific pipeline. |
| `jobs_describe` | Describes a job, surfacing agent details and lifecycle timestamps. |
| `jobs_logs` | Fetches job logs. Hosted jobs stream loghub events; self-hosted jobs return a URL to fetch logs. |
| `artifact_job_logs` | Returns a signed URL for uploaded artifact job logs (`agent/job_logs.txt` or `.gz`) when artifact-backed job logs are enabled. |
| `tasks_list` | List scheduled tasks (periodics) for a project. |
| `tasks_describe` | Get detailed information about a scheduled task including recent trigger history. |
| `tasks_run` | Trigger a scheduled task to run immediately. |
| `artifacts_list` | Lists artifacts for project/workflow/job scopes with scope/permission checks and safe path handling. |
| `artifacts_signed_url` | Returns a signed URL for a single scoped artifact file path after validating scope ownership and permissions. |

## Requirements

- Go 1.25 (Docker build toolchain is pinned to `go1.25.7` in `Dockerfile`).
- SSH access to `renderedtext/internal_api` for protobuf generation.

## Generating protobuf stubs

The server consumes internal gRPC definitions. Generate (or refresh) the Go descriptors whenever the protos change:

```bash
cd mcp_server
make pb.gen INTERNAL_API_BRANCH=master
```

`make pb.gen` clones `renderedtext/internal_api` and emits Go code under `pkg/internal_api/`. The generated files are required for builds—remember to commit them after regeneration.

## Configuration

The server dials internal gRPC services based on environment variables. Deployment defaults come from the `INTERNAL_API_URL_*` ConfigMap entries; legacy `MCP_*` variables and historical endpoints remain as fallbacks.

| Purpose | Environment variables (first non-empty wins) |
| ------- | -------------------------------------------- |
| Workflow gRPC endpoint | `INTERNAL_API_URL_PLUMBER`, `MCP_WORKFLOW_GRPC_ENDPOINT`, `WF_GRPC_URL` |
| Pipeline gRPC endpoint | `INTERNAL_API_URL_PLUMBER`, `MCP_PIPELINE_GRPC_ENDPOINT`, `PPL_GRPC_URL` |
| Task gRPC endpoint | `INTERNAL_API_URL_TASK`, `MCP_TASK_GRPC_ENDPOINT` |
| Job gRPC endpoint | `INTERNAL_API_URL_JOB`, `MCP_JOB_GRPC_ENDPOINT`, `JOBS_API_URL` |
| Artifacthub gRPC endpoint | `INTERNAL_API_URL_ARTIFACTHUB`, `MCP_ARTIFACTHUB_GRPC_ENDPOINT` |
| Loghub gRPC endpoint (hosted logs) | `INTERNAL_API_URL_LOGHUB`, `MCP_LOGHUB_GRPC_ENDPOINT`, `LOGHUB_API_URL` |
| Loghub2 gRPC endpoint (self-hosted logs) | `INTERNAL_API_URL_LOGHUB2`, `MCP_LOGHUB2_GRPC_ENDPOINT`, `LOGHUB2_API_URL` |
| RBAC gRPC endpoint | `INTERNAL_API_URL_RBAC`, `MCP_RBAC_GRPC_ENDPOINT` |
| Users gRPC endpoint | `INTERNAL_API_URL_USER`, `MCP_USER_GRPC_ENDPOINT` |
| Featurehub gRPC endpoint | `INTERNAL_API_URL_FEATURE`, `MCP_FEATURE_GRPC_ENDPOINT` |
| Scheduler gRPC endpoint | `INTERNAL_API_URL_SCHEDULER`, `MCP_SCHEDULER_GRPC_ENDPOINT` |
| AMQP endpoint for audit publishing | `AMQP_URL` |
| Audit event publishing toggle | `AUDIT_LOGGING` (default `true`) |
| Dial timeout | `MCP_GRPC_DIAL_TIMEOUT` (default `5s`) |
| Call timeout | `MCP_GRPC_CALL_TIMEOUT` (default `15s`) |
| Parallel self-hosted log downloads per pod | `MCP_LOG_DOWNLOADS_PER_POD` (default `4`) |
| Parallel self-hosted log downloads per user, in each pod | `MCP_LOG_DOWNLOADS_PER_USER` (default `2`) |

Hosted jobs require `loghub` to be reachable. Self-hosted jobs require `loghub2`. Missing endpoints yield structured MCP errors from the relevant tools.

## Running locally

```bash
cd mcp_server
make pb.gen           # only needed after proto updates
go run ./cmd/mcp_server -http :3001
# or: make dev.run     # launches with stubbed responses on :3001
```

The server advertises itself as `semaphore-echo` and serves the MCP Streamable HTTP transport on `:3001`. Health probes remain on `GET /readyz` and `GET /healthz`. Use `-version` to print the binary version, `-name` to override the advertised implementation identifier, or `-http` to change the listening address.

### Development stubs

When you just want to exercise the MCP tools without wiring real services, export `MCP_USE_STUBS=true` before starting the server. The process will skip gRPC dialing and respond with deterministic in-memory data for workflows, pipelines, jobs, and logs.

```bash
export MCP_USE_STUBS=true
go run ./cmd/mcp_server
# or: make dev.run
```

Disable the variable (or set it to anything other than `true`) to talk to real internal APIs again.

> Tip: when [`air`](https://github.com/cosmtrek/air) is installed, `make dev.run` automatically enables hot reloading using `.air.dev.toml`; otherwise it falls back to `go run`.

## Docker

Build the container image:

```bash
cd mcp_server
docker build -t semaphore-mcp-server .
```

Run it locally (listening on port 3001):

```bash
docker run --rm -p 3001:3001 \
  -e INTERNAL_API_URL_PLUMBER=ppl:50053 \
  -e INTERNAL_API_URL_TASK=zebra-task-api:50051 \
  -e INTERNAL_API_URL_JOB=semaphore-job-api:50051 \
  -e INTERNAL_API_URL_LOGHUB=loghub:50051 \
  -e INTERNAL_API_URL_LOGHUB2=loghub2-internal-api:50051 \
  semaphore-mcp-server
```

## Docker Compose (with RabbitMQ)

Use the local compose stack when you want real AMQP audit publishing during tests.

```bash
cd mcp_server
docker compose up -d rabbitmq app
docker compose exec app sh -lc "/usr/local/go/bin/go test -tags=integration ./pkg/tools/artifacts -run TestArtifactsSignedURLPublishesAuditEventToRabbitMQ -v"
docker compose down -v
```
