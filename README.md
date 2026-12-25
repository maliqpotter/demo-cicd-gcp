# CI/CD Demo di GCP: GitHub → Cloud Build → Artifact Registry → Cloud Deploy → Cloud Run

Setiap **push ke branch `main`** otomatis menjalankan pipeline:

```
git push → [Cloud Build] test → build image → push → buat release
                                                      ↓
                          [Cloud Deploy] deploy ke DEV (otomatis) → approval → PROD (canary 25% → 50% → 100%)
```

Versi aplikasi = 7 karakter pertama commit (`$SHORT_SHA`), jadi setiap commit punya versi sendiri dan hasil deploy langsung terlihat.
**Pull Request** ke `main` hanya menjalankan test + build (`cloudbuild-pr.yaml`), tanpa push image dan tanpa release.

> **Status uji:** demo ini sudah berhasil dijalankan di project GCP pada **26 Desember 2026**. GCP, GitHub, dan tool yang dipakai (Cloud Build, Cloud Deploy, Cloud Run, `gcloud`, GitHub App) terus berubah, jadi jika ada pembaruan, kemungkinan langkah atau script di sini perlu disesuaikan. Lakukan dry-run satu kali di project sandbox sebelum kelas.

## Prasyarat
- Project GCP **sandbox** dengan billing aktif, kamu Owner/Editor.
- Akun GitHub dan repo kosong untuk demo ini (`<owner>` = username/organisasi GitHub, `<repo>` = nama repo kamu).
- Semua perintah dijalankan di **Cloud Shell**.
- Region default `asia-southeast1` (Singapura). Untuk ganti region (misalnya `us-central1`), jalankan `export REGION=us-central1` **sebelum** langkah 2 dan 3 dan jangan diganti di tengah jalan.

## Langkah 1: Taruh kode di GitHub (sekali)
```bash
# di komputer/Cloud Shell, di folder hasil ekstrak zip ini
git init -b main && git add -A && git commit -m "initial"
git remote add origin https://github.com/<owner>/<repo>.git
git push -u origin main
```

## Langkah 2: Setup GCP (sekali, ±3 menit)
```bash
git clone https://github.com/<owner>/<repo>.git && cd <repo>
gcloud config set project <PROJECT_ID_KAMU>
./scripts/setup.sh
```
Script membuat: API, repo Artifact Registry, 3 service account (`builder` untuk Cloud Build, `deployer-dev` dan `deployer-prod` untuk Cloud Deploy), lalu pipeline `cicd-demo` dan target `dev` / `prod` di Cloud Deploy.

## Langkah 3: Hubungkan GitHub dan buat trigger (sekali, ±5 menit)
```bash
./scripts/create-trigger.sh https://github.com/<owner>/<repo>.git
```
Script akan mencetak link. Buka di browser untuk (1) authorize Cloud Build ke akun GitHub, lalu (2) install GitHub App pada repo kamu. Setelah tiap langkah, tekan Enter di terminal. Di akhir, dua trigger dibuat: `cicd-demo-main` (push ke main, pipeline penuh) dan `cicd-demo-pr` (Pull Request, hanya test).

> Langkah ini paling mungkin berubah antar versi Console/CLI. Kerjakan di dry-run, bukan live. Jika `asia-southeast1` ditolak untuk koneksi GitHub, pakai region lain (mis. `us-central1`) di semua langkah.

## Langkah 4: Build pertama
Trigger baru aktif untuk push berikutnya. Untuk menjalankan tanpa commit baru:
```bash
export REGION=${REGION:-asia-southeast1}
gcloud builds triggers run cicd-demo-main --branch=main --region=$REGION
```
Buka **Cloud Build > History**: terlihat build dengan sumber *trigger* dan 4 step: `unit-test`, `build-image`, `push-image`, `create-release`.

## Langkah 5: CD ke DEV (otomatis) dan cek hasilnya
Buka **Cloud Deploy > Delivery pipelines > cicd-demo**: kotak `dev` hijau.
```bash
DEV_URL=$(gcloud run services describe cicd-demo-dev --region=$REGION --format='value(status.url)')
curl -H "Authorization: Bearer $(gcloud auth print-identity-token)" $DEV_URL
# Hello from CI/CD demo | version=a1b2c3d | instance=cicd-demo-dev-00001-xyz
```
**Opsional, supaya bisa dibuka di browser tanpa token:** `./scripts/make-public.sh` (membuka dev dan prod untuk `allUsers`; `./scripts/make-public.sh remove` untuk mengembalikan). Bisa ditolak jika org policy melarang `allUsers`.

