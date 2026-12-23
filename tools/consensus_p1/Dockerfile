FROM node:26-bookworm-slim
WORKDIR /app
COPY tools/consensus_p1/service.mjs tools/consensus_p1/cloud_keys.mjs ./tools/consensus_p1/
COPY tools/consensus_p0/analysis.mjs tools/consensus_p0/disclosure.mjs ./tools/consensus_p0/
COPY ansible_distribution_frontend/src/consensus_crypto.mjs ./ansible_distribution_frontend/src/
USER node
CMD ["node","tools/consensus_p1/service.mjs"]
