#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
stage=$(mktemp -d)
trap 'rm -f "$stage"/{Dockerfile.pipeline,package.json,package-lock.json,contract.mjs,job.mjs,automatic.mjs,feed.mjs,model.mjs,gemini.mjs,draft.mjs,sources.json}; rmdir "$stage"' EXIT
cp Dockerfile.pipeline package.json package-lock.json ../consensus_p0/contract.mjs \
  job.mjs automatic.mjs feed.mjs model.mjs gemini.mjs draft.mjs sources.json "$stage/"
gcloud builds submit "$stage" --project=elix-498805 --region=asia-east1 \
 --config=cloudbuild.pipeline.yaml \
 --service-account=projects/elix-498805/serviceAccounts/mesh-feed-build@elix-498805.iam.gserviceaccount.com \
 --gcs-source-staging-dir=gs://elix-498805-nd-private/build
