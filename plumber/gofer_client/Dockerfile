ARG ELIXIR_VERSION=1.20.5
ARG OTP_VERSION=28.5.0.11
ARG UBUNTU_VERSION=noble-20261214

ARG BUILDER_IMAGE="hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-ubuntu-${UBUNTU_VERSION}"
ARG RUNNER_IMAGE="ubuntu:${UBUNTU_VERSION}"

FROM ${BUILDER_IMAGE} AS base

ARG BUILD_ENV=prod
ENV MIX_ENV=$BUILD_ENV

ARG APP_NAME
ENV APP_NAME=${APP_NAME}

RUN echo "Build of $APP_NAME for $MIX_ENV environment started"

# install build dependencies
RUN apt-get update -y && apt-get install --no-install-recommends -y build-essential git curl ca-certificates gnupg openssh-client \
    && apt-get clean && rm -f /var/lib/apt/lists/*_*

WORKDIR /app

# install hex + rebar
RUN mix local.hex --force --if-missing && \
    mix local.rebar --force --if-missing

# install mix dependencies
COPY gofer_client/mix.exs gofer_client/mix.lock ./
COPY proto/mix.exs proto/mix.lock ../proto/
RUN mix deps.get --only $MIX_ENV
RUN mkdir config

# copy compile-time config files before we compile dependencies
# to ensure any relevant config change will trigger the dependencies
# to be re-compiled.
COPY gofer_client/config/config.exs gofer_client/config/${MIX_ENV}.exs config/
COPY proto/config/config.exs ../proto/config/
RUN mix deps.compile
# copy the rest of the config files
COPY gofer_client/config/ config/

# Compile the release
COPY gofer_client/lib lib
COPY proto/lib ../proto/lib

FROM base AS dev

COPY gofer_client/.formatter.exs .formatter.exs
COPY gofer_client/.credo.exs .credo.exs
COPY gofer_client/test test

RUN mix compile

CMD [ "/bin/bash",  "-c \"while sleep 1000; do :; done\"" ]
