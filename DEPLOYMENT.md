# Panduan Development dan Deployment Rumbasha Backend

Panduan ini memakai nama konfigurasi yang dibaca aplikasi saat ini. File `.env`
berisi kredensial dan tidak boleh masuk Git. `.env.example` hanya berisi nilai
contoh yang aman. Jangan menyalin `.env` lokal ke VPS atau sebaliknya.

## A. Development lokal (Windows 11)

1. Buka PowerShell atau Git Bash di folder repository, lalu buka di VS Code:

   ```powershell
   code .
   ```

2. Buat `.env` hanya jika belum ada. Jangan menimpa `.env` yang sudah berisi
   konfigurasi lokal:

   ```powershell
   if (!(Test-Path .env)) { Copy-Item .env.example .env }
   code .env
   ```

   Isi `APP_ENV=development`, `APP_PORT=8080`, `APP_URL=http://localhost:8080`,
   `DB_HOST=localhost`, `DB_PORT=5432`, `DB_NAME=rumbasha`, `DB_USER=rumbasha`,
   `DB_PASSWORD` dengan password lokal, `DB_SSLMODE=disable`, dan `JWT_SECRET`
   dengan secret lokal acak minimal 32 karakter. Git Bash dapat membuat secret:

   ```bash
   openssl rand -hex 32
   ```

   Pastikan juga `DB_NAME_TEST=rumbasha_test`. Test menghapus isi tabel database
   ini; jangan samakan dengan `DB_NAME` dan jangan arahkan koneksi ke server
   production. SMTP boleh dibiarkan kosong jika fitur email tidak digunakan.

3. Jalankan PostgreSQL 18 lokal. Jika dipasang sebagai Windows service:

   ```powershell
   Get-Service *postgres*
   Start-Service postgresql-x64-18
   Test-NetConnection localhost -Port 5432
   ```

   Jika nama service di komputer berbeda, gunakan nama yang ditampilkan oleh
   `Get-Service`. Buat role dan dua database lokal bila belum tersedia:

   ```powershell
   psql -h localhost -p 5432 -U postgres -d postgres
   ```

   Pada prompt `psql`, jalankan (ganti nilai password dengan password lokal
   yang sama dengan `.env`; jangan gunakan nilai production):

   ```sql
   CREATE ROLE rumbasha WITH LOGIN PASSWORD 'ganti-password-lokal';
   CREATE DATABASE rumbasha OWNER rumbasha;
   CREATE DATABASE rumbasha_test OWNER rumbasha;
   \q
   ```

   Jika role/database sudah ada, jangan membuat ulang atau menghapusnya; cukup
   pastikan role memiliki akses ke kedua database.

4. Dari root repository, jalankan migration **hanya setelah memeriksa**
   `DB_HOST=localhost` di `.env`:

   ```powershell
   go run ./cmd/migrate up
   go run ./cmd/migrate version
   ```

5. Jalankan backend:

   ```powershell
   go version
   go run ./cmd/api
   ```

   Untuk menjalankan integration tests, gunakan database khusus yang dikosongkan
   oleh test:

   ```powershell
   go test -p 1 ./...
   ```

   Test menolak `APP_ENV` selain `development`, host selain loopback, nama
   database test yang tidak berakhiran `_test`, atau `DB_NAME_TEST` yang sama
   dengan `DB_NAME`. Jika database test belum tersedia, test database di-skip.

6. Di jendela terminal lain, verifikasi health endpoint:

   ```powershell
   curl.exe -i http://localhost:8080/health
   ```

   Respons yang diharapkan memiliki status `HTTP/1.1 200 OK`.

## B. Commit dan push ke GitHub

Jalankan dari root repository dan periksa perubahan sebelum staging:

```bash
git status
git diff
git add .
git update-index --chmod=+x scripts/backup-production.sh
git diff --cached --name-only
git commit -m "feat: description"
git push origin main
```

Perintah `git update-index` memastikan bit executable tersimpan di Git meskipun
Git di Windows tidak mendeteksi perubahan permission secara otomatis.
Pastikan `.env`, file kunci/credential, dump database, `logs/`, dan `storage/`
tidak masuk daftar `git diff --cached --name-only`. `.env` yang diabaikan bisa
diverifikasi tanpa menampilkan isinya:

```bash
git check-ignore -v .env
git status --short -- .env
```

Jika file rahasia terlanjur staged, keluarkan file tersebut dari staging dengan
`git restore --staged -- <nama-file>`; jangan menghapus file lokalnya.

## C. Sambungkan ke VPS production

Dari komputer lokal:

```bash
ssh root@<VPS_PUBLIC_IP>
```

