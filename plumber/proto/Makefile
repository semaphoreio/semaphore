.PHONY: console test

USER=dev
HOME_DIR=/home/dev
WORKDIR=$(HOME_DIR)/proto
RELATIVE_PB_OUTPUT_DIR=lib/internal_api
INTERACTIVE_SESSION=\
          -v $$PWD/home_dir:$(HOME_DIR) \
          -v $$PWD/..:$(WORKDIR) \
          -e HOME=$(HOME_DIR) \
          -e MIX_ENV=test \
          --workdir=$(WORKDIR)/proto \
          -it elixir:1.20-alpine \

INTERNAL_API_BRANCH?=master
TMP_INTERNAL_REPO_DIR?=/tmp/internal_api
# Set INTERNAL_API_LOCAL_PATH to regenerate the stubs from a local internal_api
# checkout instead of cloning the repository, e.g.:
#   make pb.gen INTERNAL_API_LOCAL_PATH=/path/to/internal_api
INTERNAL_API_LOCAL_PATH ?=
INTERNAL_API_SOURCE_DIR=$(if $(INTERNAL_API_LOCAL_PATH),$(INTERNAL_API_LOCAL_PATH),$(TMP_INTERNAL_REPO_DIR))
RELATIVE_INTERNAL_PB_OUTPUT_DIR=lib/internal_api
RT_PROTOC_IMG_VSN=1.18.4-otp-27-3.20.3-0.17.1

pb.clone:
ifeq ($(INTERNAL_API_LOCAL_PATH),)
	rm -rf $(TMP_INTERNAL_REPO_DIR)
	git clone git@github.com:renderedtext/internal_api.git $(TMP_INTERNAL_REPO_DIR) && (cd $(TMP_INTERNAL_REPO_DIR) && git checkout $(INTERNAL_API_BRANCH) && cd -)
endif

pb.gen: pb.clone
ifeq ($(shell whoami), vagrant)
	sudo rm -rf $(RELATIVE_INTERNAL_PB_OUTPUT_DIR) && mkdir -p $(RELATIVE_INTERNAL_PB_OUTPUT_DIR)
else
	rm -rf $(RELATIVE_INTERNAL_PB_OUTPUT_DIR) && mkdir -p $(RELATIVE_INTERNAL_PB_OUTPUT_DIR)
endif
	docker run --rm -v $(PWD):/home/protoc/code -v $(INTERNAL_API_SOURCE_DIR):/home/protoc/source renderedtext/protoc:$(RT_PROTOC_IMG_VSN) sh -c /home/protoc/code/scripts/internal_protos.sh
ifeq ($(INTERNAL_API_LOCAL_PATH),)
	rm -rf $(TMP_INTERNAL_REPO_DIR)
endif

console:
	docker run $(INTERACTIVE_SESSION) /bin/ash

test:
	docker run --user=$(USER) $(INTERACTIVE_SESSION) \
          mix do local.hex --force, local.rebar --force, deps.get, test
