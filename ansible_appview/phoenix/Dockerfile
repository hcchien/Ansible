ARG ELIXIR_IMAGE=hexpm/elixir:1.19.5-erlang-28.5.0.2-debian-bookworm-20260610-slim
# Pin the runner to a dated bookworm snapshot rather than the floating
# `bookworm-slim` tag, so a rebuild reproduces the same base OS. Bump this in
# lockstep with the ELIXIR_IMAGE snapshot date (…-debian-bookworm-<date>-slim).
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
    && rm -rf /var/lib/apt/lists/*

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

COPY --from=build --chown=app:app /app/_build/prod/rel/ansible_appview ./

USER app

EXPOSE 8080

CMD ["/app/bin/ansible_appview", "start"]