Ganti `<VPS_PUBLIC_IP>` dengan IP VPS. Masukkan password SSH saat diminta
(karakter password tidak ditampilkan oleh terminal). Jangan kirim password
melalui Git atau masukkan ke script.

## D. Deploy di VPS

Production `.env` harus dibuat dan dikelola hanya di VPS, di
`/opt/rumbasha/backend/.env`. Jangan menyalin file `.env` lokal. Jika belum ada,
buat file baru dari template di VPS tanpa menimpa file yang sudah ada:

```bash
cd /opt/rumbasha/backend
if [ ! -f .env ]; then cp .env.example .env; fi
chmod 600 .env
nano .env
```

Pastikan nilainya memakai konfigurasi production yang benar, termasuk
`APP_ENV=production`, `APP_PORT=8080`, `DB_HOST=postgres`, `DB_PORT=5432`,
`DB_NAME`, `DB_USER`, `DB_PASSWORD`, `DB_SSLMODE`, `JWT_SECRET`, SMTP,
scheduler, storage, dan logging.
`docker-compose.yml` juga mengunci `DB_HOST=postgres` dan port database 5432 untuk
service backend/migrate. Jangan mengganti kredensial PostgreSQL yang sudah ada
tanpa rencana migrasi kredensial; variabel `POSTGRES_*` hanya menginisialisasi
database pada volume baru. Untuk nilai `.env` yang mengandung `$` atau karakter
yang ditafsirkan Compose, tulis nilainya dalam tanda petik tunggal agar tidak
terjadi interpolasi yang tidak disengaja.

### Direktori file upload

Implementasi Go di `internal/storage/local.go` menyimpan file relatif terhadap
root `STORAGE_DIR`; database tetap memakai path relatif dan URL/API tidak
berubah. Untuk development Go langsung di Windows, gunakan `STORAGE_DIR=./storage`
(default aplikasi). Folder ini diabaikan Git. Upload gambar tetap disajikan
publik hanya melalui `/storage/images`; PDF materi tetap melalui endpoint API
yang memeriksa autentikasi/akses.

Di production, Compose menetapkan `STORAGE_DIR=/app/storage` dan bind mount
`/opt/rumbasha/storage:/app/storage`. Log tetap di volume `backend_logs` dan
volume PostgreSQL tidak berubah. Buat host directory dan berikan akses tulis
hanya kepada user aplikasi di container:

```bash
sudo install -d -m 0750 /opt/rumbasha/storage
APP_UID="$(docker compose run --rm --no-deps --entrypoint id backend -u)"
APP_GID="$(docker compose run --rm --no-deps --entrypoint id backend -g)"
sudo chown "$APP_UID:$APP_GID" /opt/rumbasha/storage
sudo chmod 0750 /opt/rumbasha/storage
```

**Transisi satu kali dari mount lama:** backend yang sedang berjalan masih
menggunakan named volume `backend_backend_storage`, sedangkan Compose baru
menggunakan bind mount `/opt/rumbasha/storage:/app/storage`. Pada kondisi yang
sudah diperiksa untuk transisi ini, named volume dan direktori host sama-sama
kosong, dan direktori host dimiliki UID 100/GID 101. Karena tidak ada file yang
perlu dipindahkan, jangan jalankan prosedur copy di bawah untuk kondisi kosong.
Backup menerima named volume lama yang tepat dan storage kosong; deploy script
tetap membuat backup sebelum pull, build, migration, atau recreate backend.

Jangan hapus atau prune named volume lama setelah beralih. Jika pemeriksaan
sebelum deployment menemukan data pada salah satu lokasi, hentikan alur
transisi kosong ini. Prosedur migrasi manual di bawah hanya untuk kasus
storage berisi file; operator harus meninjau dan menyetujui penyalinan sebelum
mengganti mount.

Sebelum memperbarui checkout di VPS, jalankan backup script yang saat ini
terpasang dan catat versi yang berhasil dibuat. Jika script tidak tersedia atau
backup gagal, jangan lanjutkan migrasi:

```bash
set -Eeuo pipefail
cd /opt/rumbasha/backend
sudo bash ./scripts/backup-production.sh
```

Identifikasi container, image, serta UID/GID aplikasi dari Compose lama. Periksa
output mount; prosedur copy ini hanya untuk mount lama bertipe `volume` bernama
`backend_backend_storage` di `/app/storage`. Pastikan host target kosong sebelum
menghentikan backend:

