ARG BASE_IMAGE
FROM ${BASE_IMAGE} AS production
FROM hexpm/elixir:1.19.5-erlang-28.5.0.2-debian-bookworm-20260610-slim AS compiler
COPY --from=production /app/lib /runtime/lib
WORKDIR /patch
COPY hosted_content_store.ex compile.exs ./
RUN elixir compile.exs
FROM ${BASE_IMAGE}
COPY --from=compiler --chown=app:app /patch/ebin/ /app/lib/ansible_relay-0.1.0/ebin/
