# Backup dan Restore Production Rumbasha

Panduan ini berlaku untuk project `/opt/rumbasha/backend` di Ubuntu 24.04.
Backup lokal VPS disimpan di `/opt/rumbasha/backups`; tidak ada backup yang
dikirim ke layanan eksternal. Jalankan backup dan restore sebagai `root`.

## Isi dan kebijakan backup

Setiap backup tervalidasi memiliki struktur berikut:

```text
/opt/rumbasha/backups/version-N/
├── source-code.tar.gz
├── database.dump
├── storage.tar.gz
└── backup-info.txt
```

- `source-code.tar.gz` dibuat dari commit Git aktif. `git archive` tidak
  menyertakan `.git`, `.env`, atau file yang tidak dilacak; preflight menolak
  file secret atau keluaran runtime yang terlanjur dilacak Git. `.env.example`
  tetap termasuk.
- `database.dump` berisi database yang dikonfigurasi untuk service `postgres`,
  dibuat dengan `pg_dump -Fc`. Password tidak ditulis ke file sementara atau
  log.
- `storage.tar.gz` mencadangkan isi `/app/storage` dari mount storage aktual.
  Saat transisi satu kali, script menerima hanya named volume lama
  `backend_backend_storage`; setelah deployment, script menerima bind mount
  hanya jika sumbernya resolve tepat ke `/opt/rumbasha/storage`. Mount lain
  ditolak. Storage kosong tetap valid dan menghasilkan arsip tar yang
  tervalidasi. Volume log tidak dicadangkan.
- `backup-info.txt` mencatat versi, waktu Asia/Jakarta, project, branch/commit,
  versi PostgreSQL, ukuran file, dan hasil validasi—tanpa credential.

Nomor versi meningkat dari nomor `version-N` tertinggi yang sudah ada, termasuk
folder versi tidak valid, agar nomor tidak dipakai ulang. Proses menulis ke
folder staging tersembunyi; folder versi final hanya dibuat setelah ketiga
arsip berhasil divalidasi. Hanya backup dengan penanda format script dan
validasi lulus yang dihitung untuk retention. Setelah backup baru valid,
script mempertahankan maksimal tiga backup valid; folder lain yang bukan hasil
script tidak dihapus.

Folder backup dan file baru masing-masing memakai permission `700` dan `600`.
Script memakai `flock`, sehingga dua backup bersamaan ditolak. Jika proses gagal,
folder staging miliknya dibersihkan dan backup lama tidak dihapus.

## Menjalankan backup manual

```bash
cd /opt/rumbasha/backend
sudo bash ./scripts/backup-production.sh
```

Script mensyaratkan working tree bersih, branch `main`, Compose services
`backend`, `postgres`, dan `migrate`, serta container backend dan PostgreSQL
berstatus healthy. Preflight menggunakan `docker compose config --quiet` agar
konfigurasi diperiksa tanpa mencetak environment berisi secret. Script membaca
mount aktual container backend: selama transisi, hanya named volume
`backend_backend_storage` yang diizinkan; sesudahnya, bind mount harus bersumber
dari `/opt/rumbasha/storage` dan menuju `/app/storage`. Direktori storage boleh
kosong. Backup hanya mengarsipkan mount aktual dan tidak memindahkan data
antar-mount.

### Transisi satu kali dari named volume

Container backend yang masih berjalan dapat memakai named volume lama,
sementara `docker-compose.yml` sudah menetapkan bind mount host. Sebelum
deployment, backup akan mencadangkan isi named volume yang benar-benar sedang
terpasang. Untuk kondisi transisi yang dikonfirmasi saat ini, named volume
`backend_backend_storage` dan `/opt/rumbasha/storage` sama-sama kosong, jadi
tidak ada file yang perlu disalin. Arsip storage kosong tetap valid.

Deployment kemudian membuat ulang backend dengan bind mount baru. Jangan
menghapus atau prune named volume lama; biarkan tersedia sebagai cadangan
selama verifikasi. Jika salah satu lokasi ternyata berisi file, hentikan
transisi otomatis dan ikuti prosedur migrasi data yang disetujui di
`DEPLOYMENT.md` sebelum mengganti mount.