```bash
set -Eeuo pipefail
BACKEND_ID="$(docker compose ps -q backend)"
test -n "$BACKEND_ID"
docker inspect --format '{{range .Mounts}}{{printf "%s|%s|%s\n" .Destination .Type .Source}}{{end}}' "$BACKEND_ID"
BACKEND_IMAGE="$(docker inspect --format '{{.Config.Image}}' "$BACKEND_ID")"
APP_UID="$(docker exec "$BACKEND_ID" id -u app)"
APP_GID="$(docker exec "$BACKEND_ID" id -g app)"
test -n "$BACKEND_IMAGE"
if sudo test -e /opt/rumbasha/storage; then
  sudo test -d /opt/rumbasha/storage
  if [ -n "$(sudo find /opt/rumbasha/storage -mindepth 1 -print -quit)" ]; then
    echo "Storage host tidak kosong; hentikan dan tinjau sebelum menyalin."
    exit 1
  fi
fi
docker compose stop backend
```

Setelah backend berhenti, salin langsung dari volume container lama ke bind
mount. `cp -a` mempertahankan atribut file; manifest SHA-256 memverifikasi path
dan isi semua file sebelum lanjut. Ganti permission hanya pada direktori
storage:

```bash
set -Eeuo pipefail
if ! sudo test -d /opt/rumbasha/storage; then
  sudo install -d -o root -g root -m 0700 /opt/rumbasha/storage
fi
docker run --rm --volumes-from "$BACKEND_ID:ro" \
  --volume /opt/rumbasha/storage:/target --user 0:0 \
  --entrypoint /bin/sh "$BACKEND_IMAGE" -eu -c '
    find /app/storage -type f -print -quit | grep -q .
    cp -a /app/storage/. /target/
    (cd /app/storage && find . -type f -exec sha256sum {} \; | sort) >/tmp/storage-source.sha256
    (cd /target && find . -type f -exec sha256sum {} \; | sort) >/tmp/storage-target.sha256
    cmp -s /tmp/storage-source.sha256 /tmp/storage-target.sha256
  '
sudo chown -R "$APP_UID:$APP_GID" /opt/rumbasha/storage
sudo chmod 0750 /opt/rumbasha/storage
sudo find /opt/rumbasha/storage -type f | wc -l
sudo du -sh /opt/rumbasha/storage
```

Jangan hapus named volume lama atau backup setelah copy. Jika harus
menghidupkan kembali container lama, ingat bahwa ia masih menulis ke named
volume; ulangi penyalinan dan verifikasi sebelum kembali ke bind mount. Setelah
copy berhasil, lanjutkan deployment tanpa mengulang backup:

```bash
set -Eeuo pipefail
cd /opt/rumbasha/backend
git pull --ff-only origin main
docker compose build backend
docker compose --profile tools run --rm migrate
docker compose up -d backend
```

Jika pull/build/migration gagal sebelum backend baru aktif, pertahankan host
storage dan volume lama; jangan jalankan `docker compose down -v`.
Verifikasi mount setelah container baru berjalan:

```bash
docker inspect --format '{{range .Mounts}}{{if eq .Destination "/app/storage"}}{{.Type}} {{.Source}} -> {{.Destination}}{{end}}{{end}}' "$(docker compose ps -q backend)"
sudo find /opt/rumbasha/storage -type f | wc -l
```

Hasil mount yang diharapkan adalah `bind /opt/rumbasha/storage -> /app/storage`.
Upload percobaan non-production atau upload resmi berikutnya harus terlihat
bertambah di hitungan file host. Backup production menerima storage kosong,
tetapi hanya menerima bind mount dengan source tersebut setelah transisi;
sebelum transisi hanya named volume lama yang tepat diterima.

Deploy manual, dari sesi SSH:

Jika baru saja mengikuti migrasi named volume di atas, gunakan perintah
continuation di sana dan jangan ulangi backup. Blok berikut untuk deployment
manual biasa setelah bind mount sudah aktif.

```bash
set -Eeuo pipefail
cd /opt/rumbasha/backend
git status
sudo bash ./scripts/backup-production.sh
git pull --ff-only origin main
docker compose build backend
docker compose --profile tools run --rm migrate
docker compose up -d backend
```

Jika `git status` menunjukkan perubahan lokal, berhenti dan tinjau perubahan itu
secara manual. Jangan membuang perubahan dengan `reset`, `checkout`, atau
perintah `docker compose down -v`. Jika migration gagal, jangan lanjutkan
restart backend dan jangan otomatis menjalankan rollback.

Perintah backup harus berhasil sebelum lanjut ke `git pull`, build, atau
migration. Jika backup gagal, hentikan deployment. Script deploy otomatis di
bawah sudah menjalankan backup satu kali sebelum `git pull`; jangan jalankan
backup manual terlebih dahulu jika memakai script deploy otomatis.

## E. Verifikasi deployment

