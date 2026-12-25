export APP_ENV?=dev

include ../Makefile

BUILD_ENV=$(RAILS_ENV)
ifeq ($(BUILD_ENV),)
	BUILD_ENV=$(APP_ENV)
endif

DOCKER_BUILD_TARGET=runner
ifneq ($(BUILD_ENV),production)
	DOCKER_BUILD_TARGET=dev
endif

APP_NAME=github_hooks

# Keep the scan image on the app's Ruby line: the scan reuses the compiled grpc gem.
SECURITY_TOOLBOX_RUBY_IMAGE=registry.semaphoreci.com/ruby:4.0

# On CI the compiled grpc gem is pulled from its own image instead of being
# recompiled. The tag hashes the Dockerfile stages and the Gemfile that build it.
GRPC_IMAGE_TAG=$(shell sed '/^FROM $${GRPC_GEM} AS grpc$$/,$$d' Dockerfile | cat - docker/grpc.Gemfile | git hash-object --stdin | cut -c 1-12)-$(shell uname -m)
GRPC_IMAGE=$(REGISTRY_HOST)/$(APP_NAME)/grpc:$(GRPC_IMAGE_TAG)
GRPC_BUNDLE_DIR?=/tmp/github-hooks-grpc-bundle

# NO_BUILD_CACHE marks production and release builds: they compile grpc from
# source and must never take a prebuilt binary from a registry.
ifneq ($(CI),)
ifneq ($(NO_BUILD_CACHE),true)
DOCKER_BUILD_OPTS=--build-arg GRPC_GEM=$(GRPC_IMAGE)
build: grpc.image
endif
endif

.PHONY: grpc.image
grpc.image:
	docker pull $(GRPC_IMAGE) || $(MAKE) grpc.image.build

# Pull again before pushing: if a parallel job published the tag first, use its image.
.PHONY: grpc.image.build
grpc.image.build:
	docker build -f Dockerfile --target grpc-bundle --progress $(DOCKER_BUILD_PROGRESS) --build-arg APP_NAME=$(APP_NAME) -t $(GRPC_IMAGE) $(DOCKER_BUILD_PATH)
	docker pull $(GRPC_IMAGE) || docker push $(GRPC_IMAGE) || echo "WARNING: could not push $(GRPC_IMAGE), later jobs will compile grpc again"

.PHONY: test.grpc.image
test.grpc.image:
	./docker/grpc_image_test.sh

POSTGRES_DB_NAME="front"
POSTGRES_DB_USER?="postgres"
POSTGRES_DB_PASSWORD?="the-cake-is-a-lie"
POSTGRES_DB_HOST?="0.0.0.0"
POSTGRES_DB_POOL_SIZE?=1
ENCRYPTOR_URL="localhost:50052"
AMQP_URL?="amqp://0.0.0.0:5672"
REDIS_SIDEKIQ_URL?="redis://0.0.0.0:6379"
REDIS_JOB_LOGS_URL?="redis://0.0.0.0:6379"
INTERNAL_API_URL_RBAC?="localhost:50051"
INTERNAL_API_URL_PLUMBER?="localhost:50051"
INTERNAL_API_URL_REPOSITORY?="localhost:50051"
INTERNAL_API_URL_HOOKS?="localhost:50051"
INTERNAL_API_URL_USER?="localhost:50051"
INTERNAL_API_URL_FEATURE?="localhost:50051"
BASE_DOMAIN?="semaphore.test"
LOG_LEVEL?=info

