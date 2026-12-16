ARG BASE_IMAGE
FROM ${BASE_IMAGE} AS production
FROM hexpm/elixir:1.19.5-erlang-28.5.0.2-debian-bookworm-20260610-slim AS compiler
COPY --from=production /app/lib /runtime/lib
COPY --from=production /app/releases /runtime/releases
WORKDIR /patch
COPY *.ex ./
COPY compile.exs ./
RUN elixir compile.exs
FROM ${BASE_IMAGE}
COPY --from=compiler --chown=app:app /patch/ebin/ /app/lib/ansible_relay-0.1.0/ebin/
COPY --from=compiler --chown=app:app /patch/releases/ /app/releases/
COPY --chown=app:app migrations/ /app/lib/ansible_relay-0.1.0/priv/repo/migrations/