## Langkah 6: Promosi ke PROD (dengan approval)
```bash
REL=$(gcloud deploy releases list --delivery-pipeline=cicd-demo --region=$REGION \
      --sort-by=~createTime --limit=1 --format='value(name.basename())')
gcloud deploy releases promote --release=$REL --delivery-pipeline=cicd-demo --region=$REGION
# Rollout prod menunggu approval:
gcloud deploy rollouts approve ${REL}-to-cicd-demo-prod-0001 \
  --release=$REL --delivery-pipeline=cicd-demo --region=$REGION
```
Prod memakai **canary**: setelah approval, 25% traffic menuju versi baru. Naikkan bertahap sambil memantau dengan `./scripts/watch.sh`:
```bash
ROLLOUT=${REL}-to-cicd-demo-prod-0001
gcloud deploy rollouts advance $ROLLOUT --release=$REL --delivery-pipeline=cicd-demo --region=$REGION   # 25% -> 50%
gcloud deploy rollouts advance $ROLLOUT --release=$REL --delivery-pipeline=cicd-demo --region=$REGION   # 50% -> 100%
```
Poin: image yang **sama** dari dev dinaikkan ke prod tanpa build ulang (*build once, deploy many*). Approval = kontrol manusia sebelum produksi.

## Langkah 7: Momen utama: commit memicu pipeline
1. Ubah teks di `app/main.go` (mis. `Hello` jadi `Halo`).
2. `git commit -am "ubah pesan" && git push`.
3. Tanpa menyentuh apa pun lagi, buka **Cloud Build > History**: build baru jalan sendiri. Setelah selesai, dev ter-update otomatis. Ulangi langkah 6 untuk prod, lalu `curl` ke URL prod untuk melihat versi baru.

## Langkah 8: Demo CI gagal
Ubah `want 200` jadi `want 201` di `app/main_test.go`, commit, push. Step `unit-test` merah, **tidak ada image dan tidak ada release**; produksi aman. Kembalikan setelah demo.
Coba juga lewat **Pull Request**: buat branch dengan test yang gagal, buka PR ke `main`. Trigger `cicd-demo-pr` merah di PR tanpa menyentuh dev/prod. (Jika repo meminta, komentari PR dengan `/gcbrun` agar build berjalan.)

## Langkah 9: Rollback
```bash
gcloud deploy targets rollback cicd-demo-prod --delivery-pipeline=cicd-demo --region=$REGION
```
Mengembalikan prod ke release sukses sebelumnya.

## Cleanup
```bash
./scripts/cleanup.sh
```
Menghapus kedua trigger, koneksi, pipeline, service Cloud Run, repo Artifact Registry, dan service account. Hapus juga GitHub App di **GitHub > Settings > Applications** (opsional).

## Troubleshooting
| Gejala | Solusi |
|---|---|
| `PERMISSION_DENIED` di build atau release | Tunggu 1 sampai 2 menit setelah `setup.sh` (IAM butuh waktu menyebar), lalu jalankan ulang |
| Release `already exists` | Commit yang sama dibuild dua kali. Buat commit baru |
| `curl` Cloud Run dapat 403 | Lupa header token (lihat langkah 5) |
| Trigger tidak jalan saat push | Cek **Cloud Build > Triggers**: branch pattern `^main$`, dan repo sudah *Connected* |
| `create-release` gagal `storage.buckets.create` / izin storage | Jalankan ulang `./scripts/setup.sh` (idempotent): membuat bucket `<project>-cicd-demo-source` dan memberi izin ke builder. Lalu build ulang |
| Revision baru gagal start | `startupProbe` memanggil `/healthz` di port 8080; cek log container |
| Error saat membuat koneksi/secret | `setup.sh` memberi role Secret Manager ke Cloud Build service agent. Jalankan ulang `setup.sh` dan coba lagi |

## Keamanan
- Tidak ada key/password. Akses lewat service account dengan izin minimal.
- Service Cloud Run butuh login (tidak publik) kecuali kamu menjalankan `make-public.sh`. Jangan menaruh secret di repo.
- Dev dan prod memakai service account deployer terpisah, tetapi role diberikan di level project, jadi pemisahan ini belum menutup akses silang. Untuk isolasi penuh, pakai project GCP terpisah.
