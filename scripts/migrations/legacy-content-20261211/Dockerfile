ARG BASE_IMAGE=asia-east1-docker.pkg.dev/elix-498805/ansible/ansible-relay@sha256:51c59a6b167ef90580c041dbb76ca83e5bfd55e7d62584bc63ac5a22af22165a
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
