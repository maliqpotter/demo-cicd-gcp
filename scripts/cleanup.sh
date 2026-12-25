#!/usr/bin/env bash
# Hapus semua resource demo GCP (jalankan dari ROOT repo).
set -uo pipefail
PROJECT_ID="$(gcloud config get-value project 2>/dev/null)"
REGION="${REGION:-asia-southeast1}"
AR_REPO="${AR_REPO:-cicd-demo}"
CONN="${CONN:-github-conn}"
REPO="${REPO:-cicd-demo-gcp}"

for t in cicd-demo-main cicd-demo-pr; do
  gcloud builds triggers delete "$t" --region="$REGION" --quiet
done
gcloud builds repositories delete "$REPO" --connection="$CONN" --region="$REGION" --quiet
gcloud builds connections delete "$CONN" --region="$REGION" --quiet

gcloud deploy delete --file=clouddeploy/pipeline.yaml --region="$REGION" --force --quiet
export PROJECT_ID REGION DEPLOYER_DEV_SA="x" DEPLOYER_PROD_SA="x"; envsubst < clouddeploy/targets.yaml > /tmp/targets.rendered.yaml
gcloud deploy delete --file=/tmp/targets.rendered.yaml --region="$REGION" --force --quiet
for s in cicd-demo-dev cicd-demo-prod; do
  gcloud run services delete "$s" --region="$REGION" --quiet
done
gcloud storage rm -r "gs://${PROJECT_ID}-cicd-demo-source" --quiet
gcloud artifacts repositories delete "$AR_REPO" --location="$REGION" --quiet
for n in cicd-demo-builder cicd-demo-deployer-dev cicd-demo-deployer-prod; do
  gcloud iam service-accounts delete "${n}@${PROJECT_ID}.iam.gserviceaccount.com" --quiet
done
echo "Cek sisa:  gcloud run services list --region=$REGION ; gcloud deploy delivery-pipelines list --region=$REGION"
echo "Opsional: hapus GitHub App 'Google Cloud Build' di GitHub > Settings > Applications."
