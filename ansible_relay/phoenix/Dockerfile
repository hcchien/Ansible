ARG ELIXIR_IMAGE=hexpm/elixir:1.19.5-erlang-28.5.0.2-debian-bookworm-20260610-slim
# Pin the runner to a dated Debian snapshot (matching the build image's
# 20260610 snapshot) instead of the floating `bookworm-slim` tag, so a rebuild
# is reproducible and never silently pulls a changed base image.
ARG RUNNER_IMAGE=debian:bookworm-20260610-slim

FROM ${ELIXIR_IMAGE} AS build

ENV MIX_ENV=prod

WORKDIR /app

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
      build-essential \
      ca-certificates \
      curl \
      git \
      pkg-config \
    && rm -rf /var/lib/apt/lists/*

# Debian's apt cargo (~1.63) cannot read Cargo.lock v4 (needs Cargo >= 1.78).
# Install current stable Rust via rustup for the Rustler NIF build.
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
    | sh -s -- -y --default-toolchain stable --profile minimal
ENV PATH="/root/.cargo/bin:${PATH}"

# Install pinned build tools over verified HTTPS using the system CA bundle.
# OTP 28 includes the certificate key-usage fix (erlang/otp e0ef3fb).
# Mix verifies the Hex archive against the SHA-512 published by builds.hex.pm.
RUN mix local.hex 2.8.0 --force
RUN curl -fsSL --retry 5 --retry-all-errors --retry-delay 2 --proto '=https' --proto-redir '=https' \
      https://github.com/erlang/rebar3/releases/download/3.28.1/rebar3 \
      -o /usr/local/bin/rebar3 \
    && echo 'e4946e0906c5116dc2fabf80ea4831adab69137b43c8aa1aed719d2e91093122  /usr/local/bin/rebar3' | sha256sum -c - \
    && chmod +x /usr/local/bin/rebar3 \
    && mix local.rebar rebar3 /usr/local/bin/rebar3 --force

COPY mix.exs mix.lock ./
COPY config ./config
COPY native ./native

RUN mix deps.get --only prod
RUN mix deps.compile

COPY lib ./lib
COPY priv ./priv

RUN mix compile
RUN mix release

FROM ${RUNNER_IMAGE}

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
      ca-certificates \
      libstdc++6 \
      libncurses6 \
      openssl \
    && rm -rf /var/lib/apt/lists/*

ENV LANG=C.UTF-8 \
    MIX_ENV=prod \
    PORT=8080

WORKDIR /app

RUN addgroup --system app \
    && adduser --system --ingroup app --home /app app

COPY --from=build --chown=app:app /app/_build/prod/rel/ansible_relay ./

USER app

EXPOSE 8080

CMD ["/app/bin/ansible_relay", "start"]
