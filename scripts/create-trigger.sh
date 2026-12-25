#!/usr/bin/env bash
# Menghubungkan repo GitHub ke Cloud Build dan membuat trigger "push ke main".
# Pakai:  ./scripts/create-trigger.sh https://github.com/<owner>/<repo>.git
# Ada 2 langkah manual di browser (authorize + install GitHub App); script akan memandu.
set -euo pipefail
REMOTE_URI="${1:?usage: create-trigger.sh https://github.com/<owner>/<repo>.git}"
PROJECT_ID="$(gcloud config get-value project 2>/dev/null)"
REGION="${REGION:-asia-southeast1}"
CONN="${CONN:-github-conn}"
REPO="${REPO:-cicd-demo-gcp}"
BUILDER_SA="projects/${PROJECT_ID}/serviceAccounts/cicd-demo-builder@${PROJECT_ID}.iam.gserviceaccount.com"

echo ">> Membuat koneksi GitHub ($CONN) di $REGION"
gcloud builds connections describe "$CONN" --region="$REGION" >/dev/null 2>&1 || \
  gcloud builds connections create github "$CONN" --region="$REGION"
# Perintah di atas mencetak URL: buka di browser dan authorize Cloud Build.

while true; do
  stage="$(gcloud builds connections describe "$CONN" --region="$REGION" --format='value(installationState.stage)')"
  [ "$stage" = "COMPLETE" ] && break
  uri="$(gcloud builds connections describe "$CONN" --region="$REGION" --format='value(installationState.actionUri)')"
  echo
  echo "Status koneksi: ${stage:-UNKNOWN}"
  echo "Buka link ini di browser, selesaikan langkahnya (authorize / install GitHub App pada repo kamu):"
  echo "  $uri"
  read -r -p "Tekan Enter setelah selesai..." _
done

echo ">> Menautkan repo"
gcloud builds repositories describe "$REPO" --connection="$CONN" --region="$REGION" >/dev/null 2>&1 || \
  gcloud builds repositories create "$REPO" --remote-uri="$REMOTE_URI" --connection="$CONN" --region="$REGION"

echo ">> Membuat trigger (push ke main)"
gcloud builds triggers create github \
  --name=cicd-demo-main \
  --region="$REGION" \
  --repository="projects/${PROJECT_ID}/locations/${REGION}/connections/${CONN}/repositories/${REPO}" \
  --branch-pattern='^main$' \
  --build-config=cloudbuild.yaml \
  --service-account="$BUILDER_SA"

echo ">> Membuat trigger PR (hanya test + build, tanpa deploy)"
gcloud builds triggers create github \
  --name=cicd-demo-pr \
  --region="$REGION" \
  --repository="projects/${PROJECT_ID}/locations/${REGION}/connections/${CONN}/repositories/${REPO}" \
  --pull-request-pattern='^main$' \
  --build-config=cloudbuild-pr.yaml \
  --service-account="$BUILDER_SA"
echo
echo "Selesai. Push ke main menjalankan pipeline penuh; Pull Request ke main hanya menjalankan test."
echo "Tes tanpa commit baru:  gcloud builds triggers run cicd-demo-main --branch=main --region=$REGION"
