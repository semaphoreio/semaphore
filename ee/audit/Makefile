export MIX_ENV?=dev

include ../../Makefile

DOCKER_BUILD_PATH=../..
OUT_VOLUME=$(PWD)/out:/app/audit/out
APP_NAME=$(shell grep 'app:' mix.exs | cut -d ':' -f3 | cut -d ',' -f1)
INTERNAL_API_BRANCH?=master
TMP_INTERNAL_REPO_DIR?=/tmp/internal_api
RELATIVE_INTERNAL_PB_OUTPUT_DIR=lib/internal_api
RT_PROTOC_IMG_VSN=1.18.4-otp-27-3.20.3-0.17.1

IN_DOCKER?="true"
LOG_LEVEL?=info
AMQP_URL?="amqp://0.0.0.0:5672"
POSTGRES_DB_NAME?="audit"
POSTGRES_DB_USER?="postgres"
POSTGRES_DB_PASSWORD?="the-cake-is-a-lie"
POSTGRES_DB_HOST?="0.0.0.0"
POSTGRES_DB_POOL_SIZE?="5"
START_CONSUMER="true"
START_GRPC_API="true"
START_STREAMER="true"
S3_HOST=localhost

CONTAINER_ENV_VARS= \
  -e AMQP_URL=$(AMQP_URL) \
  -e POSTGRES_DB_NAME=$(POSTGRES_DB_NAME) \
  -e POSTGRES_DB_USER=$(POSTGRES_DB_USER) \
  -e POSTGRES_DB_PASSWORD=$(POSTGRES_DB_PASSWORD) \
  -e POSTGRES_DB_HOST=$(POSTGRES_DB_HOST) \
  -e POSTGRES_DB_POOL_SIZE=$(POSTGRES_DB_POOL_SIZE) \
  -e START_CONSUMER=$(START_CONSUMER) \
  -e START_GRPC_API=$(START_GRPC_API) \
  -e START_STREAMER=$(START_STREAMER) \
  -e S3_HOST=$(S3_HOST) \
  -e CI=$(CI) \
  -e MIX_ENV=$(MIX_ENV) \
  -e LOG_LEVEL=$(LOG_LEVEL)

test.ex.setup: export MIX_ENV=test
test.ex.setup:
ifeq ($(CI),)
	docker compose $(DOCKER_COMPOSE_OPTS) run --rm app mix do ecto.create + ecto.migrate
else
	sem-service start postgres 9.6 --db=$(POSTGRES_DB_NAME) --user=$(POSTGRES_DB_USER) --password=$(POSTGRES_DB_PASSWORD)
	sem-service start rabbitmq 3.8
	docker run --network host -d -e RUSTFS_ADDRESS=:9090 -e RUSTFS_ACCESS_KEY=audit-key -e RUSTFS_SECRET_KEY=the-cake-is-a-lie-secret -e RUSTFS_CHECK_UPDATE=false -e RUSTFS_OBS_LOG_DIRECTORY="" -e RUSTFS_CONSOLE_ENABLE=false --entrypoint sh rustfs/rustfs:1.0.0 -c 'mkdir -p /tmp/s3-data/test-bucket && exec /entrypoint.sh /tmp/s3-data'
	docker run --network host -v $(PWD)/out:/app/out $(CONTAINER_ENV_VARS) $(IMAGE):$(IMAGE_TAG) mix do ecto.create + ecto.migrate
endif

pb.gen: pb.clone
ifeq ($(shell whoami), vagrant)
	sudo rm -rf $(RELATIVE_INTERNAL_PB_OUTPUT_DIR) && mkdir -p $(RELATIVE_INTERNAL_PB_OUTPUT_DIR)
else
	rm -rf $(RELATIVE_INTERNAL_PB_OUTPUT_DIR) && mkdir -p $(RELATIVE_INTERNAL_PB_OUTPUT_DIR)
endif
	docker run --rm -v $(PWD):/home/protoc/code -v $(TMP_INTERNAL_REPO_DIR):/home/protoc/source renderedtext/protoc:$(RT_PROTOC_IMG_VSN) sh /home/protoc/code/scripts/internal_protos.sh
	rm -rf $(TMP_INTERNAL_REPO_DIR)
