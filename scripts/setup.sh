#!/usr/bin/env bash
# Setup SEKALI di awal (jalankan di Cloud Shell, dari ROOT repo).
# Membuat: API, Artifact Registry, 3 service account (least privilege), pipeline + target Cloud Deploy.
set -euo pipefail

PROJECT_ID="$(gcloud config get-value project 2>/dev/null)"
REGION="${REGION:-asia-southeast1}"
AR_REPO="${AR_REPO:-cicd-demo}"
[ -n "$PROJECT_ID" ] || { echo "Project belum dipilih: gcloud config set project <ID>"; exit 1; }

PROJECT_NUMBER="$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')"
BUILDER_SA="cicd-demo-builder@${PROJECT_ID}.iam.gserviceaccount.com"    # dipakai Cloud Build
DEPLOYER_DEV_SA="cicd-demo-deployer-dev@${PROJECT_ID}.iam.gserviceaccount.com"    # Cloud Deploy -> dev
DEPLOYER_PROD_SA="cicd-demo-deployer-prod@${PROJECT_ID}.iam.gserviceaccount.com"  # Cloud Deploy -> prod
RUNTIME_SA="${PROJECT_NUMBER}-compute@developer.gserviceaccount.com"    # identitas runtime Cloud Run (default)

echo ">> Project: $PROJECT_ID | Region: $REGION"

echo ">> Mengaktifkan API"
gcloud services enable cloudbuild.googleapis.com clouddeploy.googleapis.com \
  run.googleapis.com artifactregistry.googleapis.com iam.googleapis.com \
  secretmanager.googleapis.com

echo ">> Artifact Registry"
gcloud artifacts repositories describe "$AR_REPO" --location="$REGION" >/dev/null 2>&1 || \
  gcloud artifacts repositories create "$AR_REPO" --repository-format=docker --location="$REGION"

echo ">> Bucket sumber untuk Cloud Deploy (dibuat di sini agar builder tidak perlu izin storage.buckets.create)"
SRC_BUCKET="${PROJECT_ID}-cicd-demo-source"
gcloud storage buckets describe "gs://${SRC_BUCKET}" >/dev/null 2>&1 || \
  gcloud storage buckets create "gs://${SRC_BUCKET}" --location="$REGION" --uniform-bucket-level-access
echo ">> Service account"
for n in cicd-demo-builder cicd-demo-deployer-dev cicd-demo-deployer-prod; do
  gcloud iam service-accounts describe "${n}@${PROJECT_ID}.iam.gserviceaccount.com" >/dev/null 2>&1 || \
    gcloud iam service-accounts create "$n" --display-name="$n"
done
sleep 10   # beri waktu IAM menyebar

bind() { gcloud projects add-iam-policy-binding "$PROJECT_ID" --member="serviceAccount:$1" --role="$2" --condition=None --quiet >/dev/null; }

# Builder: tulis log, push image, buat release
bind "$BUILDER_SA" roles/logging.logWriter
bind "$BUILDER_SA" roles/artifactregistry.writer
bind "$BUILDER_SA" roles/clouddeploy.releaser
# Builder hanya boleh menulis ke bucket sumber di atas (bukan seluruh project)
gcloud storage buckets add-iam-policy-binding "gs://${SRC_BUCKET}" \
  --member="serviceAccount:$BUILDER_SA" --role=roles/storage.objectAdmin >/dev/null
# objectAdmin tidak memuat storage.buckets.get, yang dipanggil gcloud deploy. legacyBucketReader menambahkannya.
gcloud storage buckets add-iam-policy-binding "gs://${SRC_BUCKET}" \
  --member="serviceAccount:$BUILDER_SA" --role=roles/storage.legacyBucketReader >/dev/null
# Deployer (satu per environment, supaya dev tidak punya akses ke prod)
for SA in "$DEPLOYER_DEV_SA" "$DEPLOYER_PROD_SA"; do
  bind "$SA" roles/clouddeploy.jobRunner
  bind "$SA" roles/run.developer
  bind "$SA" roles/artifactregistry.reader
  gcloud storage buckets add-iam-policy-binding "gs://${SRC_BUCKET}" \
    --member="serviceAccount:$SA" --role=roles/storage.objectViewer >/dev/null
  gcloud storage buckets add-iam-policy-binding "gs://${SRC_BUCKET}" \
    --member="serviceAccount:$SA" --role=roles/storage.legacyBucketReader >/dev/null
done
# actAs: builder boleh "memakai" kedua deployer; tiap deployer boleh "memakai" identitas runtime Cloud Run
for SA in "$DEPLOYER_DEV_SA" "$DEPLOYER_PROD_SA"; do
  gcloud iam service-accounts add-iam-policy-binding "$SA" \
    --member="serviceAccount:$BUILDER_SA" --role=roles/iam.serviceAccountUser --quiet >/dev/null
  gcloud iam service-accounts add-iam-policy-binding "$RUNTIME_SA" \
    --member="serviceAccount:$SA" --role=roles/iam.serviceAccountUser --quiet >/dev/null
done
echo ">> Izin untuk koneksi GitHub (Cloud Build service agent perlu mengelola secret token)"
gcloud beta services identity create --service=cloudbuild.googleapis.com --project="$PROJECT_ID" >/dev/null 2>&1 || true
bind "service-${PROJECT_NUMBER}@gcp-sa-cloudbuild.iam.gserviceaccount.com" roles/secretmanager.admin

echo ">> Cloud Deploy: pipeline + target"
export PROJECT_ID REGION DEPLOYER_DEV_SA DEPLOYER_PROD_SA
envsubst < clouddeploy/targets.yaml  > /tmp/targets.rendered.yaml
gcloud deploy apply --file=/tmp/targets.rendered.yaml  --region="$REGION"
gcloud deploy apply --file=clouddeploy/pipeline.yaml --region="$REGION"

echo
echo "Selesai. Lanjut: ./scripts/create-trigger.sh https://github.com/<owner>/<repo>.git"
