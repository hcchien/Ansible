FROM node:24-bookworm-slim
WORKDIR /app
COPY worker.mjs gemini.mjs feed.mjs ./
USER node
ENTRYPOINT ["node","worker.mjs"]