```bash
docker compose ps
docker compose logs --tail=100 backend
curl -i http://localhost:8080/health
```

Pastikan backend dan PostgreSQL berjalan/healthy. Endpoint harus membalas
`HTTP/1.1 200 OK`. Port API di host hanya terikat ke `127.0.0.1:8080`; Nginx
seharusnya meneruskan request ke alamat tersebut. PostgreSQL tidak dipublikasikan
ke port host.

## F. Troubleshooting dan pemulihan aman

Perintah pemeriksaan:

```bash
docker compose ps
docker compose logs --tail=100 backend
docker compose logs --tail=100 postgres
docker compose --profile tools run --rm migrate version
docker compose build --no-cache backend
docker compose restart backend
df -h
free -h
docker system df
sudo ss -ltnp | grep ':8080'
sudo systemctl status nginx
sudo nginx -t
```

Kasus umum:

- **Backend tidak start atau restart terus:** periksa `docker compose logs
  --tail=100 backend`, pastikan `.env` tersedia di VPS, JWT minimal 32 karakter,
  dan permission volume storage/log dapat ditulis container.
- **Database unhealthy atau koneksi gagal:** baca log `postgres`; pastikan
  service sehat, `DB_HOST=postgres`, `DB_PORT=5432`, dan `DB_NAME`/`DB_USER`/
  `DB_PASSWORD` cocok dengan cluster yang sudah ada. Jangan membuka port
  PostgreSQL ke internet.
- **Migration gagal / status dirty:** hentikan deployment, simpan pesan error,
  periksa versi dan keadaan schema/data, lalu minta review sebelum perbaikan.
  Jangan mengubah migration yang sudah terpakai, menjalankan `force` tanpa
  diagnosis, atau melakukan rollback otomatis.
- **Port 8080 sudah dipakai:** periksa `ss` di atas dan identifikasi proses
  sebelum tindakan. Jangan mengubah binding menjadi `0.0.0.0:8080`.
- **Nginx gagal:** validasi dengan `sudo nginx -t`, lalu periksa status dan log
  Nginx. Pastikan upstream mengarah ke `http://127.0.0.1:8080`.
- **Disk/RAM penuh:** tinjau `df -h`, `free -h`, dan `docker system df`.
  Jangan menjalankan `docker compose down -v` atau menghapus volume/data
  PostgreSQL. Bersihkan hanya file yang sudah ditinjau dan dipastikan aman.
- **`git pull --ff-only` menolak update:** working tree atau branch berbeda /
  tidak fast-forward. Jangan memaksa pull; tinjau branch dan perubahan, lalu
  koordinasikan pemulihan sebelum deploy ulang.

## Otomasi deploy di VPS

Setelah perubahan script tersedia di branch `main`, jalankan di VPS:

```bash
cd /opt/rumbasha/backend
chmod +x scripts/deploy-production.sh
./scripts/deploy-production.sh
```

Script memerlukan working tree bersih dan branch `main`, menarik perubahan
dengan `--ff-only`, membuat backup production satu kali sebelum pull, build
image, menjalankan migration sebelum backend diganti, menunggu healthcheck
container, lalu memeriksa `/health`. Jika backup gagal, deployment berhenti
sebelum pull/build/migration. Jika migration gagal, script berhenti tanpa
rollback. Timeout healthcheck default 60 detik dan dapat diubah, misalnya:

```bash
HEALTH_CHECK_TIMEOUT=120 ./scripts/deploy-production.sh
```

Script tidak menampilkan nilai `.env`, membuang perubahan lokal, menghapus
volume, atau menjalankan `docker compose down -v`.

Pada aktivasi pertama, script backup belum ada di checkout VPS. Ambil script
dari commit terbaru ke file sementara tanpa mengubah working tree, jalankan
backup terhadap source yang sedang aktif, lalu lanjutkan deployment manual.
Jangan jalankan deploy otomatis pada aktivasi pertama ini karena backup sudah
dilakukan sekali:

```bash
cd /opt/rumbasha/backend
git status
git fetch origin main
backup_script="$(mktemp /tmp/rumbasha-backup-production.XXXXXX.sh)"
trap 'rm -f -- "$backup_script"' EXIT
git show FETCH_HEAD:scripts/backup-production.sh > "$backup_script"
chmod 700 "$backup_script"
sudo bash "$backup_script"
git pull --ff-only origin main
docker compose build backend
docker compose --profile tools run --rm migrate
docker compose up -d backend
```

Jika backup gagal, shell berhenti dan membersihkan file sementara tanpa
melanjutkan ke `git pull`. Pada deployment berikutnya, setelah script tersedia
di checkout, gunakan deploy otomatis seperti biasa.