Jika script gagal, jangan lanjutkan deployment. Baca pesan error, perbaiki
prasyarat, lalu jalankan ulang. Script tidak menjalankan migration, restore,
atau perubahan terhadap database/storage.

## Melihat dan memeriksa backup

Daftar direktori versi:

```bash
sudo find /opt/rumbasha/backups -mindepth 1 -maxdepth 1 -type d -name 'version-*' -printf '%f\n' | sort -V
```

Lihat metadata versi yang dipilih:

```bash
sudo cat /opt/rumbasha/backups/version-N/backup-info.txt
```

Ganti `version-N` dengan versi yang ingin diperiksa. Verifikasi daftar file
arsip:

```bash
sudo tar -tzf /opt/rumbasha/backups/version-N/source-code.tar.gz
sudo tar -tzf /opt/rumbasha/backups/version-N/storage.tar.gz
sudo docker compose -f /opt/rumbasha/backend/docker-compose.yml exec -T postgres pg_restore --list \
  < /opt/rumbasha/backups/version-N/database.dump
```

Jalankan `pg_restore --list` dari direktori project agar Compose menemukan
konfigurasi `.env` production tanpa menampilkan isinya:

```bash
cd /opt/rumbasha/backend
sudo docker compose exec -T postgres pg_restore --list \
  < /opt/rumbasha/backups/version-N/database.dump
```

## Restore

Restore production memerlukan maintenance window dan keputusan operator.
Jangan menimpa database production sebelum memastikan versi backup, target
database, dan dampaknya. Tidak tersedia script restore otomatis.

### 1. Periksa backup dan siapkan source di staging

```bash
BACKUP=/opt/rumbasha/backups/version-N
sudo cat "$BACKUP/backup-info.txt"
sudo tar -tzf "$BACKUP/source-code.tar.gz" | head -50
sudo tar -tzf "$BACKUP/storage.tar.gz" | head -50
cd /opt/rumbasha/backend
sudo docker compose exec -T postgres pg_restore --list < "$BACKUP/database.dump"
sudo install -d -m 700 "/opt/rumbasha/restore/version-N/source"
sudo tar -xzf "$BACKUP/source-code.tar.gz" -C "/opt/rumbasha/restore/version-N/source"
```

Source archive tidak memiliki `.git` atau `.env`. Jangan menimpa checkout
production sebelum menyusun rencana pemulihan. File `.env` harus tetap berasal
dari konfigurasi production yang dikelola terpisah. Cocokkan source dengan
`Git commit` di metadata sebelum membangun image.

### 2. Buat backup pengaman sebelum restore database

Jalankan backup production terkini:

```bash
cd /opt/rumbasha/backend
sudo bash ./scripts/backup-production.sh
```

Pastikan command selesai dengan `[SUCCESS]`. Jika gagal, hentikan proses restore.

### 3. Restore database dengan konfirmasi operator

Restore berikut mengganti object/data yang tercakup dalam dump pada database
production yang dikonfigurasi. Perintah `--clean --if-exists` bersifat
destruktif. Pastikan maintenance window aktif, backup pengaman tersedia, dan
dump sudah diperiksa sebelum mengetik frasa konfirmasi.

```bash
cd /opt/rumbasha/backend
BACKUP=/opt/rumbasha/backups/version-N
read -r -p "Ketik RESTORE version-N TO PRODUCTION untuk lanjut: " CONFIRM
if [ "$CONFIRM" != "RESTORE version-N TO PRODUCTION" ]; then
  echo "Restore dibatalkan."
  exit 1
fi
sudo docker compose stop backend
sudo docker compose exec -T postgres sh -eu -c \
  'PGPASSWORD="$POSTGRES_PASSWORD" exec pg_restore --no-password --clean --if-exists --no-owner --no-acl -U "$POSTGRES_USER" -d "$POSTGRES_DB"' \
  < "$BACKUP/database.dump"
```

Ganti kedua `version-N` dengan versi yang sama. Perintah tidak menghapus volume
atau membuat database baru. Jika restore gagal, jangan restart backend; simpan
error dan minta pemeriksaan operator database.

### 4. Restore storage