CONTAINER_ENV_VARS= \
  -e POSTGRES_DB_NAME=$(POSTGRES_DB_NAME) \
  -e POSTGRES_DB_USER=$(POSTGRES_DB_USER) \
  -e POSTGRES_DB_PASSWORD=$(POSTGRES_DB_PASSWORD) \
  -e POSTGRES_DB_HOST=$(POSTGRES_DB_HOST) \
  -e POSTGRES_DB_POOL_SIZE=$(POSTGRES_DB_POOL_SIZE) \
  -e AMQP_URL=$(AMQP_URL) \
  -e ENCRYPTOR_URL=$(ENCRYPTOR_URL) \
  -e REDIS_SIDEKIQ_URL=$(REDIS_SIDEKIQ_URL) \
  -e REDIS_JOB_LOGS_URL=$(REDIS_JOB_LOGS_URL) \
  -e RAILS_ENV=$(RAILS_ENV) \
  -e LOG_LEVEL=$(LOG_LEVEL) \
  -e INTERNAL_API_URL_RBAC=$(INTERNAL_API_URL_RBAC) \
  -e INTERNAL_API_URL_PLUMBER=$(INTERNAL_API_URL_PLUMBER) \
  -e INTERNAL_API_URL_REPOSITORY=$(INTERNAL_API_URL_REPOSITORY) \
  -e INTERNAL_API_URL_HOOKS=$(INTERNAL_API_URL_HOOKS) \
  -e INTERNAL_API_URL_USER=$(INTERNAL_API_URL_USER) \
  -e INTERNAL_API_URL_FEATURE=$(INTERNAL_API_URL_FEATURE) \
  -e BASE_DOMAIN=$(BASE_DOMAIN) \
  -e CI=$(CI)

test.ruby.setup: export RAILS_ENV=test
test.ruby.setup:
ifeq ($(CI),)
	docker compose $(DOCKER_COMPOSE_OPTS) run --rm app bundle exec rake db:create db:migrate
	docker compose run --rm app bundle exec rspec $(FILE) $(FLAGS)
else
	$(MAKE) encryptor.run
	sem-service start postgres 9.6 --db=$(POSTGRES_DB_NAME) --user=$(POSTGRES_DB_USER) --password=$(POSTGRES_DB_PASSWORD)
	sem-service start rabbitmq 3.8
	sem-service start redis 7.0
	docker run --network host -v $(PWD)/out:/app/out $(CONTAINER_ENV_VARS) $(IMAGE):$(IMAGE_TAG) bundle exec rake db:create db:migrate
endif

test.ruby: export RAILS_ENV=test
test.ruby:
ifeq ($(CI),)
# Localy we use database supplied by docker-compose
	docker compose $(DOCKER_COMPOSE_OPTS) build --build-arg BUILDKIT_INLINE_CACHE=$(BUILDKIT_INLINE_CACHE) --build-arg BUILD_ENV=$(RAILS_ENV) app
	$(MAKE) test.ruby.setup
	docker compose $(DOCKER_COMPOSE_OPTS) run --rm app bundle exec rspec $(FILE) $(FLAGS)
else
	$(MAKE) test.ruby.setup
	docker run --network host -v $(PWD)/out:/app/out $(CONTAINER_ENV_VARS) $(IMAGE):$(IMAGE_TAG) bundle exec rspec $(TEST_FILE) $(TEST_FLAGS)
endif

format.ruby: build
ifeq ($(CI),)
# Localy we use database supplied by docker-compose
	docker-compose build app
	docker-compose run --rm app bundle exec rubocop --format progress --format offenses
else
# On CI we're relying on database supplied by sem-service
	docker run --rm $(VOLUME_BIND) $(CONTAINER_ENV_VARS) $(IMAGE):$(IMAGE_TAG) bundle exec rubocop --format progress --format offenses --format junit --out out/test-reports.xml
endif

check.ruby.code:
	$(MAKE) check.code LANGUAGE=ruby

ifeq ($(CI),)
check.ruby.deps:
	$(MAKE) check.deps LANGUAGE=ruby CHECK_DEPS_OPTS="-w app,rt-watchman,grpc"
else
# The license check installs the whole bundle, so give it the compiled grpc gem.
check.ruby.deps: grpc.image
	docker build -f Dockerfile --target grpc --build-arg GRPC_GEM=$(GRPC_IMAGE) --output $(GRPC_BUNDLE_DIR) $(DOCKER_BUILD_PATH)
	$(MAKE) check.deps LANGUAGE=ruby CHECK_DEPS_OPTS="-w app,rt-watchman,grpc" \
		CHECK_DEPS_DOCKER_OPTS="-v $$(ls -d $(GRPC_BUNDLE_DIR)/app/vendor/bundle/ruby/*):/usr/local/bundle"
endif

pb.gen:
	bash ./protobuffer/regenerate.sh
