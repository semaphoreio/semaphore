export MIX_ENV?=dev

include ../../Makefile

DOCKER_BUILD_PATH=../..
OUT_VOLUME=$(PWD)/out:/app/api/out
APP_NAME=public_api
INTERNAL_API_BRANCH?=master
TMP_INTERNAL_REPO_DIR?=/tmp/internal_api
RELATIVE_INTERNAL_PB_OUTPUT_DIR=lib/internal_api
RT_PROTOC_IMG_VSN=1.18.4-otp-27-3.20.3-0.17.1

#
# Environment variables required for application to run
#

IN_DOCKER?="true"
LOG_LEVEL?=info
USER_API_URL?=127.0.0.1:50052
INTERNAL_API_URL_RBAC?=127.0.0.1:50052
REPO_PROXY_URL?=127.0.0.1:50052
GOFER_GRPC_URL?=127.0.0.1:50052
PERIODIC_SCHEDULER_URL?=127.0.0.1:50052
PPL_GRPC_URL?=127.0.0.1:50052
WF_GRPC_URL?=127.0.0.1:50052
SELF_HOSTED_HUB_URL?=127.0.0.1:50052
SECRETHUB_GRPC_URL?=127.0.0.1:50052
FEATURE_GRPC_URL?=127.0.0.1:50052
JOBS_API_URL?=127.0.0.1:50052
API_VERSION?=v2
AMQP_URL?="amqp://0.0.0.0:5672"
REDIS_HOST?="0.0.0.0"
CACHE_PORT?=6379
CACHE_POOL_SIZE?=5

CONTAINER_ENV_VARS= \
  -e IN_DOCKER=$(IN_DOCKER) \
  -e LOG_LEVEL=$(LOG_LEVEL) \
  -e MIX_ENV=$(MIX_ENV) \
  -e CI=$(CI) \
  -e USER_API_URL=$(USER_API_URL) \
  -e INTERNAL_API_URL_RBAC=$(INTERNAL_API_URL_RBAC) \
  -e REPO_PROXY_URL=$(REPO_PROXY_URL) \
  -e GOFER_GRPC_URL=$(GOFER_GRPC_URL) \
  -e PERIODIC_SCHEDULER_URL=$(PERIODIC_SCHEDULER_URL) \
  -e PPL_GRPC_URL=$(PPL_GRPC_URL) \
  -e WF_GRPC_URL=$(WF_GRPC_URL) \
  -e SELF_HOSTED_HUB_URL=$(SELF_HOSTED_HUB_URL) \
  -e SECRETHUB_GRPC_URL=$(SECRETHUB_GRPC_URL) \
  -e FEATURE_GRPC_URL=$(FEATURE_GRPC_URL) \
  -e JOBS_API_URL=$(JOBS_API_URL) \
  -e API_VERSION=$(API_VERSION) \
  -e AMQP_URL=$(AMQP_URL) \
  -e CACHE_HOST=$(CACHE_HOST) \
  -e CACHE_PORT=$(CACHE_PORT) \
  -e CACHE_POOL_SIZE=$(CACHE_POOL_SIZE)

test.ex.setup: export MIX_ENV=test
test.ex.setup:
ifneq ($(CI),)
	sem-service start rabbitmq 3.8
	sem-service start redis 5.0
endif

pb.clone:
	rm -rf $(TMP_INTERNAL_REPO_DIR)
	git clone git@github.com:renderedtext/internal_api.git $(TMP_INTERNAL_REPO_DIR) && (cd $(TMP_INTERNAL_REPO_DIR) && git checkout $(INTERNAL_API_BRANCH) && cd -)

pb.gen: pb.clone
ifeq ($(shell whoami), vagrant)
	sudo rm -rf $(RELATIVE_INTERNAL_PB_OUTPUT_DIR) && mkdir -p $(RELATIVE_INTERNAL_PB_OUTPUT_DIR)
else
	rm -rf $(RELATIVE_INTERNAL_PB_OUTPUT_DIR) && mkdir -p $(RELATIVE_INTERNAL_PB_OUTPUT_DIR)
endif
	docker run --rm -v $(PWD):/home/protoc/code -v $(TMP_INTERNAL_REPO_DIR):/home/protoc/source renderedtext/protoc:$(RT_PROTOC_IMG_VSN) sh /home/protoc/code/scripts/internal_protos.sh
	rm -rf $(TMP_INTERNAL_REPO_DIR)