Production storage adalah bind mount host
`/opt/rumbasha/storage:/app/storage`; karena itu arsip dapat diekstrak langsung
ke direktori host. Validasi lalu ekstrak dahulu ke staging agar isi backup dapat
diperiksa sebelum menyentuh storage aktif:

```bash
cd /opt/rumbasha/backend
BACKUP=/opt/rumbasha/backups/version-N
RESTORE_STAGE=/opt/rumbasha/restore/version-N/storage
sudo tar -tzf "$BACKUP/storage.tar.gz" >/dev/null
sudo install -d -m 700 "$RESTORE_STAGE"
sudo tar -xzf "$BACKUP/storage.tar.gz" -C "$RESTORE_STAGE"
sudo find "$RESTORE_STAGE" -type f | wc -l
```

Tinjau versi, jumlah, dan file di staging terlebih dahulu. Setelah memastikan
target host benar dan membuat backup pengaman, terapkan isi arsip:

```bash
sudo test -d /opt/rumbasha/storage
sudo test ! -L /opt/rumbasha/storage
sudo tar -xzpf "$BACKUP/storage.tar.gz" -C /opt/rumbasha/storage
```

`-p` mempertahankan permission. Restore ini tidak menghapus file tambahan di
host, tetapi file dengan path yang sama akan ditimpa. Jika ingin menghindari
overwrite, hentikan dan bandingkan file di staging secara manual sebelum
mengekstrak. Pastikan ownership file tetap dapat dibaca/ditulis oleh user
aplikasi di container; jangan mengubah permission direktori project.

### 5. Verifikasi aplikasi dan mount aktif

Periksa mount container backend setelah deployment/restore:

```bash
cd /opt/rumbasha/backend
BACKEND_ID="$(docker compose ps -q backend)"
test -n "$BACKEND_ID"
docker inspect --format '{{range .Mounts}}{{if eq .Destination "/app/storage"}}type={{.Type}} name={{.Name}} source={{.Source}} destination={{.Destination}}{{end}}{{end}}' "$BACKEND_ID"
```

Setelah transisi selesai, hasil yang diharapkan adalah tipe `bind`, source
`/opt/rumbasha/storage`, dan destination `/app/storage`. Sebelum deployment,
tipe `volume` hanya dapat diterima bila namanya `backend_backend_storage`.
Jangan hapus volume lama sebagai bagian dari verifikasi.

Setelah source, database, dan storage dipulihkan serta source sudah dibangun
sesuai prosedur operator:

```bash
cd /opt/rumbasha/backend
sudo docker compose ps
sudo docker compose logs --tail=100 postgres
sudo docker compose logs --tail=100 backend
curl -i http://localhost:8080/health
```

Pastikan service healthy, health endpoint membalas `HTTP 200`, dan lakukan
pemeriksaan aplikasi pada file upload serta fungsi database yang relevan.
Jangan menjalankan migration secara otomatis sebagai bagian dari restore.

## Integrasi deployment

`scripts/deploy-production.sh` menjalankan backup satu kali setelah memeriksa
branch dan working tree, tetapi sebelum `git pull`, build, migration, atau
recreate backend. Jika backup gagal, deployment berhenti. Jika langkah
deployment berikutnya gagal, backup yang sudah dipublikasikan tetap tersedia.
Jangan jalankan backup manual lalu deploy script dalam proses yang sama karena
akan menghasilkan backup duplikat.

Pada aktivasi pertama, script backup belum ada di checkout VPS. Ikuti prosedur
bootstrap pertama di `DEPLOYMENT.md`: ambil script dari `FETCH_HEAD` ke file
sementara tanpa mengubah working tree, jalankan backup terhadap source aktif,
lalu selesaikan deployment secara manual agar backup tidak berjalan dua kali.
Untuk deployment berikutnya, script deploy menjalankan backup sekali sebelum
`git pull`, build, migration, dan restart backend.

## Batas perlindungan

Backup di `/opt/rumbasha/backups` berada pada VPS yang sama dengan aplikasi.
Kerusakan, kehilangan, atau akses tidak sah pada VPS dapat menghilangkan backup
dan production sekaligus. Backup ini bukan pengganti backup off-site. Salinan
off-site harus dirancang dan diamankan terpisah; script ini sengaja tidak
mengunggah data ke layanan eksternal.
