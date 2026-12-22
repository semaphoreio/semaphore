export MIX_ENV?=dev

include ../Makefile

APP_NAME=$(shell grep 'app:' mix.exs | cut -d ':' -f3 | cut -d ',' -f1)
RT_PROTOC_IMG_VSN=1.18.4-otp-27-3.20.3-0.17.1

#
# Environment variables required for app to run.
#

IN_DOCKER?="true"

CONTAINER_ENV_VARS= \
	-e IN_DOCKER=$(IN_DOCKER) \
	-e CI=$(CI) \
	-e MIX_ENV=$(MIX_ENV) \

test.ex.setup: export MIX_ENV=test
test.ex.setup: build

pb.gen: pb.clone
ifeq ($(shell whoami), vagrant)
	sudo rm -rf $(RELATIVE_INTERNAL_PB_OUTPUT_DIR) && mkdir -p $(RELATIVE_INTERNAL_PB_OUTPUT_DIR)
else
	rm -rf $(RELATIVE_INTERNAL_PB_OUTPUT_DIR) && mkdir -p $(RELATIVE_INTERNAL_PB_OUTPUT_DIR)
endif
	docker run --rm -v $(PWD):/home/protoc/code -v $(TMP_INTERNAL_REPO_DIR):/home/protoc/source renderedtext/protoc:$(RT_PROTOC_IMG_VSN) sh /home/protoc/code/scripts/internal_protos.sh
	rm -rf $(TMP_INTERNAL_REPO_DIR)
