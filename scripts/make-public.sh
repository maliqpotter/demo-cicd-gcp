#!/usr/bin/env bash
# OPSIONAL: buka service Cloud Run untuk publik (tanpa token), supaya bisa dibuka di browser saat demo.
# Jalankan SETELAH service dev/prod ada (setelah deploy pertama). Bisa gagal jika org policy
# "iam.allowedPolicyMemberDomains" melarang allUsers; kalau begitu pakai ID token (lihat README).
# Kembalikan ke privat:  ./scripts/make-public.sh remove
set -euo pipefail
REGION="${REGION:-asia-southeast1}"
ACTION="${1:-add}"
for s in cicd-demo-dev cicd-demo-prod; do
  gcloud run services "${ACTION}-iam-policy-binding" "$s" --region="$REGION" \
    --member=allUsers --role=roles/run.invoker --quiet
done
