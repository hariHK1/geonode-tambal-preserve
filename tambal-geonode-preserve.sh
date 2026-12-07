#!/usr/bin/env bash
# Tambal GeoNode untuk GeoMDB di SEMUA kontainer GeoNode pada server Docker (django, celery, ...).
#
#   ./tambal-geonode-preserve.sh                  # menu tugas (versi GeoNode terdeteksi otomatis; nomor sama di 4.x & 5.x)
#   ./tambal-geonode-preserve.sh cek-semua        # menu 1: status tambalan + celah keamanan + konfigurasi server
#   ./tambal-geonode-preserve.sh cek              # status tambalan tiap kontainer, tidak mengubah apa pun
#   ./tambal-geonode-preserve.sh tambal           # tambalan GeoMDB (preserve)
#   ./tambal-geonode-preserve.sh tambal-unggah    # tambalan unggah metadata UI (termasuk tambalan GeoMDB; GeoNode 5.x)
#   ./tambal-geonode-preserve.sh pulihkan-unggah  # lepas tambalan unggah metadata; tambalan GeoMDB tetap
#   ./tambal-geonode-preserve.sh tambal-mdb       # tambalan CSW ISO 19115-3 / MDB (GeoNode 5.x; pip saxonche, perlu internet)
#   ./tambal-geonode-preserve.sh pulihkan-mdb     # lepas tambalan CSW ISO 19115-3
#   ./tambal-geonode-preserve.sh cek-aman         # celah keamanan: kode GeoNode (K1..K6), Django + versi/konfigurasi GeoServer, nginx & PostgreSQL
#   ./tambal-geonode-preserve.sh tambal-aman      # tambalan keamanan kode GeoNode 4.x – 5.1.x (hanya kode yang rentan) + Django
#   ./tambal-geonode-preserve.sh pulihkan-aman    # lepas tambalan keamanan
#   ./tambal-geonode-preserve.sh perketat         # perketat konfigurasi Docker (image GeoServer/nginx/PostgreSQL, mitigasi, port, CSRF, pendaftaran)
#   ./tambal-geonode-preserve.sh kembalikan       # batalkan "perketat" (image PostgreSQL pengganti tetap dipakai)
#   PERKETAT_HANYA=image-db ./tambal-geonode-preserve.sh perketat -y   # hanya pilihan tertentu (lihat fungsi pilih)
#   ./tambal-geonode-preserve.sh uji-aman         # uji keamanan: simulasi serangan K1..K6 ke server ini (lalu dibersihkan)
#   ./tambal-geonode-preserve.sh pulihkan         # kembalikan kode asli GeoNode (lepas semua tambalan)
#   ./tambal-geonode-preserve.sh upgrade          # upgrade GeoNode 4.4.x -> 5.1.1 (menu 6; selalu bertanya, backup dulu)
#   ./tambal-geonode-preserve.sh rollback-upgrade # kembali ke 4.x dari backup upgrade (volume dipulihkan)
#   tambahkan -y untuk melewati konfirmasi mulai ulang
#   KONTAINER="django4geonode celery4geonode" ./tambal-geonode-preserve.sh cek   # pilih kontainer sendiri
#
# Tambalan tersimpan di dalam kontainer: hilang bila kontainer DIBUAT ULANG (upgrade image, "docker compose
# up" dengan image baru). Jalankan "cek" setelah setiap upgrade dan pasang lagi bila perlu.
set -uo pipefail

DIR=$(cd "$(dirname "$0")" && pwd)
PENAMBAL="$DIR/tambal_preserve.py"
MODUL="$DIR/geomdb_unggah.py"
MODUL_KONTAINER=/tmp/geomdb_unggah.py
MODUL_MDB="$DIR/geomdb_mdb.py"
XSLT_MDB="$DIR/xslt-mdb"
MODUL_MDB_KONTAINER=/tmp/geomdb_mdb.py
XSLT_KONTAINER=/tmp/geomdb_xslt
MODUL_AMAN="$DIR/geomdb_aman.py"
MODUL_AMAN_KONTAINER=/tmp/geomdb_aman.py
AKSI=${1:-}
YA=${2:-}

major_geonode() {  # $1 = kontainer django → angka mayor GeoNode (4/5), atau kosong
  docker exec "$1" sh -c 'python3 -c "import geonode;print(geonode.__version__[0])" 2>/dev/null || python -c "import geonode;print(geonode.__version__[0])" 2>/dev/null' </dev/null 2>/dev/null | tr -dc '0-9' | head -c1
}

deteksi_versi_major() {  # cetak angka mayor GeoNode (4/5) dari kontainer django yang berjalan, atau kosong
  command -v docker >/dev/null 2>&1 || return 0
  local n v
  for n in $(docker ps --format '{{.Names}}' 2>/dev/null); do
    case "$n" in *django*) ;; *) continue ;; esac
    v=$(major_geonode "$n")
    [ -n "$v" ] && { echo "$v"; return 0; }
  done
}

# File .env Docker: baca/tulis satu kunci tanpa sed (nilai bisa berisi / & \ $ dan karakter lain).
env_mentah() { grep -m1 "^$2=" "$1" 2>/dev/null | cut -d= -f2-; }  # nilai apa adanya (termasuk tanda kutip)
env_nilai() { env_mentah "$1" "$2" | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'\$/\1/"; }  # tanpa kutip pembungkus
env_ada() { grep -q "^$2=" "$1" 2>/dev/null; }
env_set() {  # $1 = file, $2 = kunci, $3 = nilai mentah: ganti semua baris kunci itu, atau tambahkan di akhir
  NILAI_ENV=$3 awk -v k="$2" 'BEGIN {n = ENVIRON["NILAI_ENV"]}
    index($0, k "=") == 1 {print k "=" n; s = 1; next} {print} END {if (!s) print k "=" n}' "$1" > "$1.tmp-geomdb" \
    && cat "$1.tmp-geomdb" > "$1" && rm -f "$1.tmp-geomdb"
}

konfirmasi() {  # $1 = pertanyaan, $2 = bawaan y/n → 0 bila ya. SELALU ditanya, juga dengan -y (upgrade & rollback)
  local j
  read -r -p "$1 [$([ "$2" = y ] && echo Y/n || echo y/N)] " j || { echo; return 1; }
  [[ "${j:-$2}" =~ ^[yY]$ ]]
}

# Upgrade otomatis GeoNode 4.4.x → 5.1.1 (menu 6 di 4.x; fungsi lengkapnya di upgrade_geonode). Jalur catatan
# upgrade terakhir disimpan di $PENUNJUK_UPGRADE supaya rollback tetap bisa walau GeoNode sedang mati.
VERSI_UPGRADE=5.1.1
PENUNJUK_UPGRADE="${HOME:-/root}/.geomdb-upgrade-terakhir"
upgrade_status() { local st; st=$(cat "$PENUNJUK_UPGRADE" 2>/dev/null); [ -n "$st" ] && [ -f "$st" ] && echo "$st"; }
upgrade_bisa_rollback() {  # 0 bila ada backup upgrade lengkap yang belum di-rollback
  local st; st=$(upgrade_status) || return 1
  case "$(env_nilai "$st" STATUS)" in cadangan|berjalan|selesai) return 0 ;; esac
  return 1
}

VERSI_GN=""  # mayor GeoNode server ini (4/5): terdeteksi otomatis, atau dipilih bila tidak terdeteksi

# Menu bernomor SAMA untuk GeoNode 4.x dan 5.x, disusun per tugas. Yang khusus 5.x tetap tampil (diberi tanda)
# supaya nomornya tidak bergeser antarversi; perintah baris (cek, tambal-aman, perketat, ...) tidak berubah.
# Menu 3 (amankan) = tambal-aman lalu perketat; keduanya tetap bisa dijalankan sendiri lewat perintah baris.
menu_utama() {
  local pilih
  cat <<TEKS

GeoNode ${VERSI_GN}.x - pilih tugas:
  1) Cek semuanya          status patch, celah keamanan & konfigurasi server (tidak mengubah apa pun)
  2) Patch metadata        upload metadata UI, GeoMDB (preserve), CSW ISO 19115-3
  3) Amankan server        patch kode rentan + Django, lalu hardening Docker (hanya butir yang masih terbuka)
  4) Uji keamanan          simulasi serangan & berbagi pakai, lalu dibersihkan
  5) Uninstall / rollback  uninstall patch, rollback konfigurasi Docker, restore kode asli
TEKS
  local enam=""  # menu 6: upgrade (di 4.x), atau rollback upgrade (di 5.x, hanya bila ada backup upgrade alat ini)
  if [ "$VERSI_GN" = 4 ]; then
    enam=upgrade; echo "  6) Upgrade ke 5.x        otomatis ke GeoNode $VERSI_UPGRADE, dengan konfirmasi; data di-backup dulu"
  elif upgrade_bisa_rollback; then
    enam=rollback; echo "  6) Rollback upgrade      kembali ke GeoNode 4.x dari backup upgrade ($(env_nilai "$(upgrade_status)" WAKTU))"
  fi
  echo "  0) Keluar"
  read -r -p "Pilih [1]: " pilih
  case "${pilih:-1}" in
    1) AKSI=cek-semua ;;
    2) menu_metadata ;;
    3) AKSI=amankan ;;
    4) AKSI=uji-aman ;;
    5) menu_lepas ;;
    6) case "$enam" in
         upgrade) menu_upgrade ;;
         rollback) AKSI=rollback-upgrade ;;
         *) echo "Pilihan tidak dikenal: $pilih"; exit 1 ;;
       esac ;;
    0) exit 0 ;;
    *) echo "Pilihan tidak dikenal: $pilih"; exit 1 ;;
  esac
}

menu_upgrade() {  # menu 6 (GeoNode 4.x)
  local pilih
  cat <<TEKS

Upgrade GeoNode 4.x -> $VERSI_UPGRADE:
  1) Jalankan upgrade        5 tahap, berhenti untuk konfirmasi; folder 4.x tidak diubah, data di-backup dulu
  2) Panduan langkah manual  tampilkan perintahnya saja (tidak mengubah apa pun)
TEKS
  upgrade_bisa_rollback && echo "  3) Rollback upgrade        kembali ke 4.x dari backup upgrade ($(env_nilai "$(upgrade_status)" WAKTU))"
  echo "  0) Kembali"
  read -r -p "Pilih: " pilih
  case "$pilih" in
    1) AKSI=upgrade ;;
    2) AKSI=panduan-upgrade ;;
    3) if upgrade_bisa_rollback; then AKSI=rollback-upgrade; else echo "Pilihan tidak dikenal: $pilih"; exit 1; fi ;;
    0|"") menu_utama ;;
    *) echo "Pilihan tidak dikenal: $pilih"; exit 1 ;;
  esac
}

hanya_5x() {  # $1 = aksi → AKSI, atau kembali ke menu utama bila server GeoNode 4.x
  if [ "$VERSI_GN" = 4 ]; then echo "Hanya untuk GeoNode 5.x."; menu_utama; else AKSI=$1; fi
}

menu_metadata() {  # menu 2
  local pilih d1="DISARANKAN: XML dari Edit > Upload Metadata tersaji LENGKAP di CSW, termasuk (2)"
  local d3="opsional; perlu internet untuk saxonche"
  [ "$VERSI_GN" = 4 ] && { d1="(hanya GeoNode 5.x)"; d3=$d1; }
  cat <<TEKS

Patch metadata:
  1) Upload metadata UI      $d1
  2) GeoMDB (preserve) saja  cukup untuk "Kirim ke GeoNode" dari plugin QGIS GeoMDB
  3) CSW ISO 19115-3 (MDB)   $d3
  0) Kembali
TEKS
  read -r -p "Pilih: " pilih
  case "$pilih" in
    1) hanya_5x tambal-unggah ;;
    2) AKSI=tambal ;;
    3) hanya_5x tambal-mdb ;;
    0|"") menu_utama ;;
    *) echo "Pilihan tidak dikenal: $pilih"; exit 1 ;;
  esac
}

menu_lepas() {  # menu 5
  local pilih x=""
  [ "$VERSI_GN" = 4 ] && x=" - hanya GeoNode 5.x"
  cat <<TEKS

Uninstall / rollback:
  1) Uninstall patch upload metadata (GeoMDB/preserve tetap)$x
  2) Uninstall patch CSW ISO 19115-3$x
  3) Uninstall patch keamanan (kode asli & versi Django)
  4) Rollback konfigurasi Docker (batalkan hardening; image PostgreSQL pengganti tetap)
  5) Restore kode asli GeoNode (uninstall SEMUA patch kode)
  0) Kembali
TEKS
  read -r -p "Pilih: " pilih
  case "$pilih" in
    1) hanya_5x pulihkan-unggah ;;
    2) hanya_5x pulihkan-mdb ;;
    3) AKSI=pulihkan-aman ;;
    4) AKSI=kembalikan ;;
    5) AKSI=pulihkan ;;
    0|"") menu_utama ;;
    *) echo "Pilihan tidak dikenal: $pilih"; exit 1 ;;
  esac
}

panduan_upgrade() {
  cat <<'TEKS'
Upgrade GeoNode 4.4.x -> 5.1.x (ringkas; langkah lengkap di README bagian "Upgrade GeoNode 4.x ke 5.x")
Otomatis dengan konfirmasi di tiap tahap: menu 6 → 1, atau ./tambal-geonode-preserve.sh upgrade

  1. Backup: pg_dumpall + volume data GeoServer (<project>-gsdatadir), statics, data, serta .env & file compose.
  2. docker compose down   (TANPA -v; volume tetap dipakai ulang)
  3. Ambil sumber GeoNode 5.1.1 di folder baru. Buat .env baru (create-envfile.py) dengan RAHASIA YANG SAMA:
     ADMIN_PASSWORD, GEOSERVER_ADMIN_PASSWORD, POSTGRES_PASSWORD, GEONODE_DATABASE_PASSWORD,
     GEONODE_GEODATABASE_PASSWORD, SECRET_KEY, OAUTH2_CLIENT_ID/SECRET. Samakan COMPOSE_PROJECT_NAME & SITEURL.
     RabbitMQ -> Redis:  BROKER_URL=redis://redis:6379/0   CELERY_RESULT_BACKEND=redis://redis:6379/1
  4. docker compose up -d   (migrasi database berjalan otomatis; pantau: docker logs -f django<...>)
  5. Tambah aturan /rest/crs di <data dir GeoServer>/security/rest.properties (sebelum baris ROLE_ADMINISTRATOR):
       /rest/crs;GET=IS_AUTHENTICATED_FULLY
       /rest/crs/**;GET=IS_AUTHENTICATED_FULLY
     lalu restart container geoserver. Tanpa ini user non-admin bisa 403 saat memilih CRS.
  6. Pasang lagi patch GeoMDB (menu 2 & 3) — container baru tidak membawa patch lama.
     GeoNode 4.0-4.3: naik dulu ke 4.4.4 sebelum ke 5.x.

Teruji: 4.4.4 -> 5.1.1 di tempat, 90 migrasi OK, seluruh dataset/gaya/keyword/user terbawa, WMS/WFS/CSW jalan.
Selalu backup database & folder data GeoServer sebelum upgrade.
TEKS
}

menu() {  # versi GeoNode terdeteksi otomatis (ditanya hanya bila tidak terdeteksi), lalu menu tugas
  local vpil
  VERSI_GN=$(deteksi_versi_major)
  echo "Patch GeoNode untuk GeoMDB"
  if [ -n "$VERSI_GN" ]; then
    echo "(terdeteksi GeoNode ${VERSI_GN}.x sedang berjalan)"
  else
    echo
    echo "Versi GeoNode tidak terdeteksi. Pilih versi server:"
    echo "  1) GeoNode 4.x"
    echo "  2) GeoNode 5.x"
    echo "  0) Keluar"
    read -r -p "Versi [2]: " vpil
    case "${vpil:-2}" in
      1) VERSI_GN=4 ;;
      2) VERSI_GN=5 ;;
      0) exit 0 ;;
      *) echo "Pilihan tidak dikenal: $vpil"; exit 1 ;;
    esac
  fi
  [ "$VERSI_GN" = 4 ] || VERSI_GN=5
  menu_utama
  echo
}

if [ -z "$AKSI" ]; then
  if [ -t 0 ]; then menu; else AKSI=cek; fi
fi
case "$AKSI" in
  cek|cek-semua|tambal|tambal-unggah|pulihkan-unggah|tambal-mdb|pulihkan-mdb|cek-aman|tambal-aman|amankan|pulihkan-aman|uji-aman|perketat|kembalikan|pulihkan|panduan-upgrade|upgrade|rollback-upgrade) ;;
  *) echo "pemakaian: $0 [cek|cek-semua|tambal|tambal-unggah|tambal-mdb|pulihkan-unggah|pulihkan-mdb|cek-aman|tambal-aman|amankan|pulihkan-aman|uji-aman|perketat|kembalikan|pulihkan|upgrade|rollback-upgrade|panduan-upgrade] [-y]"; exit 1 ;;
esac
if [ "$AKSI" = panduan-upgrade ]; then panduan_upgrade; exit 0; fi
# Aksi untuk penambal Python di tiap kontainer: cek-semua (menu 1) = cek + konfigurasi server; amankan (menu 3) =
# tambal-aman (tahap 1) lalu perketat (tahap 2, di akhir skrip).
AKSI_PENAMBAL=$AKSI
case "$AKSI" in cek-semua) AKSI_PENAMBAL=cek ;; amankan) AKSI_PENAMBAL=tambal-aman ;; esac
command -v docker >/dev/null 2>&1 || { echo "ERROR: perintah docker tidak ditemukan. Untuk GeoNode tanpa Docker:"
                                       echo "       python $PENAMBAL $AKSI   (di virtualenv GeoNode)"; exit 1; }
[ -f "$PENAMBAL" ] || { echo "ERROR: $PENAMBAL tidak ditemukan (letakkan di folder yang sama)."; exit 1; }
if [ ! -f "$MODUL" ]; then
  if [ "$AKSI" = tambal-unggah ]; then
    echo "ERROR: $MODUL tidak ditemukan (letakkan di folder yang sama)."; exit 1
  fi
  MODUL=""
fi
if [ ! -f "$MODUL_MDB" ] || [ ! -d "$XSLT_MDB" ]; then
  if [ "$AKSI" = tambal-mdb ]; then
    echo "ERROR: $MODUL_MDB atau folder $XSLT_MDB tidak ditemukan (letakkan di folder yang sama)."; exit 1
  fi
  MODUL_MDB=""
fi
if [ ! -f "$MODUL_AMAN" ]; then
  if [ "$AKSI_PENAMBAL" = tambal-aman ]; then
    echo "ERROR: $MODUL_AMAN tidak ditemukan (letakkan di folder yang sama)."; exit 1
  fi
  MODUL_AMAN=""
fi

python_kontainer() {  # jalur python di kontainer, kosong bila tidak ada
  docker exec "$1" sh -c 'command -v python3 || command -v python' 2>/dev/null | head -n1
}

memuat_geonode() {  # kontainer punya paket geonode?
  local py
  py=$(python_kontainer "$1")
  [ -n "$py" ] && docker exec "$1" "$py" -c \
    'import importlib.util, sys; sys.exit(0 if importlib.util.find_spec("geonode") else 1)' >/dev/null 2>&1
}

if [ -n "${KONTAINER:-}" ]; then
  read -r -a DAFTAR <<< "$KONTAINER"
else
  DAFTAR=()
  while read -r nama; do
    [ -n "$nama" ] && memuat_geonode "$nama" && DAFTAR+=("$nama")
  done < <(docker ps --format '{{.Names}}')
fi
if [ ${#DAFTAR[@]} -eq 0 ] && [ "$AKSI" != rollback-upgrade ]; then  # rollback: GeoNode boleh mati
  echo "Tidak ada container GeoNode yang sedang berjalan. Pilih manual dengan KONTAINER=\"nama1 nama2\"."
  exit 1
fi

kode_lebih_baru() {  # berkas kode di kontainer diubah SETELAH kontainer dimulai → proses masih memakai kode lama
  local mulai ubah
  mulai=$(date -d "$(docker inspect -f '{{.State.StartedAt}}' "$1" 2>/dev/null)" +%s 2>/dev/null) || return 1
  ubah=$(docker exec "$1" stat -c %Y "$2" 2>/dev/null) || return 1
  [ -n "$mulai" ] && [ -n "$ubah" ] && [ "$ubah" -gt "$mulai" ]
}

versi_lt() {  # $1 < $2 (urutan versi)
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1)" = "$1" ]
}

# Tampilan "sedang proses" untuk langkah yang lama (unduh image, cadangan, menunggu layanan): waktu berjalan ditulis
# ke stderr (stdout pemanggil bisa sedang ditangkap) supaya tidak terlihat macet. Di terminal baris diperbarui tiap
# detik; tanpa terminal (log) hanya baris awal dan akhir.
_waktu() { printf '%dm%02ds' $(($1 / 60)) $(($1 % 60)); }

proses() {  # $1 = pesan, sisanya = perintah → dijalankan sambil menampilkan waktu berjalan; keluarannya disimpan dan
            # 5 baris terakhir ditampilkan bila gagal. Kode keluar = kode perintah.
  local pesan=$1 log pid kode mulai=$SECONDS; shift
  log=$(mktemp)
  "$@" >"$log" 2>&1 </dev/null &
  pid=$!
  [ -t 2 ] || printf '  %s ...\n' "$pesan" >&2
  while kill -0 "$pid" 2>/dev/null; do
    [ -t 2 ] && printf '\r  %s ... %s ' "$pesan" "$(_waktu $((SECONDS - mulai)))" >&2
    sleep 1
  done
  wait "$pid"; kode=$?
  if [ $kode -eq 0 ]; then
    printf '\r  %s ... selesai (%s)\n' "$pesan" "$(_waktu $((SECONDS - mulai)))" >&2
  else
    printf '\r  %s ... GAGAL (%s)\n' "$pesan" "$(_waktu $((SECONDS - mulai)))" >&2
    tail -n 5 "$log" | sed 's/^/    /' >&2
  fi
  rm -f "$log"
  return $kode
}

tunggu_sampai() {  # $1 = pesan, $2 = batas detik, $3 = jeda detik, sisanya = perintah cek (0 = siap) → 0 bila siap
  local pesan=$1 batas=$2 jeda=$3 mulai=$SECONDS t awal=1; shift 3
  until "$@"; do
    t=$((SECONDS - mulai))
    if [ $t -ge "$batas" ]; then printf '\r  %s ... belum juga setelah %s\n' "$pesan" "$(_waktu $t)" >&2; return 1; fi
    if [ -t 2 ]; then printf '\r  %s ... %s ' "$pesan" "$(_waktu $t)" >&2
    elif [ $awal = 1 ]; then printf '  %s ...\n' "$pesan" >&2; fi
    awal=0; sleep "$jeda"
  done
  [ $awal = 0 ] && printf '\r  %s ... siap (%s)\n' "$pesan" "$(_waktu $((SECONDS - mulai)))" >&2  # langsung siap: diam
  return 0
}

siapkan_alpine() {  # image alpine dipakai untuk cadangan & menyunting volume; unduh dulu (dengan tampilan) bila belum ada
  docker image inspect alpine >/dev/null 2>&1 || proses "Download image alpine (untuk backup)" docker pull -q alpine
}

kontainer_sehat() { [ "$(docker inspect -f '{{.State.Health.Status}}' "$1" 2>/dev/null)" = healthy ]; }

# Advisory GeoServer 23-11-2026 (GHSA-hgm3-wq4h-8vvq, -39mw-5chv-jh47, -rv5g-g2r9-58rj, -9wf2-fcgq-vxhq, dll.):
# dirangkai menjadi eksekusi kode tanpa login. Diperbaiki di 2.27.7 / 2.28.6 / 3.0.2.
gs_rantai_rce() {  # $1 = versi GeoServer → 0 bila terdampak
  local v=$1
  versi_lt "$v" 2.27.7 || { ! versi_lt "$v" 2.28.0 && versi_lt "$v" 2.28.6; } \
    || { ! versi_lt "$v" 3.0.0 && versi_lt "$v" 3.0.2; }
}

# Celah GeoServer yang sudah dieksploitasi di internet (advisory GeoServer / katalog KEV CISA) atau bisa dirangkai
# menjadi eksekusi kode tanpa login.
celah_geoserver() {  # $1 = versi x.y.z → daftar celah, satu per baris
  local v=$1
  if versi_lt "$v" 2.23.6 || { ! versi_lt "$v" 2.24.0 && versi_lt "$v" 2.24.4; } \
     || { ! versi_lt "$v" 2.25.0 && versi_lt "$v" 2.25.2; }; then
    echo "CVE-2024-36401 - eksekusi kode jarak jauh tanpa login (KEV)"
  fi
  if versi_lt "$v" 2.25.6 || { ! versi_lt "$v" 2.26.0 && versi_lt "$v" 2.26.2; }; then
    echo "CVE-2025-58360 - XXE tanpa login lewat WMS GetMap (KEV)"
  fi
  if versi_lt "$v" 2.27.6 || { ! versi_lt "$v" 2.28.0 && versi_lt "$v" 2.28.5; } \
     || { ! versi_lt "$v" 3.0.0 && versi_lt "$v" 3.0.1; }; then
    echo "GHSA-mqjf-5f49-2fjh - injeksi SQL jsonArrayContains, bisa berujung RCE (Agustus 2026, dieksploitasi)"
  fi
  if gs_rantai_rce "$v"; then
    echo "advisory 23-11-2026 (GHSA-hgm3-wq4h-8vvq dkk.) - rantai eksekusi kode tanpa login (baca file lewat WFS GetFeatureById, session admin palsu lewat remember-me, deserialisasi JDBC)"
  fi
}

java_geoserver() {  # argumen proses Java GeoServer yang sedang berjalan (lebih pasti daripada variabel lingkungan)
  docker exec "$1" sh -c 'for p in /proc/[0-9]*/cmdline; do tr "\0" " " < "$p" 2>/dev/null; echo; done | grep -m1 -E "(^| )[^ ]*java "' 2>/dev/null
}

# Minor PostgreSQL terbaru per seri utama (rilis keamanan 2026-11-12: 52 CVE, a.l. CVE-2026-6460 RCE terautentikasi
# CVSS 8.8, PostGREShell CVE-2026-6471). Seri <= 14 sudah END-OF-LIFE. PERBARUI daftar ini saat ada rilis baru.
pg_terbaru() { case "$1" in 15) echo 15.20 ;; 16) echo 16.16 ;; 17) echo 17.12 ;; 18) echo 18.7 ;; *) echo "" ;; esac; }

pg_q() {  # $1 = kontainer db, $2 = database, $3 = SQL -> hasil (-tA), sebagai POSTGRES_USER kontainer
  docker exec "$1" sh -c 'psql -U "${POSTGRES_USER:-postgres}" -d "$0" -tAc "$1"' "$2" "$3" </dev/null 2>/dev/null
}

pg_versi() { docker exec "$1" postgres --version </dev/null 2>/dev/null | grep -oE '[0-9]+\.[0-9]+' | head -n1; }

pg_siap_sekarang() { docker exec "$1" pg_isready -q </dev/null >/dev/null 2>&1; }
pg_siap() { tunggu_sampai "Menunggu PostgreSQL ($1) siap" 180 2 pg_siap_sekarang "$1"; }

# Image resmi pengganti kontainer db: postgis/postgis dengan seri PostgreSQL dan minor PostGIS yang sama, varian Alpine.
# Hanya bila image sekarang juga Alpine (musl): pindah musl <-> glibc mengubah urutan collation sehingga indeks teks bisa
# rusak tanpa peringatan. Mencetak "image versi" bila kandidat lebih baru, kosong bila tidak ada.
pg_image_pengganti() {  # $1 = kontainer db
  local db=$1 img v pgis cand cv
  img=$(docker inspect -f '{{.Config.Image}}' "$db")
  [ "$(docker exec "$db" sh -c '. /etc/os-release 2>/dev/null; echo "$ID"' </dev/null 2>/dev/null)" = alpine ] || return 0
  v=$(pg_versi "$db")
  pgis=$(pg_q "$db" postgres "SELECT default_version FROM pg_available_extensions WHERE name = 'postgis'" | grep -oE '^[0-9]+\.[0-9]+')
  [ -n "$v" ] && [ -n "$pgis" ] || return 0
  cand="postgis/postgis:${v%%.*}-$pgis-alpine"
  [ "$img" = "$cand" ] && return 0
  proses "Download image $cand (untuk membandingkan versi PostgreSQL)" docker pull -q "$cand" || return 0
  cv=$(docker run --rm --entrypoint postgres "$cand" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+' | head -n1)
  [ -n "$cv" ] && versi_lt "$v" "$cv" && echo "$cand $cv"
  return 0
}

# Versi ekstensi PostGIS di katalog vs versi bawaan image: "lebih-baru" (katalog lebih baru = image DB kembali ke versi
# lama, mis. sesudah upgrade GeoNode mengganti compose), "tertinggal" (belum di-UPDATE), atau kosong (cocok).
pg_status_ekstensi() {  # $1 = kontainer db
  local c=$1 dbn r st=""
  for dbn in $(pg_q "$c" postgres "SELECT datname FROM pg_database WHERE datallowconn AND datname <> 'template0'"); do
    for r in $(pg_q "$c" "$dbn" "SELECT e.extversion || '|' || a.default_version FROM pg_extension e JOIN pg_available_extensions a ON a.name = e.extname WHERE e.extname LIKE 'postgis%' AND e.extversion <> a.default_version"); do
      if versi_lt "${r#*|}" "${r%%|*}"; then st=lebih-baru; elif [ "$st" != lebih-baru ]; then st=tertinggal; fi
    done
  done
  echo "$st"
}

pg_perbarui_ekstensi() {  # $1 = kontainer db: ALTER EXTENSION ... UPDATE untuk ekstensi postgis* yang tertinggal dari image
  local c=$1 dbn e n=0 g=0
  for dbn in $(pg_q "$c" postgres "SELECT datname FROM pg_database WHERE datallowconn AND datname <> 'template0'"); do
    for e in $(pg_q "$c" "$dbn" "SELECT e.extname FROM pg_extension e JOIN pg_available_extensions a ON a.name = e.extname WHERE e.extname LIKE 'postgis%' AND e.extversion <> a.default_version ORDER BY (e.extname <> 'postgis'), e.extname"); do
      if docker exec "$c" sh -c 'psql -U "${POSTGRES_USER:-postgres}" -d "$0" -v ON_ERROR_STOP=1 -qtAc "ALTER EXTENSION $1 UPDATE"' "$dbn" "$e" </dev/null >/dev/null 2>&1; then
        n=$((n + 1))
      else
        g=$((g + 1)); echo "  GAGAL: ekstensi $e di database $dbn - jalankan manual: ALTER EXTENSION $e UPDATE;"
      fi
    done
  done
  echo "  Ekstensi PostGIS di-update: $n$([ $g -gt 0 ] && echo ", gagal $g")."
  [ $g -eq 0 ]
}

pg_dumpall_gz() {  # $1 = kontainer db, $2 = berkas .sql.gz tujuan
  docker exec "$1" sh -c 'pg_dumpall -U "${POSTGRES_USER:-postgres}"' </dev/null 2>/dev/null | gzip > "$2"
}

pg_cadangkan() {  # $1 = kontainer db, $2 = folder, $3 = cap waktu: pg_dumpall + salinan volume data (db berhenti sebentar)
  local c=$1 dir=$2 tgl=$3 sumber perlu sisa
  sumber=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/var/lib/postgresql/data"}}{{if .Name}}{{.Name}}{{else}}{{.Source}}{{end}}{{end}}{{end}}' "$c")
  [ -n "$sumber" ] || { echo "ERROR: volume data PostgreSQL tidak ditemukan."; return 1; }
  mkdir -p "$dir"
  siapkan_alpine || return 1
  perlu=$(docker run --rm -v "$sumber":/d:ro alpine du -sk /d 2>/dev/null | cut -f1)
  sisa=$(df -Pk "$dir" | awk 'NR==2 {print $4}')
  if [ -z "$perlu" ] || [ "${sisa:-0}" -le $((perlu * 2)) ]; then
    echo "ERROR: ruang disk di $dir kurang (perlu sekitar $((${perlu:-0} * 2 / 1024)) MB)."; return 1
  fi
  proses "Mem-backup PostgreSQL ($c) dengan pg_dumpall" pg_dumpall_gz "$c" "$dir/postgres-dumpall-$tgl.sql.gz"
  [ "$(gzip -dc "$dir/postgres-dumpall-$tgl.sql.gz" 2>/dev/null | head -c 200 | wc -c)" -ge 50 ] || { echo "ERROR: pg_dumpall gagal."; return 1; }
  echo "  -> $dir/postgres-dumpall-$tgl.sql.gz"
  echo "PostgreSQL dihentikan sebentar untuk menyalin volume datanya (GeoNode tidak bisa memakai database selama itu)."
  proses "Menghentikan PostgreSQL ($c)" docker stop "$c"
  if ! proses "Menyalin volume data PostgreSQL (±$((perlu / 1024)) MB)" \
       docker run --rm -v "$sumber":/d:ro -v "$dir":/c alpine tar czf "/c/postgres-volume-$tgl.tgz" -C /d .; then
    docker start "$c" >/dev/null; echo "ERROR: salinan volume gagal - PostgreSQL dinyalakan lagi."; return 1
  fi
  echo "  -> $dir/postgres-volume-$tgl.tgz (titik restore persis)"
}

proxy_host() {  # tunnel yang berjalan di HOST dan meneruskan pengunjung ke nginx GeoNode (mis. cloudflared)
  local n
  for n in cloudflared; do pgrep -x "$n" >/dev/null 2>&1 && { echo "$n"; return 0; }; done
  return 0
}

web_curl() {  # $1 = kontainer nginx, $2 = jalur ter-encode (mis. /geoserver/ows?...), sisanya opsi curl → curl ke
              # GeoNode lewat nginx itu sendiri, dengan nama host yang dilayaninya (HTTPS_HOST, selain itu HTTP_HOST)
  local nx=$1 jalur=$2 h; shift 2
  h=$(docker exec "$nx" sh -c 'echo "$HTTPS_HOST"' </dev/null 2>/dev/null)
  if [ -n "$h" ]; then
    docker exec "$nx" curl -s -g -k -m 20 --resolve "$h:443:127.0.0.1" "$@" "https://$h$jalur" </dev/null 2>/dev/null
  else
    h=$(docker exec "$nx" sh -c 'echo "$HTTP_HOST"' </dev/null 2>/dev/null); h=${h:-127.0.0.1}
    docker exec "$nx" curl -s -g -m 20 --resolve "$h:80:127.0.0.1" "$@" "http://$h$jalur" </dev/null 2>/dev/null
  fi
}

web_header() { web_curl "$1" / -o /dev/null -D - | tr -d '\r' | tr 'A-Z' 'a-z'; }  # header halaman depan (huruf kecil)
web_kode() { web_curl "$1" "$2" -o /dev/null -w '%{http_code}'; }                   # kode HTTP jalur $2

# Mitigasi sementara celah GeoServer 23-11-2026 di nginx (kunci mitigasi-geoserver). Hanya permintaan GET yang bisa
# disaring nginx; varian lewat badan POST tetap terbuka sampai image GeoServer diganti.
TANDA_MITIGASI="# geomdb-aman: mitigasi GeoServer 23-11-2026"
# Permintaan uji: harus 403 bila mitigasi aktif (GetCapabilities / ID tanpa xi:include - tidak berbahaya walau lolos).
UJI_MITIGASI=("/geoserver/ows?service=x%2FWFS&request=GetCapabilities"
              "/geoserver/ows?service=WFS&version=2.0.0&request=GetFeature&STOREDQUERY_ID=urn:ogc:def:query:OGC-WFS::GetFeatureById&ID=%3Cx%3E"
              "/geoserver/rest/security/roles"
              "/geoserver/rest;x/resource/security/config.xml")
UJI_MITIGASI_BIASA="/geoserver/ows?service=WMS&request=GetCapabilities"  # harus tetap dijawab GeoServer (bukan 403)

pola_url() {  # $1 = kata ASCII → regex nginx (dipakai dengan ~*) yang juga cocok bila hurufnya ditulis %XX
  local s=$1 i c lo up out=""
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}; lo=$(printf '%02x' "'${c,,}"); up=$(printf '%02x' "'${c^^}")
    out+="($c|%$lo"; [ "$lo" != "$up" ] && out+="|%$up"; out+=")"
  done
  echo "$out"
}

blok_mitigasi_http() {  # isi map di blok http {}: $geomdb_gs_tolak = 1 untuk query string berbahaya
  local svc gfbi buruk
  svc=$(pola_url service); gfbi=$(pola_url getfeaturebyid)
  buruk='(<|>|\"|'"'"'|%3c|%3e|%22|%27)'
  printf '%s\n' "    $TANDA_MITIGASI (menu 3 kunci mitigasi-geoserver; dilepas menu 5 → 4)" \
    "    # parameter service bergaris miring (x/WFS melewati aturan service); GetFeatureById dengan kurung sudut/kutip" \
    '    map $args $geomdb_gs_tolak {' \
    '        default 0;' \
    "        \"~*(^|[&;])$svc=[^&;]*(/|%2f)\" 1;" \
    "        \"~*$gfbi.*$buruk\" 1;" \
    "        \"~*$buruk.*$gfbi\" 1;" \
    '    }'
}

blok_mitigasi_geoserver() {  # isi awal location /geoserver {}: tolak query berbahaya dan REST resource/security dari luar
  printf '%s\n' "  $TANDA_MITIGASI (menu 3 kunci mitigasi-geoserver; dilepas menu 5 → 4)" \
    '  if ($geomdb_gs_tolak) { return 403; }' \
    '  if ($uri ~* "^/geoserver(;[^/]*)?(/;[^/]*)*/rest(;[^/]*)?(/;[^/]*)*/(resource|security)") { return 403; }'
}

# Halaman sematan GeoNode 4.x/5.x (maps/datasets/apps/documents .../embed, juga /maps/embed/): boleh dibingkai di mana
# pun, halaman lain hanya oleh GeoNode sendiri (+ domain GEOMDB_FRAME_ANCESTORS). Untuk uji: harus tanpa header bingkai.
TANDA_BINGKAI="# geomdb-aman: header bingkai per halaman"
POLA_EMBED='^/(maps|datasets|layers|apps|documents)/[^/]+/embed/?$'
UJI_EMBED="/maps/0/embed"

blok_bingkai_http() {  # $1 = domain tambahan frame-ancestors → map $geomdb_bingkai / $geomdb_xfo di blok http {}
  printf '%s\n' "    $TANDA_BINGKAI (menu 3 kunci header-nginx; dilepas menu 5 → 4)" \
    '    map $uri $geomdb_bingkai {' \
    "        default \"frame-ancestors 'self'$1\";" \
    "        \"~$POLA_EMBED\" \"\";" \
    '        "~^/maps/embed/?$" "";' \
    '    }' \
    '    map $uri $geomdb_xfo {' \
    '        default "SAMEORIGIN";' \
    "        \"~$POLA_EMBED\" \"\";" \
    '        "~^/maps/embed/?$" "";' \
    '    }'
}

embed_bisa_dibingkai() {  # $1 = kontainer nginx → 0 bila halaman embed GeoNode tidak membawa header pelarang bingkai
  ! anti_framing "$(web_curl "$1" "$UJI_EMBED" -o /dev/null -D - | tr -d '\r' | tr 'A-Z' 'a-z')"
}

# Berbagi pakai data: layanan publik harus terjangkau instansi lain TANPA login dan tanpa daftar pengecualian
# (IP/domain), sedangkan sisi kita (tulis, REST, admin) tetap tertutup. Semua permintaan lewat nginx = alamat publik.
URL_CAPS_WMS="/geoserver/ows?service=WMS&version=1.3.0&request=GetCapabilities"
URL_CAPS_WFS="/geoserver/ows?service=WFS&version=2.0.0&request=GetCapabilities"
URL_CAPS_CSW="/catalogue/csw?service=CSW&version=2.0.2&request=GetCapabilities"
ORIGIN_LAIN="https://instansi-lain.contoh.go.id"

asal_url() { sed -nE 's#^(https?://[^/:"]+(:[0-9]+)?).*#\1#p' <<< "$1" | head -n1 | tr 'A-Z' 'a-z'; }

periksa_berbagi() {  # $1 = kontainer nginx, $2 = SITEURL, $3 = kontainer GeoServer, $4 = "uji" untuk uji tulis WFS-T
                     # (menu 4 saja) → baris "OK|…", "PERINGATAN|…", "CATATAN|…", "LEWATI|…"
  local nx=$1 asal gs=$3 u k caps adv h body alt nama xml dd
  asal=$(asal_url "$2")
  for u in "WMS|$URL_CAPS_WMS" "WFS|$URL_CAPS_WFS" "CSW|$URL_CAPS_CSW"; do
    k=$(web_kode "$nx" "${u#*|}")
    if [[ "$k" =~ ^2 ]]; then echo "OK|${u%%|*} GetCapabilities terbuka tanpa login di URL publik"
    else echo "PERINGATAN|${u%%|*} GetCapabilities tidak terjangkau tanpa login (HTTP $k): instansi lain tidak bisa memakainya"; fi
  done
  # Alamat yang diiklankan GetCapabilities = alamat yang dipakai klien (QGIS, Ina-Geoportal) untuk permintaan berikutnya.
  caps=$(web_curl "$nx" "$URL_CAPS_WMS" | tr -d '\r\n')
  adv=""  # alamat GetMap (bukan OnlineResource di <Service>, yang biasanya http://geoserver.org)
  [[ "$caps" == *"<GetMap>"* ]] && adv=$(asal_url "$(sed 's#.*<GetMap>##' <<< "$caps" | grep -oE 'xlink:href="[^"]+' | head -n1 | sed 's/xlink:href="//')")
  if [ -z "$adv" ] || [ -z "$asal" ]; then echo "LEWATI|URL service di GetCapabilities WMS tidak terbaca"
  elif [ "$adv" = "$asal" ]; then echo "OK|GetCapabilities WMS mengiklankan URL publik ($adv)"
  else echo "PERINGATAN|GetCapabilities WMS mengiklankan $adv, bukan URL publik $asal: klien luar gagal memuat layer (periksa SITEURL / Proxy Base URL GeoServer)"; fi
  caps=$(web_curl "$nx" "$URL_CAPS_CSW")
  adv=$(asal_url "$(grep -oE '<ows:Get [^>]*xlink:href="[^"]+' <<< "$caps" | head -n1 | sed 's/.*xlink:href="//')")
  if [ -n "$adv" ] && [ -n "$asal" ] && [ "$adv" != "$asal" ]; then
    echo "PERINGATAN|GetCapabilities CSW mengiklankan $adv, bukan $asal: harvester (mis. Ina-Geoportal) gagal memanen metadata"
  elif [ -n "$adv" ]; then echo "OK|GetCapabilities CSW mengiklankan URL publik ($adv)"; fi
  # CORS: aplikasi web di domain lain boleh membaca layanan, tetapi tanpa kredensial (sesi pengguna tidak ikut terpakai).
  h=$(web_curl "$nx" "$URL_CAPS_WMS" -o /dev/null -D - -H "Origin: $ORIGIN_LAIN" | tr -d '\r' | tr 'A-Z' 'a-z')
  if ! grep -q '^access-control-allow-origin:' <<< "$h"; then
    echo "PERINGATAN|GeoServer tidak menjawab CORS untuk domain lain: aplikasi web instansi lain tidak bisa memakai WFS/JSON langsung - menu 3, key csrf-geoserver"
  elif grep -q '^access-control-allow-credentials: *true' <<< "$h"; then
    echo "PERINGATAN|CORS GeoServer mengizinkan kredensial dari domain lain: situs lain bisa menumpang session login user"
  else echo "OK|aplikasi web di domain lain boleh memakai service GeoServer (CORS), tanpa kredensial"; fi
  if embed_bisa_dibingkai "$nx"; then echo "OK|halaman embed GeoNode (peta, dataset, GeoStory) bisa di-embed di situs mana pun"
  else echo "PERINGATAN|halaman embed GeoNode ikut dilarang dibingkai (header-nginx versi lama): jalankan menu 5 → 4 lalu menu 3"; fi
  # Sisi kita: REST GeoServer, dan (uji) penulisan anonim lewat WFS-T.
  k=$(web_kode "$nx" "/geoserver/rest/workspaces.json")
  if [[ "$k" =~ ^(401|403)$ ]]; then echo "OK|REST GeoServer tertutup untuk pengunjung tanpa login (HTTP $k)"
  else echo "PERINGATAN|REST GeoServer menjawab pengunjung tanpa login dengan HTTP $k"; fi
  if [ -n "$gs" ]; then
    dd=$(gs_folder_data "$gs")
    if docker exec "$gs" sh -c "ls /usr/local/tomcat/webapps/geoserver/WEB-INF/lib | grep -q '^gs-control-flow' && test -s '$dd/controlflow.properties'" </dev/null 2>/dev/null; then
      echo "OK|control-flow membatasi request paralel ke GeoServer (service publik tidak mudah dibanjiri)"
    else
      echo "CATATAN|control-flow GeoServer tidak aktif: tanpa batas request paralel, service publik lebih mudah dibanjiri"
    fi
  fi
  [ "${4:-}" = uji ] || return 0
  body=$(web_curl "$nx" "/api/v2/datasets?page_size=1")
  alt=$(grep -oE '"alternate": *"geonode:[A-Za-z0-9_]+"' <<< "$body" | head -n1 | sed -E 's/.*"(geonode:[A-Za-z0-9_]+)"$/\1/')
  if [ -z "$alt" ]; then echo "LEWATI|uji tulis WFS-T: tidak ada dataset publik di workspace geonode"; return 0; fi
  nama=${alt#geonode:}
  # Delete untuk fitur yang PASTI tidak ada: bila (salah) diizinkan pun tidak ada data yang berubah.
  xml='<wfs:Transaction service="WFS" version="1.1.0" xmlns:wfs="http://www.opengis.net/wfs" xmlns:ogc="http://www.opengis.net/ogc"'
  xml+=' xmlns:geonode="http://www.geonode.org/"><wfs:Delete typeName="'$alt'"><ogc:Filter><ogc:FeatureId fid="'$nama'.999999999"/>'
  xml+='</ogc:Filter></wfs:Delete></wfs:Transaction>'
  body=$(web_curl "$nx" "/geoserver/wfs" -X POST -H "Content-Type: text/xml" --data-binary "$xml" -w '\nHTTP %{http_code}')
  k=$(tail -n1 <<< "$body" | grep -oE '[0-9]{3}$')
  if grep -qiE 'totalDeleted|TransactionSummary' <<< "$body" && ! grep -qi 'ExceptionReport' <<< "$body"; then
    echo "PERINGATAN|pengunjung tanpa login BISA menulis lewat WFS-T ($alt): periksa izin dataset / aturan GeoFence"
  elif [[ "$k" =~ ^(401|403)$ ]] || grep -qiE 'denied|not authori|unauthori|forbidden|read.?only|not allowed|permission' <<< "$body"; then
    echo "OK|penulisan anonim lewat WFS-T ditolak ($alt, HTTP $k)"
  else
    echo "LEWATI|uji tulis WFS-T tidak bisa disimpulkan (HTTP $k): $(tr -s ' \n' ' ' <<< "$body" | cut -c1-120)"
  fi
}

mitigasi_nginx_aktif() {  # $1 = kontainer nginx → 0 bila template yang dipakainya memuat mitigasi GeoServer
  docker exec "$1" grep -qF "$TANDA_MITIGASI" /etc/nginx/sites-enabled/geonode.conf.envsubst </dev/null 2>/dev/null
}

# nginx GeoNode (image geonode/nginx). NGINX_AMAN = rilis nginx yang menutup advisory nginx terbaru yang relevan (per
# 2026-12-07, nginx.org/en/security_advisories.html: 1.31.9 / 1.30.7 menutup a.l. kerusakan memori flow control HTTP/2
# CVE-2026-123007 dan use-after-free resolver CVE-2026-123634; CVE-2026-132779 (TLS 1.3 + ssl_early_data, tidak aktif di
# GeoNode) baru di 1.31.10). IMAGE_NGINX_TERBARU = image geonode/nginx dengan nginx >= NGINX_AMAN. PERBARUI keduanya.
NGINX_AMAN=1.31.9
IMAGE_NGINX_TERBARU=1.31.9-latest

nginx_kontainer() {  # $1 = kontainer nginx → versi nginx x.y.z yang berjalan (tetap terbaca walau server_tokens off)
  docker exec "$1" nginx -v </dev/null 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n1
}

nginx_usang() {  # $1 = versi nginx → 0 bila tertinggal rilis keamanan (seri stabil 1.30 aman mulai 1.30.7)
  [ -n "$1" ] || return 1
  case "$1" in 1.30.*) versi_lt "$1" 1.30.7 ;; *) versi_lt "$1" "$NGINX_AMAN" ;; esac
}

image_ada() {  # $1 = image → 0 bila ada (lokal atau di registry), tanpa mengunduhnya
  docker image inspect "$1" >/dev/null 2>&1 || docker buildx imagetools inspect "$1" >/dev/null 2>&1 \
    || docker manifest inspect "$1" >/dev/null 2>&1
}

# Filter remember-me GeoServer. Data dir GeoNode memasangnya di filter chain "web" dengan kunci bawaan "geoserver":
# siapa pun yang bisa membaca berkas data dir (celah GetFeatureById) bisa memalsukan sesi admin (CVE-2026-129245).
# Mitigasi resmi: lepas rememberme dari filter chain. Baris dijadikan komentar bertanda agar menu 5 → 4 bisa
# mengembalikannya; bila GeoServer menyimpan ulang config.xml (pengaturan keamanan diubah di UI), komentar itu hilang
# dan remember-me tetap mati (aktifkan lagi lewat Security > Authentication > Filter chains > web).
RM_STATUS='f="$0/security/config.xml"; [ -f "$f" ] || { echo tidak-ada; exit 0; }
if grep -qE "^[[:space:]]*<filter>rememberme</filter>" "$f"; then echo aktif
elif grep -q "geomdb-aman: <filter>rememberme" "$f"; then echo mati; else echo tidak-ada; fi'

gs_folder_data() {  # $1 = kontainer GeoServer → folder data di dalam kontainer
  local d
  d=$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$1" 2>/dev/null | sed -n 's/^GEOSERVER_DATA_DIR=//p' | head -n1)
  echo "${d:-/geoserver_data/data}"
}

gs_volume_data() {  # $1 = kontainer GeoServer → volume (atau folder host) folder datanya; kosong bila bukan mount
  local dd; dd=$(gs_folder_data "$1")
  docker inspect -f "{{range .Mounts}}{{if eq .Destination \"$dd\"}}{{if .Name}}{{.Name}}{{else}}{{.Source}}{{end}}{{end}}{{end}}" "$1" 2>/dev/null
}

rememberme_kontainer() {  # $1 = kontainer GeoServer yang berjalan → aktif | mati (oleh alat ini) | tidak-ada
  docker exec "$1" sh -c "$RM_STATUS" "$(gs_folder_data "$1")" </dev/null 2>/dev/null
}

rememberme_ubah() {  # $1 = volume data GeoServer, $2 = mati|aktif → ubah security/config.xml di tempat (pemilik tetap)
  local skrip
  if [ "$2" = mati ]; then
    skrip='/geomdb-aman/!s#<filter>rememberme</filter>#<!-- geomdb-aman: <filter>rememberme</filter> -->#g'
  else
    skrip='s#<!-- geomdb-aman: <filter>rememberme</filter> -->#<filter>rememberme</filter>#g'
  fi
  docker run --rm -v "$1":/d alpine sh -c 'f=/d/security/config.xml; [ -f "$f" ] || exit 1
    sed "$0" "$f" > /tmp/c.xml && cat /tmp/c.xml > "$f"' "$skrip" </dev/null >/dev/null 2>&1 || return 1
  [ "$(docker run --rm -v "$1":/d:ro alpine sh -c "$RM_STATUS" /d </dev/null 2>/dev/null)" = "$([ "$2" = mati ] && echo mati || echo aktif)" ]
}

anti_framing() { grep -qE '^(x-frame-options:|content-security-policy:.*frame-ancestors)' <<< "$1"; }
versi_nginx() { sed -n 's/^server: \(nginx\/[0-9][0-9.]*\).*/\1/p' <<< "$1" | head -n1; }

versi_tomcat() {  # $1 = kontainer GeoServer → "Apache Tomcat/x.y.z" bila halaman galatnya menampilkan versi
  docker exec "$1" curl -s -m 15 "http://localhost:8080/geoserver/geomdb-cek-$$" </dev/null 2>/dev/null \
    | grep -oE 'Apache Tomcat/[0-9.]+' | head -n1
}

# Tomcat di image GeoServer GeoNode. TOMCAT_AMAN = rilis keamanan Tomcat 9 terakhir yang relevan untuk GeoServer
# bawaan (per 2026-12-07, tomcat.apache.org/security-9.html): perbaikan sesudahnya (9.0.123-9.0.125) mengenai HTTP/2,
# JNDIRealm, clustering TLS-PSK, WebSocket+OWB, RewriteValve dan ExpiresFilter, yang tidak aktif di image GeoServer.
# IMAGE_GS_TERBARU = image GeoServer GeoNode yang menutup advisory GeoServer 23-11-2026 DAN Tomcat-nya >= TOMCAT_AMAN
# (2.28.6-latest: Tomcat 9.0.123; 2.27.6-latest masih 9.0.115). IMAGE_GS_27 = seri 2.27 bertambal (jalur yang teruji di
# GeoNode 4.4.4); per 2026-12-07 geonode/geoserver belum merilisnya, jadi keberadaannya diperiksa di registry.
# IMAGE_GS_27_LAMA = image 2.27 terakhir yang ada: menutup celah lama (KEV, jsonArrayContains) tetapi BELUM celah
# 23-11-2026. PERBARUI saat ada rilis keamanan Tomcat/GeoServer atau image GeoServer GeoNode baru.
TOMCAT_AMAN=9.0.122
IMAGE_GS_TERBARU=2.28.6-latest
IMAGE_GS_27=2.27.7-latest
IMAGE_GS_27_LAMA=2.27.6-latest

tomcat_kontainer() {  # $1 = kontainer GeoServer → versi Tomcat x.y.z yang berjalan (tetap terbaca walau tomcat-info aktif)
  local v
  v=$(docker exec "$1" sh -c 'echo "$TOMCAT_VERSION"' </dev/null 2>/dev/null)
  [ -n "$v" ] || v=$(docker exec "$1" sh -c 'grep -m1 -oE "Apache Tomcat Version [0-9.]+" /usr/local/tomcat/RELEASE-NOTES' \
    </dev/null 2>/dev/null | grep -oE '[0-9.]+$')
  echo "$v"
}

versi_env_image() {  # $1 = image, $2 = variabel versi (TOMCAT_VERSION, NGINX_VERSION) → nilainya: dari image lokal,
                     # registry (buildx, tanpa unduh), atau diunduh
  local env
  env=$(docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$1" 2>/dev/null)
  [ -n "$env" ] || env=$(docker buildx imagetools inspect "$1" --format '{{json .Image}}' 2>/dev/null | grep -oE "$2=[0-9.]+")
  [ -n "$env" ] || { proses "Download image $1 (untuk membaca versi ${2%_VERSION}-nya; sekali, bisa beberapa menit)" \
                       docker pull -q "$1" \
                     && env=$(docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$1" 2>/dev/null); }
  grep -oE "$2=[0-9.]+" <<< "$env" | head -n1 | cut -d= -f2
}

tomcat_image() { versi_env_image "$1" TOMCAT_VERSION; }  # $1 = image → versi Tomcat di dalamnya

tomcat_usang() { [[ "$1" == 9.0.* ]] && versi_lt "$1" "$TOMCAT_AMAN"; }  # $1 = versi Tomcat → 0 bila di bawah TOMCAT_AMAN

saran_geoserver() {  # $1 = versi GeoServer, $2 = mayor GeoNode → saran image pengganti (menu 1)
  if [ "$2" != 4 ] || ! versi_lt "$1" 2.28.0; then
    echo "Ganti image GeoServer lewat menu 3 (key image-geoserver) ke $IMAGE_GS_TERBARU."
  elif image_ada "geonode/geoserver:$IMAGE_GS_27"; then
    echo "Ganti image GeoServer lewat menu 3 (key image-geoserver) ke $IMAGE_GS_27."
  else
    versi_lt "$1" "${IMAGE_GS_27_LAMA%-latest}" \
      && echo "Menu 3 (key image-geoserver) mengganti image ke $IMAGE_GS_27_LAMA: menutup celah lama, BELUM celah 23-11-2026."
    echo "Image GeoServer 2.27.x yang sudah di-patch untuk GeoNode 4.x belum ada (geonode/geoserver:$IMAGE_GS_27 belum dirilis)."
    echo "Menu 3: key mitigasi-geoserver (mitigasi sementara) atau image-geoserver-228"
    echo "(GeoServer $IMAGE_GS_TERBARU, belum teruji di GeoNode 4.x). Solusi tuntas: upgrade GeoNode ke 5.x."
  fi
}

cek_konfigurasi_geoserver() {
  local proyek p gs dj nx v celah port opsi hdr tc gn rm st teks
  proyek=$(for n in "${DAFTAR[@]}"; do docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$n" 2>/dev/null; done | sort -u)
  for p in $proyek; do
    echo
    echo "== Konfigurasi project Docker \"$p\""
    gs=$(docker ps --filter "label=com.docker.compose.project=$p" --filter "label=com.docker.compose.service=geoserver" --format '{{.Names}}' | head -n1)
    dj=$(docker ps --filter "label=com.docker.compose.project=$p" --filter "label=com.docker.compose.service=django" --format '{{.Names}}' | head -n1)
    nx=$(kontainer_layanan "$p" geonode)
    gn=""; [ -n "$dj" ] && gn=$(major_geonode "$dj")
    if [ -n "$gs" ]; then
      v=$(docker exec "$gs" sh -c 'ls /usr/local/tomcat/webapps/geoserver/WEB-INF/lib 2>/dev/null' | sed -n 's/^gs-main-\([0-9][0-9.]*[0-9]\)\.jar$/\1/p' | head -n1)
      if [ -z "$v" ]; then
        echo "   GeoServer ($gs): versi tidak terbaca"
      else
        celah=$(celah_geoserver "$v")
        if [ -n "$celah" ]; then
          echo "   RENTAN  GeoServer $v ($gs):"
          sed 's/^/             - /' <<< "$celah"
          saran_geoserver "$v" "$gn" | sed 's/^/           /'
          if gs_rantai_rce "$v"; then  # mitigasi sementara (menu 3, kunci mitigasi-geoserver)
            rm=$(rememberme_kontainer "$gs")
            case "$rm" in
              aktif) echo "           Mitigasi: filter remember-me AKTIF (key bawaan) - jalur session admin palsu terbuka" ;;
              mati) echo "           Mitigasi: filter remember-me dimatikan alat ini" ;;
            esac
            if [ -n "$nx" ] && mitigasi_nginx_aktif "$nx"; then
              echo "           Mitigasi: nginx menyaring request GET berbahaya ke /geoserver (varian POST tetap terbuka)"
            elif [ -n "$nx" ]; then
              echo "           Mitigasi: nginx BELUM menyaring request ke /geoserver"
            fi
          fi
        else
          echo "   OK      GeoServer $v ($gs): tidak terdampak celah GeoServer yang dieksploitasi aktif / berantai RCE"
        fi
      fi
      tc=$(tomcat_kontainer "$gs")
      if [ -n "$tc" ] && tomcat_usang "$tc"; then
        echo "   RENTAN  Tomcat $tc di GeoServer ($gs): tertinggal rilis keamanan Tomcat 9 (perlu >= $TOMCAT_AMAN), temuan VA"
        echo "           'Apache Tomcat 9.0.x < 9.0.NNN multiple vulnerabilities' - menu 3, key image-geoserver"
        echo "           (geonode/geoserver:$IMAGE_GS_TERBARU membawa Tomcat yang lebih baru)"
      elif [ -n "$tc" ]; then
        echo "   OK      Tomcat $tc di GeoServer ($gs): tidak tertinggal rilis keamanan Tomcat 9 yang relevan"
      fi
      port=$(docker port "$gs" 2>/dev/null | grep -vE '127\.0\.0\.1|\[::1\]' | sed 's/^/ /' | tr '\n' ' ')
      [ -n "$port" ] && echo "   PERINGATAN port GeoServer terbuka ke semua interface:$port- ikat ke 127.0.0.1 (nginx sudah meneruskan /geoserver/)"
      grep -q 'GEOSERVER_CSRF_DISABLED=true' <<< "$(java_geoserver "$gs")" \
        && echo "   PERINGATAN proteksi CSRF admin GeoServer dimatikan (-DGEOSERVER_CSRF_DISABLED=true)"
      opsi=$(docker exec "$gs" env 2>/dev/null)
      if grep -q '^GEOSERVER_CORS_ALLOWED_ORIGINS=\*$' <<< "$opsi" && grep -qE '^GEOSERVER_CORS_ALLOWED_METHODS=.*(PUT|DELETE)' <<< "$opsi"; then
        echo "   PERINGATAN CORS GeoServer: semua origin (*) termasuk metode PUT/DELETE"
      fi
      grep -qiE '^GEOSERVER_CORS_ENABLED=true$' <<< "$opsi" \
        || echo "   PERINGATAN CORS GeoServer mati: aplikasi web instansi lain tidak bisa memakai WFS/JSON langsung (berbagi pakai) - menu 3, key csrf-geoserver"
      grep -qi '^ENABLE_JSONP=true$' <<< "$opsi" && echo "   PERINGATAN JSONP GeoServer aktif (data terbatas bisa dibaca situs lain lewat session user)"
      tc=$(versi_tomcat "$gs")
      if [ -n "$tc" ]; then
        echo "   PERINGATAN halaman error GeoServer menampilkan versi Tomcat ($tc), juga lewat /geoserver/ publik"
        echo "              (temuan VA 'Apache Tomcat Default Files') - menu 3, key tomcat-info"
      fi
    else
      echo "   (container GeoServer project ini tidak ditemukan)"
    fi
    if [ -n "$dj" ]; then
      opsi=$(docker exec "$dj" env 2>/dev/null)
      grep -qiE '^ACCOUNT_OPEN_SIGNUP=(true|1)$' <<< "$opsi" && echo "   PERINGATAN pendaftaran akun mandiri TERBUKA (ACCOUNT_OPEN_SIGNUP=True) - celah yang butuh login bisa dipakai siapa saja"
      grep -qiE '^DEBUG=(true|1)$' <<< "$opsi" && echo "   PERINGATAN DEBUG=True"
      grep -qE '^SECRET_KEY=.+' <<< "$opsi" || echo "   PERINGATAN SECRET_KEY tidak diset - GeoNode memakai key bawaan yang publik"
    fi
    if [ -n "$nx" ]; then
      v=$(nginx_kontainer "$nx")
      if [ -n "$v" ] && nginx_usang "$v"; then
        echo "   RENTAN  nginx $v ($nx): tertinggal rilis keamanan nginx (perlu >= $NGINX_AMAN; a.l. kerusakan memori HTTP/2,"
        echo "           use-after-free resolver) - menu 3, key image-nginx (geonode/nginx:$IMAGE_NGINX_TERBARU). Menyembunyikan"
        echo "           versi (header-nginx) tidak menutup celahnya."
      elif [ -n "$v" ]; then
        echo "   OK      nginx $v ($nx): tidak tertinggal rilis keamanan nginx"
      fi
      hdr=$(web_header "$nx")
      if [ -z "$hdr" ]; then
        echo "   (header halaman GeoNode tidak terbaca lewat $nx - pemeriksaan header dilewati)"
      else
        if ! anti_framing "$hdr"; then
          echo "   PERINGATAN halaman GeoNode tanpa header anti-clickjacking (X-Frame-Options / CSP frame-ancestors) - bisa"
          echo "              dibingkai situs lain (temuan VA 'Clickjacking') - menu 3, key header-nginx"
        fi
        v=$(versi_nginx "$hdr")
        [ -n "$v" ] && echo "   PERINGATAN nginx menampilkan versinya (Server: $v) - menu 3, key header-nginx"
      fi
      port=$(docker port "$nx" 2>/dev/null | grep -vE '127\.0\.0\.1|\[::1\]' | sed 's/.*://' | sort -un | tr '\n' ' ')
      if [ -n "$port" ] && [ -n "$(proxy_host)" ]; then
        echo "   PERINGATAN port nginx GeoNode (${port% }) terbuka ke jaringan, padahal publik dilayani lewat tunnel $(proxy_host):"
        echo "              login GeoNode bisa lewat HTTP tanpa enkripsi dari jaringan lokal (temuan VA 'Cleartext"
        echo "              Credentials') - menu 3, key port-nginx"
      fi
      echo "   -- Berbagi pakai data: dilihat dari luar, tanpa login (hanya request baca)"
      while IFS='|' read -r st teks; do
        case "$st" in
          OK) echo "   OK      $teks" ;;
          PERINGATAN) echo "   PERINGATAN $teks" ;;
          CATATAN) echo "   CATATAN $teks" ;;
          *) echo "   (lewati) $teks" ;;
        esac
      done < <(periksa_berbagi "$nx" "$([ -n "$dj" ] && docker exec "$dj" sh -c 'echo "$SITEURL"' </dev/null 2>/dev/null)" "$gs")
    fi
    db=$(docker ps --filter "label=com.docker.compose.project=$p" --filter "label=com.docker.compose.service=db" --format '{{.Names}}' | head -n1)
    if [ -n "$db" ]; then
      v=$(docker exec "$db" postgres --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+' | head -n1)
      if [ -z "$v" ]; then
        echo "   PostgreSQL ($db): versi tidak terbaca"
      else
        maj=${v%%.*}; latest=$(pg_terbaru "$maj")
        if [ "${maj:-99}" -le 14 ] 2>/dev/null; then
          echo "   PERINGATAN PostgreSQL $v ($db): seri $maj sudah END-OF-LIFE - tidak ada lagi patch keamanan; rencanakan upgrade ke 15+"
        elif [ -n "$latest" ] && versi_lt "$v" "$latest"; then
          echo "   RENTAN  PostgreSQL $v ($db): usang - minor terbaru $latest (rilis 2026-11-12: CVE-2026-6460 RCE terautentikasi 8.8, PostGREShell CVE-2026-6471)"
          echo "           Update (backup dulu): docker compose pull db && docker compose up -d db. Bila image belum"
          echo "           dirilis ulang, menu 3 menawarkan image resmi postgis/postgis (seri & minor PostGIS sama, Alpine)."
        else
          echo "   OK      PostgreSQL $v ($db): minor terbaru untuk seri $maj"
        fi
      fi
      case "$(pg_status_ekstensi "$db")" in
        lebih-baru) echo "   PERINGATAN katalog PostGIS $db lebih baru dari image ($(docker inspect -f '{{.Config.Image}}' "$db")) - image DB kembali ke versi lama (mis. sesudah upgrade GeoNode); jalankan menu 3" ;;
        tertinggal) echo "   PERINGATAN ekstensi PostGIS $db belum di-update mengikuti image - jalankan menu 3 (ALTER EXTENSION ... UPDATE)" ;;
      esac
      port=$(docker port "$db" 5432/tcp 2>/dev/null | grep -vE '127\.0\.0\.1|\[::1\]' | sed 's/^/ /' | tr '\n' ' ')
      [ -n "$port" ] && echo "   PERINGATAN port PostgreSQL terbuka ke semua interface:$port- ikat ke 127.0.0.1 (DB hanya diakses antar-container)"
    fi
  done
}

TANDA_KONF="# geomdb-aman"
BERKAS_KONF=docker-compose.geomdb-aman.yml
BERKAS_PG=docker-compose.geomdb-pg.yml  # image PostgreSQL pengganti; sengaja tidak dilepas menu 5 → 4
FOLDER_AMAN=geomdb-aman  # berkas pendukung menu 3 (template nginx, server.xml Tomcat) yang dipasang hanya-baca

tanya() {  # $1 = pertanyaan, $2 = bawaan y/n → 0 bila ya; dengan -y semua dijawab ya
  local j
  if [ "$YA" = "-y" ]; then echo "$1 [ya, -y]"; return 0; fi
  read -r -p "$1 [$([ "$2" = y ] && echo Y/n || echo y/N)] " j
  [[ "${j:-$2}" =~ ^[yY]$ ]]
}

# Pertanyaan menu 3 bisa dibatasi untuk pemakaian terskrip, mis. PERKETAT_HANYA=image-db ... perketat -y. Kunci:
# image-geoserver image-geoserver-228 mitigasi-geoserver port-geoserver csrf-geoserver tomcat-info header-nginx
# image-nginx port-nginx port-db image-db ekstensi-db signup; yang tidak disebut = tidak. Dengan -y, pertanyaan
# berbawaan "tidak" (port-nginx, image-geoserver-228, image-nginx di GeoNode 4.x) hanya diterapkan bila disebut di sini.
pilih() {  # $1 = kunci, $2 = pertanyaan, $3 = bawaan y/n, $4 = penjelasan (Masalah/Perubahan/Dampak) → 0 bila ya
  if [ -n "${PERKETAT_HANYA:-}" ] && [[ ",${PERKETAT_HANYA// /}," != *",$1,"* ]]; then
    echo "$2 [dilewati: bukan bagian PERKETAT_HANYA]"; return 1
  fi
  if [ "$YA" = "-y" ] && [ "$3" = n ] && [ -z "${PERKETAT_HANYA:-}" ]; then
    echo "$2 [dilewati: bawaannya tidak; untuk -y sebutkan PERKETAT_HANYA=$1]"; return 1
  fi
  if [ -n "${4:-}" ]; then echo; echo "[$1]"; sed 's/^/  /' <<< "$4"; fi
  tanya "$2" "$3"
}

sisip_sesudah() {  # $1 = berkas, $2 = regex awk baris jangkar (pertama), $3 = teks yang disisipkan sesudahnya
  BLOK="$3" awk -v pola="$2" '{print} $0 ~ pola && !d {print ENVIRON["BLOK"]; d=1}' "$1" > "$1.tmp" && mv "$1.tmp" "$1"
}

nginx_bisa_mitigasi() {  # $1 = kontainer nginx → 0 bila templatenya punya jangkar mitigasi (http {, location /geoserver {)
  local t
  t=$(docker exec "$1" cat /etc/nginx/sites-enabled/geonode.conf.envsubst </dev/null 2>/dev/null)
  [ "$(grep -cE '^location /geoserver \{' <<< "$t")" = 1 ] \
    && [ "$(docker exec "$1" cat /etc/nginx/nginx.conf.envsubst </dev/null 2>/dev/null | grep -cE '^http \{')" = 1 ]
}

# Template nginx bertambahan, disalin dari kontainer nginx (= volume konfigurasinya) lalu dipasang hanya-baca.
siapkan_nginx() {  # $1 = kontainer nginx, $2 = folder tujuan, $3 = 1: header keamanan, $4 = domain tambahan
                   # frame-ancestors, $5 = 1: mitigasi GeoServer
  local nx=$1 out=$2 header=$3 dom=$4 mit=$5 blok nc=$2/nginx.conf.envsubst gc=$2/geonode.conf.envsubst
  docker exec "$nx" cat /etc/nginx/nginx.conf.envsubst > "$nc" </dev/null 2>/dev/null || return 1
  docker exec "$nx" cat /etc/nginx/sites-enabled/geonode.conf.envsubst > "$gc" </dev/null 2>/dev/null || return 1
  if [ "$(grep -cE '^http \{' "$nc")" != 1 ]; then echo "  Struktur template nginx tidak dikenali (blok 'http {')."; return 1; fi
  if [ "$header" = 1 ]; then
    if [ "$(grep -cE '^location / \{' "$gc")" != 1 ]; then echo "  Struktur template nginx tidak dikenali ('location / {')."; return 1; fi
    # template geonode/nginx yang lebih baru sudah memuat server_tokens off: jangan digandakan (nginx menolak direktif ganda)
    if ! grep -qE '^[[:space:]]*server_tokens[[:space:]]+off;' "$nc"; then
      if grep -qE '^[[:space:]]*server_tokens[[:space:]]' "$nc"; then
        sed -i -E "s/^([[:space:]]*)server_tokens[[:space:]].*/\1server_tokens off;  $TANDA_KONF: versi nginx tidak ditampilkan/" "$nc"
      else
        sisip_sesudah "$nc" '^http \\{' "    server_tokens off;  $TANDA_KONF: versi nginx tidak ditampilkan"
      fi
    fi
    # Halaman sematan (embed) GeoNode dirancang untuk dipasang di situs mana pun (GeoNode menandainya
    # xframe_options_exempt): tanpa header bingkai, agar berbagi pakai peta tidak butuh daftar domain pengecualian.
    sisip_sesudah "$nc" '^http \\{' "$(blok_bingkai_http "$dom")"
    blok="  $TANDA_KONF: header keamanan (tambal-geonode-preserve.sh menu 3; dilepas menu 5 → 4)"
    blok+=$'\n'"  add_header Content-Security-Policy \$geomdb_bingkai always;  # kosong (tidak dikirim) untuk halaman embed"
    [ -z "$dom" ] && blok+=$'\n'"  add_header X-Frame-Options \$geomdb_xfo always;"
    blok+=$'\n'"  add_header X-Content-Type-Options \"nosniff\" always;"
    blok+=$'\n'"  add_header Referrer-Policy \"strict-origin-when-cross-origin\" always;"
    blok+=$'\n'"  proxy_hide_header X-Content-Type-Options;  # Django juga mengirimnya: cukup satu salinan"
    blok+=$'\n'"  proxy_hide_header Referrer-Policy;"
    sisip_sesudah "$gc" '^location / \\{' "$blok"
    [ "$(grep -c "$TANDA_KONF: header keamanan" "$gc")" = 1 ] && [ "$(grep -cE '^[[:space:]]*server_tokens[[:space:]]+off;' "$nc")" = 1 ] \
      && [ "$(grep -cF "$TANDA_BINGKAI" "$nc")" = 1 ] || return 1
  fi
  if [ "$mit" = 1 ]; then
    if [ "$(grep -cE '^location /geoserver \{' "$gc")" != 1 ]; then echo "  Struktur template nginx tidak dikenali ('location /geoserver {')."; return 1; fi
    sisip_sesudah "$nc" '^http \\{' "$(blok_mitigasi_http)"
    sisip_sesudah "$gc" '^location /geoserver \\{' "$(blok_mitigasi_geoserver)"
    [ "$(grep -cF "$TANDA_MITIGASI" "$nc")" = 1 ] && [ "$(grep -cF "$TANDA_MITIGASI" "$gc")" = 1 ] || return 1
  fi
  return 0
}

siapkan_tomcat() {  # $1 = image GeoServer, $2 = folder tujuan → server.xml dengan halaman galat tanpa versi/rincian
  local img=$1 out=$2
  docker image inspect "$img" >/dev/null 2>&1 \
    || proses "Download image $img (untuk menyalin server.xml-nya; sekali, bisa beberapa menit)" docker pull -q "$img" \
    || return 1
  docker run --rm --entrypoint cat "$img" /usr/local/tomcat/conf/server.xml > "$out/server.xml" 2>/dev/null || return 1
  if [ "$(grep -c '</Host>' "$out/server.xml")" != 1 ] || grep -q 'ErrorReportValve' "$out/server.xml"; then
    echo "  server.xml image $img tidak dikenali (blok </Host> / ErrorReportValve sudah ada)."; return 1
  fi
  sed -i 's#^\([[:space:]]*\)</Host>#\1  <!-- geomdb-aman: halaman galat tanpa versi Tomcat (menu 3; dilepas menu 5 → 4) -->\n\1  <Valve className="org.apache.catalina.valves.ErrorReportValve" showReport="false" showServerInfo="false" />\n\1</Host>#' "$out/server.xml"
  [ "$(grep -c 'showServerInfo="false"' "$out/server.xml")" = 1 ]
}

proyek_tunggal() {  # proyek compose kontainer GeoNode terpilih; galat bila lebih dari satu
  local p
  p=$(for n in "${DAFTAR[@]}"; do docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$n" 2>/dev/null; done | sort -u)
  if [ "$(wc -l <<< "$p")" -ne 1 ] || [ -z "$p" ]; then
    echo "ERROR: container GeoNode berasal dari lebih dari satu project Docker ($(tr '\n' ' ' <<< "$p"))."
    echo "       Pilih satu dengan KONTAINER=\"django4<project> celery4<project>\" $0 $AKSI"
    return 1
  fi
  echo "$p"
}

kontainer_layanan() { docker ps --filter "label=com.docker.compose.project=$1" --filter "label=com.docker.compose.service=$2" --format '{{.Names}}' | head -n1; }

tambalan_terpasang() {  # aksi tambal yang sedang terpasang di kontainer django (untuk dipasang lagi bila dibuat ulang)
  local dj=$1 py k
  py=$(python_kontainer "$dj"); [ -n "$py" ] || return 0
  [ -n "$MODUL_AMAN" ] && docker cp "$MODUL_AMAN" "$dj:$MODUL_AMAN_KONTAINER" >/dev/null 2>&1
  k=$(docker exec -i -u root -e "GEOMDB_AMAN_MODUL=$MODUL_AMAN_KONTAINER" "$dj" "$py" - cek < "$PENAMBAL" 2>/dev/null)
  docker exec -u root "$dj" rm -f "$MODUL_AMAN_KONTAINER" >/dev/null 2>&1
  grep -q 'Patch CSW ISO 19115-3 (MDB): SUDAH' <<< "$k" && echo tambal-mdb
  if grep -q 'Patch upload metadata: SUDAH' <<< "$k"; then echo tambal-unggah
  elif grep -q 'Patch GeoMDB (preserve): SUDAH' <<< "$k"; then echo tambal; fi
  grep -qE 'DI-PATCH GeoMDB|DI-UPDATE GeoMDB' <<< "$k" && echo tambal-aman  # kode K1..K6 dan/atau Django
}

status_kode_aman() {  # $1 = kontainer GeoNode → keluaran "cek-aman" penambal di kontainer itu (K1..K6, Django, celah lain)
  local c=$1 py
  py=$(python_kontainer "$c"); [ -n "$py" ] || return 0
  [ -n "$MODUL_AMAN" ] && docker cp "$MODUL_AMAN" "$c:$MODUL_AMAN_KONTAINER" >/dev/null 2>&1
  docker exec -i -u root -e "GEOMDB_AMAN_MODUL=$MODUL_AMAN_KONTAINER" "$c" "$py" - cek-aman < "$PENAMBAL" 2>/dev/null
  docker exec -u root "$c" rm -f "$MODUL_AMAN_KONTAINER" >/dev/null 2>&1
  return 0
}

pasang_lagi() {  # $1 = id kontainer django sebelum; $2.. = aksi tambal yang dulu terpasang
  local p=$3 dj_lama=$1 dj aksi; shift 3
  dj=$(kontainer_layanan "$p" django)
  if [ -n "$dj" ] && [ "$(docker inspect -f '{{.Id}}' "$dj")" != "$dj_lama" ] && [ $# -gt 0 ]; then
    echo "Container GeoNode dibuat ulang: patch kode dipasang lagi ($*)."
    tunggu_sampai "Menunggu container $dj sehat" 180 3 kontainer_sehat "$dj" || true
    for aksi in "$@"; do KONTAINER="$dj $(kontainer_layanan "$p" celery)" "$0" "$aksi" -y | sed 's/^/   /'; done
  fi
}

# COMPOSE_FILE = berkas compose asli proyek + berkas tambahan alat ini yang ada ($BERKAS_KONF, $BERKAS_PG). Nilai
# asli disimpan di baris penanda agar bisa dikembalikan persis; tanpa berkas tambahan, nilai asli dipulihkan.
compose_file_alat() {  # $1 = folder proyek, $2 = kontainer django (daftar berkas compose bila COMPOSE_FILE asli kosong)
  local wd=$1 dj=$2 asli dasar tambahan="" f
  if grep -q "$TANDA_KONF COMPOSE_FILE asli: " "$wd/.env"; then
    asli=$(grep -m1 -o "$TANDA_KONF COMPOSE_FILE asli: .*" "$wd/.env" | sed "s/^$TANDA_KONF COMPOSE_FILE asli: //")
  else
    asli=$(grep -m1 '^COMPOSE_FILE=' "$wd/.env" | cut -d= -f2-); asli=${asli:-"(tidak ada)"}
  fi
  for f in "$BERKAS_KONF" "$BERKAS_PG"; do [ -f "$wd/$f" ] && tambahan+=":$f"; done
  # penanda bisa di baris sendiri atau (versi awal alat ini) menempel di akhir baris lain
  sed -i "/^$TANDA_KONF COMPOSE_FILE asli: /d; s/$TANDA_KONF COMPOSE_FILE asli: .*\$//; /^COMPOSE_FILE=/d" "$wd/.env"
  if [ -z "$tambahan" ]; then
    [ "$asli" != "(tidak ada)" ] && echo "COMPOSE_FILE=$asli" >> "$wd/.env"
    return 0
  fi
  if [ "$asli" = "(tidak ada)" ]; then
    dasar=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.config_files"}}' "$dj" | tr ',' '\n' \
      | sed "s#^$wd/##" | grep -vE "^($BERKAS_KONF|$BERKAS_PG)\$" | paste -sd: -)
  else
    dasar=$asli
  fi
  [ -n "$(tail -c1 "$wd/.env")" ] && echo >> "$wd/.env"  # .env tanpa baris baru di akhir: penanda jangan menempel
  printf '%s COMPOSE_FILE asli: %s\nCOMPOSE_FILE=%s%s\n' "$TANDA_KONF" "$asli" "$dasar" "$tambahan" >> "$wd/.env"
}

bisa_tulis() {  # $1 = folder proyek Docker → 0 bila folder & .env-nya bisa ditulis user ini (menu 3 dan 5 → 4 menulis di sana)
  [ -w "$1" ] && [ -w "$1/.env" ] && return 0
  echo "ERROR: user $(id -un) tidak punya izin tulis ke folder project Docker $1"
  echo "       (pemilik: $(stat -c %U "$1" 2>/dev/null); .env: $(stat -c %U "$1/.env" 2>/dev/null))."
  echo "       Menu ini menyimpan backup .env dan file setting di folder itu. Jalankan ulang dengan sudo:"
  echo "         sudo bash $0 $AKSI"
  echo "       Tidak ada yang diubah."
  return 1
}

# Pemeriksa untuk tunggu_sampai di perketat; mengisi variabel perketat (hdr, k, publik_sesudah) lewat cakupan dinamis.
nginx_menjawab() { hdr=$(web_header "$nx"); [ -n "$hdr" ]; }
wms_dijawab() { k=$(web_kode "$nx" "$UJI_MITIGASI_BIASA"); [[ "$k" =~ ^[23] ]]; }
situs_terjangkau() { publik_sesudah=$(curl -s -o /dev/null -m 20 -w '%{http_code}' "$situs" 2>/dev/null); [[ "$publik_sesudah" =~ ^[23] ]]; }

perketat() {
  local p wd dj gs db nx dbport v tgl isi port jopts origin lama_dj sebelum simpan f hdr tc domain dom d k h situs
  local gn ttarget t27 t28 masalah catatan v_akhir nv nimg ntarget vol_gs perubahan_mit u opsi_gs
  local gsisi="" nxisi="" nxport="" target="" dbisi="" dbimg="" dbver="" dbstatus="" ext_saja=0 aman=() aktif=()
  local mnt_nginx=0 hdr_nginx=0 mnt_tomcat=0 cek_publik=0 publik_sebelum="" publik_sesudah="" gagal_cek=""
  local naik228=0 mit_pilih=0 mit_nginx=0 rm_mati=0 ganti_nginx=0 dom="" sudah_ketat=0
  p=$(proyek_tunggal) || exit 1
  dj=$(kontainer_layanan "$p" django); gs=$(kontainer_layanan "$p" geoserver); db=$(kontainer_layanan "$p" db)
  nx=$(kontainer_layanan "$p" geonode)
  wd=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$dj")
  [ -d "$wd" ] && [ -f "$wd/.env" ] || { echo "ERROR: folder project Docker ($wd) atau .env-nya tidak ditemukan."; exit 1; }
  bisa_tulis "$wd" || exit 1
  gn=$(major_geonode "$dj")
  echo "Project Docker \"$p\" di $wd (GeoNode ${gn:-?}.x)"
  isi="services:"
  # Sudah diperketat sebelumnya: butir di $BERKAS_KONF tidak dinilai ulang (berkas itu tidak ditimpa), jadi tidak
  # ditanyakan sama sekali. Image & ekstensi PostgreSQL (berkas terpisah) tetap diperiksa.
  if [ -f "$wd/$BERKAS_KONF" ]; then
    sudah_ketat=1
    echo "Konfigurasi Docker sudah di-hardening sebelumnya ($BERKAS_KONF): butir-butirnya tidak ditanyakan lagi."
    echo "Temuan yang masih terbuka terlihat di menu 1; untuk menilai ulang semuanya: menu 5 → 4 (rollback), lalu menu 3."
    echo "Yang tetap diperiksa: image & ekstensi PostgreSQL."
  fi
  if [ -n "$gs" ] && [ $sudah_ketat = 0 ]; then
    v=$(docker exec "$gs" sh -c 'ls /usr/local/tomcat/webapps/geoserver/WEB-INF/lib' | sed -n 's/^gs-main-\([0-9][0-9.]*[0-9]\)\.jar$/\1/p' | head -n1)
    tc=$(tomcat_kontainer "$gs")
    v_akhir=$v  # versi GeoServer sesudah menu 3 (berubah bila image diganti)
    if [ -n "$v" ] && { [ -n "$(celah_geoserver "$v")" ] || tomcat_usang "$tc"; }; then
      # Image pengganti: seri 2.27 bertambal (IMAGE_GS_27) bila sudah dirilis dan Tomcat-nya cukup baru (di GeoNode 4.x
      # Tomcat tidak menentukan); selain itu IMAGE_GS_TERBARU. GeoNode 4.x tanpa IMAGE_GS_27 tetap di seri 2.27
      # (IMAGE_GS_27_LAMA, teruji 4.4.4); naik ke 2.28 hanya bila dipilih sendiri (image-geoserver-228, belum teruji).
      target=$IMAGE_GS_TERBARU; t27=""
      if versi_lt "$v" 2.28.0; then
        if image_ada "geonode/geoserver:$IMAGE_GS_27"; then
          t27=$(tomcat_image "geonode/geoserver:$IMAGE_GS_27")
          { [ "$gn" = 4 ] || { [ -n "$t27" ] && ! tomcat_usang "$t27"; }; } && target=$IMAGE_GS_27
        elif [ "$gn" = 4 ]; then
          target=$IMAGE_GS_27_LAMA; t27=$(tomcat_image "geonode/geoserver:$target")
        fi
      fi
      case "$target" in "$IMAGE_GS_27"|"$IMAGE_GS_27_LAMA") ttarget=$t27 ;; *) ttarget=$(tomcat_image "geonode/geoserver:$target") ;; esac
      masalah=""
      if [ -n "$(celah_geoserver "$v")" ]; then
        echo; echo "GeoServer $v rentan:"; celah_geoserver "$v" | sed 's/^/  - /'
        masalah="GeoServer $v terdampak celah yang dieksploitasi aktif / berantai RCE (daftar di atas)."
      fi
      if tomcat_usang "$tc"; then
        masalah+="${masalah:+$'\n'           }Tomcat $tc di image ini tertinggal rilis keamanan (perlu >= $TOMCAT_AMAN; temuan VA 'Apache Tomcat"
        masalah+=$'\n'"           9.0.x < 9.0.NNN multiple vulnerabilities')."
      fi
      if [ "$gn" = 4 ] && [ "$target" = "$IMAGE_GS_27_LAMA" ]; then
        t28=$(tomcat_image "geonode/geoserver:$IMAGE_GS_TERBARU")
        if pilih image-geoserver-228 "Naikkan GeoServer ke geonode/geoserver:$IMAGE_GS_TERBARU (BELUM TERUJI di GeoNode 4.x)?" n \
"Masalah  : GeoServer $v terdampak advisory GeoServer 23-11-2026 (rantai eksekusi kode tanpa login). Perbaikannya ada
           di 2.27.7, tetapi geonode/geoserver:$IMAGE_GS_27 belum dirilis; image yang sudah di-patch yang ada hanya $IMAGE_GS_TERBARU.
Perubahan: image diganti geonode/geoserver:$IMAGE_GS_TERBARU${t28:+ (Tomcat $t28)}; folder data GeoServer di-backup dulu.
Dampak   : kombinasi GeoNode 4.x + GeoServer 2.28 BELUM TERUJI - uji dulu di server staging (WMS/WFS, upload, gaya,
           login admin GeoServer lewat GeoNode). Menu 5 → 4 me-rollback image lama; folder data pulih dari backup.
           Bila tidak, pilih mitigasi sementara (pertanyaan mitigasi-geoserver) dan rencanakan upgrade ke GeoNode 5.x."; then
          target=$IMAGE_GS_TERBARU; ttarget=$t28; naik228=1
        fi
      fi
      catatan=""
      if versi_lt "$v" 2.28.0 && ! versi_lt "${target%-latest}" 2.28.0 && [ "$gn" != 4 ]; then
        catatan=$'\n'"Catatan  : naik versi minor GeoServer $v -> ${target%-latest}: image 2.27 yang sudah di-patch belum ada / Tomcat-nya"
        catatan+=" ${t27:-usang}."$'\n'"           Teruji dengan GeoNode 5.1.1; untuk GeoNode 5.0.x uji dulu di server staging. Menu 5 → 4"
        catatan+=$'\n'"           me-rollback image lama; folder data GeoServer pulih penuh dari backup."
      elif gs_rantai_rce "${target%-latest}"; then
        catatan=$'\n'"Catatan  : image ini menutup celah lama, BELUM advisory 23-11-2026 (image 2.27 yang sudah di-patch belum ada) - lihat"
        catatan+=$'\n'"           pertanyaan mitigasi-geoserver sesudah ini, dan rencanakan upgrade GeoNode ke 5.x."
      elif tomcat_usang "$ttarget"; then
        catatan=$'\n'"Catatan  : Tomcat di image pengganti masih $ttarget (usang). Image GeoServer dengan Tomcat baru hanya"
        catatan+=$'\n'"           untuk GeoNode 5.x - rencanakan upgrade GeoNode (menu Panduan upgrade 4.x -> 5.x)."
      fi
      versi_lt "$v" 2.27.0 && echo "  Catatan: lompatan dari $v ke ${target%-latest} - folder data GeoServer di-backup dulu."
      if [ $naik228 = 1 ]; then
        gsisi+=$'\n'"    image: geonode/geoserver:$target"; aman+=("image GeoServer $target (GeoNode 4.x, belum teruji)")
        v_akhir=${target%-latest}
      elif [ "$(docker inspect -f '{{.Config.Image}}' "$gs")" = "geonode/geoserver:$target" ]; then
        echo; echo "GeoServer $v ($gs) masih rentan, tetapi belum ada image GeoServer GeoNode yang lebih baru untuk GeoNode"
        echo "${gn:-?}.x (geonode/geoserver:$target sudah dipakai). Pantau rilis image berikutnya; menu 1 akan terus menandainya."
      elif pilih image-geoserver "Ganti image GeoServer ke geonode/geoserver:$target?" y \
"Masalah  : $masalah
Perubahan: image diganti geonode/geoserver:$target${ttarget:+ (Tomcat $ttarget)}; folder data GeoServer di-backup dulu.
Dampak   : GeoServer di-restart (±1-2 menit); layer, gaya, dan setting-nya tetap.$catatan"; then
        gsisi+=$'\n'"    image: geonode/geoserver:$target"; aman+=("image GeoServer $target"); v_akhir=${target%-latest}
      fi
    fi
    port=$(docker port "$gs" 8080/tcp 2>/dev/null | grep -vE '127\.0\.0\.1|\[::1\]' | head -n1 | sed 's/.*://')
    if [ -n "$port" ] && pilih port-geoserver "Port GeoServer $port terbuka ke semua interface. Ikat ke 127.0.0.1 saja?" y \
"Masalah  : GeoServer bisa diakses langsung dari jaringan lewat port $port, melewati nginx/GeoNode (halaman error
           Tomcat-nya ikut terlihat - temuan VA 'Apache Tomcat Default Files'). Port Docker melewati ufw.
Perubahan: port diikat ke 127.0.0.1. GeoNode dan pengunjung tetap memakai /geoserver/ lewat nginx.
Dampak   : URL http://IP-server:$port/geoserver tidak bisa dipakai lagi dari komputer lain; QGIS dan aplikasi
           lain memakai https://domain-geonode/geoserver/."; then
      gsisi+=$'\n'"    ports: !override"$'\n'"      - \"127.0.0.1:$port:8080\""; aman+=("port GeoServer $port hanya localhost")
    fi
    jopts=$(docker exec "$gs" sh -c 'echo "$GEOSERVER_JAVA_OPTS"')
    opsi_gs=$(docker exec "$gs" env 2>/dev/null); masalah=""
    grep -q 'GEOSERVER_CSRF_DISABLED=true' <<< "$(java_geoserver "$gs")" && masalah+="proteksi CSRF halaman admin GeoServer mati; "
    grep -qi '^ENABLE_JSONP=true$' <<< "$opsi_gs" && masalah+="JSONP aktif; "
    grep -qiE '^GEOSERVER_CORS_ENABLED=true$' <<< "$opsi_gs" \
      || masalah+="CORS mati (aplikasi web instansi lain tidak bisa memakai WFS/JSON langsung dari browser); "
    grep -qE '^GEOSERVER_CORS_ALLOWED_METHODS=.*(PUT|DELETE)' <<< "$opsi_gs" && masalah+="CORS mengizinkan PUT/DELETE; "
    if [ -n "$masalah" ]; then
      if pilih csrf-geoserver "Aktifkan CSRF admin GeoServer, matikan JSONP, CORS baca-saja untuk berbagi pakai?" y \
"Masalah  : ${masalah%; }.
Perubahan: CSRF aktif di halaman admin (domain GeoNode diizinkan; service OGC & REST tidak terpengaruh), JSONP mati,
           CORS menyala untuk SEMUA origin dengan GET/POST/HEAD/OPTIONS, tanpa kredensial.
Dampak   : aplikasi web instansi lain tetap bisa memakai WMS/WFS/WCS langsung dari browser tanpa daftar domain,
           tetapi tidak bisa menumpang session login user. Situs yang masih memakai JSONP beralih ke JSON + CORS."; then
        origin=$(docker exec "$dj" sh -c 'echo "$SITEURL"' | sed -E 's#^https?://([^/:]+).*#\1#')
        jopts=$(sed -E 's/ ?-DGEOSERVER_CSRF_DISABLED=true//; s/ ?-DGEOSERVER_CSRF_WHITELIST=[^ ]*//' <<< "$jopts")
        jopts="$jopts -DGEOSERVER_CSRF_WHITELIST=$origin"
        jopts=${jopts//\$/\$\$}; jopts=${jopts//\"/\\\"}
        gsisi+=$'\n'"    environment:"$'\n'"      GEOSERVER_JAVA_OPTS: \"$jopts\""$'\n'"      ENABLE_JSONP: \"false\""
        gsisi+=$'\n'"      GEOSERVER_CORS_ENABLED: \"True\""$'\n'"      GEOSERVER_CORS_ALLOWED_ORIGINS: \"*\""
        gsisi+=$'\n'"      GEOSERVER_CORS_ALLOWED_METHODS: \"GET,POST,HEAD,OPTIONS\""
        aman+=("CSRF GeoServer aktif (whitelist $origin), JSONP mati, CORS baca-saja untuk semua origin")
      fi
    fi
    catatan=""
    if tomcat_usang "$(tomcat_kontainer "$gs")" && [[ " ${aman[*]-} " != *"image GeoServer"* ]]; then
      catatan=$'\n'"Catatan  : ini hanya MENYEMBUNYIKAN versi. Tomcat $(tomcat_kontainer "$gs") yang usang tetap rentan (temuan VA"
      catatan+=$'\n'"           hilang dari laporan, celahnya tidak) sampai image GeoServer diganti - key image-geoserver."
    fi
    tc=$(versi_tomcat "$gs")
    if [ -n "$tc" ] && pilih tomcat-info "Sembunyikan versi & rincian error Tomcat di GeoServer?" y \
"Masalah  : halaman error GeoServer menampilkan versi Tomcat ($tc) dan rincian error - juga lewat URL publik
           https://domain/geoserver/... (temuan VA 'Apache Tomcat Default Files').
Perubahan: server.xml Tomcat dari image yang dipakai ditambah ErrorReportValve (showReport & showServerInfo=false),
           dipasang hanya-baca dari $FOLDER_AMAN/server.xml; file di image tidak diubah.
Dampak   : halaman error jadi singkat tanpa versi; GeoServer di-restart (±1 menit).$catatan"; then
      gsisi+=$'\n'"    volumes:"$'\n'"      - ./$FOLDER_AMAN/server.xml:/usr/local/tomcat/conf/server.xml:ro"
      mnt_tomcat=1; aman+=("halaman error Tomcat tanpa versi")
    fi
    # Mitigasi sementara bila GeoServer tetap terdampak advisory 23-11-2026 sesudah keputusan image di atas.
    if [ -n "$v_akhir" ] && gs_rantai_rce "$v_akhir"; then
      vol_gs=$(gs_volume_data "$gs"); perubahan_mit=""
      if [ "$(rememberme_kontainer "$gs")" = aktif ]; then
        if [ -n "$vol_gs" ]; then
          rm_mati=1
          perubahan_mit="filter remember-me GeoServer dimatikan (security/config.xml di folder data; di-backup dulu)."
        else
          echo "  (folder data GeoServer bukan volume: remember-me tidak bisa dimatikan permanen oleh alat ini)"
        fi
      fi
      if [ -n "$nx" ] && nginx_bisa_mitigasi "$nx"; then
        mit_nginx=1
        perubahan_mit+="${perubahan_mit:+$'\n'           }nginx menolak (403) parameter service berisi '/' (x/WFS), stored query GetFeatureById"
        perubahan_mit+=$'\n'"           berisi < > \" ', serta /geoserver/rest/resource & /rest/security dari luar."
      elif [ -n "$nx" ]; then
        echo "  (template nginx tidak punya 'location /geoserver {' - mitigasi nginx dilewati)"
      fi
      if [ -n "$perubahan_mit" ] && pilih mitigasi-geoserver "Pasang mitigasi sementara celah GeoServer 23-11-2026?" y \
"Masalah  : GeoServer $v_akhir tetap terdampak rantai eksekusi kode tanpa login (advisory GeoServer 23-11-2026): baca
           file lewat WFS GetFeatureById, session admin palsu lewat key remember-me bawaan, deserialisasi JDBC.
Perubahan: $perubahan_mit
Dampak   : centang 'ingat saya' di login GeoServer tidak berlaku lagi; GeoNode, WMS/WFS, dan admin GeoServer tetap
           jalan. Ini MITIGASI, bukan perbaikan: varian lewat badan POST tetap terbuka sampai image GeoServer diganti."; then
        mit_pilih=1
        [ $rm_mati = 1 ] && gsisi+=$'\n'"    labels:"$'\n'"      geomdb-aman.rememberme: \"mati\""  # label: GeoServer dibuat ulang
        aman+=("mitigasi GeoServer 23-11-2026$([ $rm_mati = 1 ] && echo " (remember-me mati)")$([ $mit_nginx = 1 ] && echo " (saringan nginx)")")
      else
        rm_mati=0; mit_nginx=0
      fi
    fi
    [ -n "$gsisi" ] && isi+=$'\n'"  geoserver:$gsisi"
  fi
  if [ -n "$nx" ] && [ $sudah_ketat = 0 ]; then
    hdr=$(web_header "$nx")
    if [ -n "$hdr" ] && { ! anti_framing "$hdr" || [ -n "$(versi_nginx "$hdr")" ]; } \
       && pilih header-nginx "Tambahkan header keamanan di nginx GeoNode?" y \
"Masalah  : halaman GeoNode bisa dibingkai (iframe) situs lain (temuan VA 'Clickjacking'): template nginx GeoNode
           sengaja membuang X-Frame-Options dari Django. Versi nginx juga terlihat di header Server.
Perubahan: Content-Security-Policy frame-ancestors 'self', X-Frame-Options SAMEORIGIN, X-Content-Type-Options nosniff,
           Referrer-Policy, server_tokens off. Template nginx bertambahan dipasang hanya-baca dari $FOLDER_AMAN/;
           volume konfigurasi nginx tidak diubah.
Dampak   : halaman embed GeoNode (.../embed: peta, dataset, GeoStory, dokumen) TETAP bisa dipasang di situs mana
           pun tanpa daftar domain - berbagi pakai tidak terganggu. Halaman GeoNode lain (login, katalog, editor)
           hanya bisa dibingkai GeoNode sendiri. Hanya nginx yang di-restart (beberapa detik)."; then
      if [ "$YA" = "-y" ]; then
        domain=${GEOMDB_FRAME_ANCESTORS:-}
      else
        echo "  Peta ter-embed lewat link .../embed tetap tampil di situs mana pun. Hanya bila ada situs yang membingkai"
        echo "  halaman GeoNode BIASA (bukan .../embed), sebutkan domainnya, mis. https://peta.pemda.go.id (pisahkan spasi)."
        read -r -p "  Kosongkan bila tidak ada: " domain
      fi
      dom=""
      for d in $domain; do
        if [[ "$d" =~ ^https?://[A-Za-z0-9.-]+(:[0-9]+)?$ ]]; then dom+=" $d"; else echo "  Diabaikan (format harus https://nama-domain): $d"; fi
      done
      hdr_nginx=1; aman+=("header keamanan nginx (frame-ancestors 'self'$dom)")
    fi
    if [ $hdr_nginx = 1 ] || [ $mit_nginx = 1 ]; then  # template bertambahan (header dan/atau mitigasi GeoServer)
      nxisi+=$'\n'"    volumes:"$'\n'"      - ./$FOLDER_AMAN/nginx.conf.envsubst:/etc/nginx/nginx.conf.envsubst:ro"
      nxisi+=$'\n'"      - ./$FOLDER_AMAN/geonode.conf.envsubst:/etc/nginx/sites-enabled/geonode.conf.envsubst:ro"
      mnt_nginx=1
    fi
    nv=$(nginx_kontainer "$nx"); nimg=$(docker inspect -f '{{.Config.Image}}' "$nx")
    if [ -n "$nv" ] && nginx_usang "$nv"; then
      ntarget=""; [[ "$nimg" == geonode/nginx:* ]] && ntarget=$(versi_env_image "geonode/nginx:$IMAGE_NGINX_TERBARU" NGINX_VERSION)
      if [[ "$nimg" != geonode/nginx:* ]]; then
        echo; echo "nginx $nv ($nx) tertinggal rilis keamanan, tetapi image-nya bukan geonode/nginx ($nimg) - update sendiri."
      elif [ -z "$ntarget" ] || nginx_usang "$ntarget"; then
        echo; echo "nginx $nv ($nx) tertinggal rilis keamanan, tetapi geonode/nginx:$IMAGE_NGINX_TERBARU tidak terbaca/tidak lebih baru."
      elif [ "$nimg" = "geonode/nginx:$IMAGE_NGINX_TERBARU" ]; then
        echo; echo "nginx $nv ($nx) tertinggal rilis keamanan; image $nimg perlu di-download ulang: docker compose pull geonode"
      elif pilih image-nginx "Ganti image nginx GeoNode ke geonode/nginx:$IMAGE_NGINX_TERBARU (nginx $ntarget)?" "$([ "$gn" = 4 ] && echo n || echo y)" \
"Masalah  : nginx $nv tertinggal rilis keamanan nginx (perlu >= $NGINX_AMAN): a.l. kerusakan memori pada flow control
           HTTP/2 dan use-after-free di resolver. Menyembunyikan versi (header-nginx) tidak menutup celahnya.
Perubahan: image diganti geonode/nginx:$IMAGE_NGINX_TERBARU; konfigurasi & sertifikat di volume nginx tetap dipakai.
Dampak   : nginx di-restart (beberapa detik). Sesudahnya alat ini memeriksa nginx menjawab dan versinya benar;
           bila tidak, hardening kali ini dibatalkan otomatis.$([ "$gn" = 4 ] && printf '\n%s' "Catatan  : image ini dibuat untuk GeoNode 5.x; dengan GeoNode 4.x BELUM TERUJI.")"; then
        nxisi+=$'\n'"    image: geonode/nginx:$IMAGE_NGINX_TERBARU"; ganti_nginx=1; aman+=("image nginx $IMAGE_NGINX_TERBARU (nginx $ntarget)")
      fi
    fi
    nxport=$(docker port "$nx" 2>/dev/null | grep -vE '127\.0\.0\.1|\[::1\]|\[::\]')
    if [ -n "$nxport" ] && [ -n "$(proxy_host)" ] && command -v curl >/dev/null \
       && pilih port-nginx "Ikat port nginx GeoNode ke 127.0.0.1 (pengunjung hanya lewat tunnel $(proxy_host))?" n \
"Masalah  : port nginx GeoNode ($(sed 's/.*://' <<< "$nxport" | sort -un | paste -sd, -)) terbuka ke jaringan lokal, sehingga login
           GeoNode bisa lewat HTTP tanpa enkripsi (temuan VA 'Web Server Transmits Cleartext Credentials').
Perubahan: port diikat ke 127.0.0.1; pengunjung publik tetap masuk lewat tunnel $(proxy_host) di server ini.
Syarat   : tunnel harus mengarah ke http://localhost atau http://127.0.0.1 (cek di dashboard Cloudflare Zero Trust >
           Networks > Tunnels > Public Hostname). Sesudah diterapkan, alat ini membuka SITEURL; bila tidak lagi
           terjangkau, perubahan otomatis dibatalkan.
Dampak   : GeoNode tidak bisa dibuka lewat http://IP-server dari jaringan lokal, termasuk oleh scanner VA di
           jaringan itu; selalu pakai URL domain-nya."; then
      nxisi+=$'\n'"    ports: !override"
      while read -r k _ h; do nxisi+=$'\n'"      - \"127.0.0.1:${h##*:}:${k%/*}\""; done <<< "$nxport"
      cek_publik=1; aman+=("port nginx GeoNode hanya localhost")
    fi
    [ -n "$nxisi" ] && isi+=$'\n'"  geonode:$nxisi"
  fi
  if [ -n "$db" ]; then
    dbport=$(docker port "$db" 5432/tcp 2>/dev/null | grep -vE '127\.0\.0\.1|\[::1\]' | head -n1 | sed 's/.*://')
    if [ -n "$dbport" ] && [ $sudah_ketat = 0 ] && pilih port-db "Port PostgreSQL $dbport terbuka ke semua interface. Ikat ke 127.0.0.1 saja?" y \
"Masalah  : PostgreSQL bisa diakses dari jaringan lewat port $dbport; cukup tebak/curi password untuk masuk.
Perubahan: port diikat ke 127.0.0.1; GeoNode tetap tersambung lewat jaringan internal Docker.
Dampak   : QGIS/DBeaver dari komputer lain tidak bisa langsung ke database - pakai SSH tunnel bila perlu."; then
      dbisi+=$'\n'"    ports: !override"$'\n'"      - \"127.0.0.1:$dbport:5432\""; aman+=("port PostgreSQL $dbport hanya localhost")
    fi
    [ -n "$dbisi" ] && isi+=$'\n'"  db:$dbisi"
    dbstatus=$(pg_status_ekstensi "$db")
    if [ "$dbstatus" = lebih-baru ]; then
      echo; echo "PERINGATAN: katalog PostGIS di $db lebih baru dari image $(docker inspect -f '{{.Config.Image}}' "$db") - image DB sempat kembali ke versi lama."
    fi
    read -r dbimg dbver <<< "$(pg_image_pengganti "$db")"
    if [ -n "$dbimg" ]; then
      pilih image-db "Ganti image PostgreSQL ke $dbimg ($dbver)?" y \
"Masalah  : PostgreSQL $(pg_versi "$db") ($(docker inspect -f '{{.Config.Image}}' "$db")) usang; $dbver tersedia di image resmi $dbimg
           (seri PostgreSQL & minor PostGIS sama, sama-sama Alpine).
Perubahan: pg_dumpall + salinan volume data dulu (PostgreSQL berhenti sebentar), image diganti, ekstensi PostGIS
           di-update otomatis. Image pengganti disimpan di $BERKAS_PG dan TIDAK dilepas menu 5 → 4.
Dampak   : hanya container db yang di-restart. Hanya untuk instalasi yang sudah berjalan (image resmi tidak
           membawa script pembuat database GeoNode untuk instalasi baru)." || dbimg=""
    elif [ "$dbstatus" = tertinggal ] && pilih ekstensi-db "Ekstensi PostGIS di $db tertinggal dari image. Update sekarang (ALTER EXTENSION ... UPDATE)?" y \
"Masalah  : versi ekstensi PostGIS di database tertinggal dari image PostgreSQL yang dipakai.
Perubahan: pg_dumpall dulu, lalu ALTER EXTENSION ... UPDATE untuk semua ekstensi postgis* di semua database.
Dampak   : tidak ada container yang di-restart."; then
      ext_saja=1
    fi
  fi
  if [ $sudah_ketat = 0 ] && docker exec "$dj" env | grep -qiE '^ACCOUNT_OPEN_SIGNUP=(true|1)$' \
     && pilih signup "Self-signup akun terbuka. Tutup (akun dibuat Walidata/admin)?" y \
"Masalah  : siapa saja bisa membuat akun sendiri, lalu memakai celah yang butuh login.
Perubahan: ACCOUNT_OPEN_SIGNUP=False - akun dibuat Walidata/admin GeoNode.
Dampak   : tombol daftar (Register) hilang; akun yang sudah ada tetap bisa login."; then
    isi+=$'\n'"  django:"$'\n'"    environment:"$'\n'"      ACCOUNT_OPEN_SIGNUP: \"False\""
    isi+=$'\n'"  celery:"$'\n'"    environment:"$'\n'"      ACCOUNT_OPEN_SIGNUP: \"False\""
    aman+=("self-signup ditutup")
  fi
  if [ ${#aman[@]} -gt 0 ] && [ -f "$wd/$BERKAS_KONF" ]; then
    echo; echo "File $BERKAS_KONF sudah ada dari hardening sebelumnya. Pilihan berikut TIDAK diterapkan agar setting"
    echo "lama tidak tertimpa: $(IFS=';'; echo "${aman[*]}" | sed 's/;/; /g')."
    echo "Untuk menilai ulang semuanya: jalankan menu 5 → 4 lalu menu 3 lagi."
    aman=()
  fi
  tgl=$(date +%Y%m%d-%H%M%S)
  if [ ${#aman[@]} -eq 0 ] && [ -z "$dbimg" ]; then
    if [ $ext_saja = 1 ]; then
      mkdir -p "$wd/cadangan-geomdb-aman"
      proses "Mem-backup PostgreSQL ($db) dengan pg_dumpall" pg_dumpall_gz "$db" "$wd/cadangan-geomdb-aman/postgres-dumpall-$tgl.sql.gz"
      echo "  -> $wd/cadangan-geomdb-aman/postgres-dumpall-$tgl.sql.gz"
      pg_perbarui_ekstensi "$db"; return
    fi
    echo "Tidak ada hardening yang dipilih/diperlukan - tidak ada yang diubah."; return 0
  fi
  aktif=(${aman[@]+"${aman[@]}"}); [ -n "$dbimg" ] && aktif+=("image PostgreSQL $dbimg ($dbver)")
  cp -p "$wd/.env" "$wd/.env.geomdb-aman-$tgl"
  simpan="$wd/.geomdb-sebelum-$tgl"; mkdir -p "$simpan"
  for f in "$BERKAS_KONF" "$BERKAS_PG"; do [ -f "$wd/$f" ] && cp -p "$wd/$f" "$simpan/"; done
  batal() {  # .env & berkas alat kembali seperti sebelum menu 3 dijalankan
    cp -p "$wd/.env.geomdb-aman-$tgl" "$wd/.env"; rm -f "$wd/$BERKAS_KONF" "$wd/$BERKAS_PG"; rm -rf "$wd/${FOLDER_AMAN:?}"
    for f in "$BERKAS_KONF" "$BERKAS_PG"; do [ -f "$simpan/$f" ] && cp -p "$simpan/$f" "$wd/"; done
    rm -rf "$simpan"
  }
  if [ ${#aman[@]} -gt 0 ]; then
    printf '%s\n# Dibuat %s oleh tambal-geonode-preserve.sh (menu 3); dilepas lewat menu 5 → 4.\n%s\n' \
      "$TANDA_KONF" "$tgl" "$isi" > "$wd/$BERKAS_KONF"
  fi
  if [ -n "$dbimg" ]; then
    printf '%s\n# Dibuat %s oleh tambal-geonode-preserve.sh (menu 3): image PostgreSQL pengganti. Tidak dilepas menu 5 → 4\n# karena katalog PostGIS sudah diperbarui. Cadangan sebelum penggantian: cadangan-geomdb-aman/postgres-*-%s.*\nservices:\n  db:\n    image: %s\n' \
      "$TANDA_KONF" "$tgl" "$tgl" "$dbimg" > "$wd/$BERKAS_PG"
  fi
  if [ $mnt_nginx = 1 ] || [ $mnt_tomcat = 1 ]; then
    rm -rf "$wd/${FOLDER_AMAN:?}"; mkdir -p "$wd/$FOLDER_AMAN"
    if [ $mnt_nginx = 1 ] && ! siapkan_nginx "$nx" "$wd/$FOLDER_AMAN" "$hdr_nginx" "$dom" "$mit_nginx"; then
      echo "ERROR: template nginx tidak bisa ditambah header/mitigasi - tidak ada yang diubah."; batal; exit 1
    fi
    if [ $mnt_tomcat = 1 ]; then
      f=$(docker inspect -f '{{.Config.Image}}' "$gs"); [ -n "$target" ] && [[ " ${aman[*]} " == *"image GeoServer"* ]] && f=geonode/geoserver:$target
      siapkan_tomcat "$f" "$wd/$FOLDER_AMAN" || { echo "ERROR: server.xml Tomcat tidak bisa disiapkan - tidak ada yang diubah."; batal; exit 1; }
    fi
  fi
  if [ $cek_publik = 1 ]; then
    situs=$(docker exec "$dj" sh -c 'echo "$SITEURL"' </dev/null)
    publik_sebelum=$(curl -s -o /dev/null -m 20 -w '%{http_code}' "$situs" 2>/dev/null)
  fi
  compose_file_alat "$wd" "$dj"
  echo "Menerapkan: $(IFS=';'; echo "${aktif[*]}" | sed 's/;/; /g')"
  (cd "$wd" && docker compose config -q) || { echo "ERROR: konfigurasi compose tidak sah - di-rollback."; batal; exit 1; }
  if [[ " ${aman[*]-} " == *"image GeoServer"* ]]; then
    local vol
    vol=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/geoserver_data/data"}}{{.Name}}{{end}}{{end}}' "$gs")
    if [ -n "$vol" ]; then
      mkdir -p "$wd/cadangan-geomdb-aman"
      { siapkan_alpine && proses "Mem-backup folder data GeoServer (volume $vol)" \
          docker run --rm -v "$vol":/d:ro -v "$wd/cadangan-geomdb-aman":/c alpine tar czf "/c/geoserver-data-dir-$tgl.tgz" -C /d .; } \
        || { echo "ERROR: backup folder data GeoServer gagal - tidak ada yang diubah."; batal; exit 1; }
      echo "  -> $wd/cadangan-geomdb-aman/geoserver-data-dir-$tgl.tgz"
    fi
  fi
  if [ -n "$dbimg" ]; then
    pg_cadangkan "$db" "$wd/cadangan-geomdb-aman" "$tgl" || { echo "Tidak ada yang diubah."; batal; exit 1; }
  fi
  if [ $rm_mati = 1 ]; then  # di folder data (volume): GeoServer membacanya saat dibuat ulang (label di $BERKAS_KONF)
    mkdir -p "$wd/cadangan-geomdb-aman"
    siapkan_alpine || { echo "ERROR: image alpine tidak tersedia - tidak ada yang diubah."; batal; exit 1; }
    docker exec "$gs" cat "$(gs_folder_data "$gs")/security/config.xml" > "$wd/cadangan-geomdb-aman/geoserver-security-config-$tgl.xml" </dev/null
    if ! rememberme_ubah "$vol_gs" mati; then
      rememberme_ubah "$vol_gs" aktif
      echo "ERROR: filter remember-me GeoServer tidak bisa dimatikan - tidak ada yang diubah."; batal; exit 1
    fi
    echo "Filter remember-me GeoServer dimatikan (backup: $wd/cadangan-geomdb-aman/geoserver-security-config-$tgl.xml)."
  fi
  sebelum=$(tambalan_terpasang "$dj"); lama_dj=$(docker inspect -f '{{.Id}}' "$dj")
  if [ ${#aman[@]} -gt 0 ]; then
    (cd "$wd" && { proses "Download image yang diperlukan (docker compose pull)" \
                     docker compose pull -q geoserver $([ $ganti_nginx = 1 ] && echo geonode) || true; }
     echo "Membuat ulang container yang berubah (docker compose up -d) ..."
     docker compose up -d 2>&1 | grep --line-buffered -vE 'Running|Waiting' | sed 's/^/  /')
  else  # hanya image PostgreSQL: layanan lain tetap berjalan dan tersambung ulang sendiri
    echo "Membuat ulang container PostgreSQL (docker compose up -d db) ..."
    (cd "$wd" && docker compose up -d --no-deps db 2>&1 | grep --line-buffered -vE 'Running|Waiting' | sed 's/^/  /')
  fi
  if [ ${#aman[@]} -gt 0 ] && [ -n "$gs" ]; then
    tunggu_sampai "Menunggu GeoServer sehat (di-restart; biasanya 1-3 menit)" 300 3 \
      kontainer_sehat "$(kontainer_layanan "$p" geoserver)" || true
  fi
  # Verifikasi pengetatan web; bila gagal, SEMUA perubahan menu 3 kali ini dibatalkan (kembali seperti sebelumnya).
  if [ $mnt_nginx = 1 ] || [ $cek_publik = 1 ] || [ $ganti_nginx = 1 ]; then
    nx=$(kontainer_layanan "$p" geonode)
    tunggu_sampai "Menunggu nginx GeoNode menjawab" 60 2 nginx_menjawab || true
    [ -z "$hdr" ] && gagal_cek+="nginx GeoNode tidak menjawab; "
    if [ $hdr_nginx = 1 ] && [ -n "$hdr" ]; then
      anti_framing "$hdr" || gagal_cek+="header anti-clickjacking tidak muncul; "
      [ -n "$(versi_nginx "$hdr")" ] && gagal_cek+="versi nginx masih terlihat; "
      embed_bisa_dibingkai "$nx" || gagal_cek+="halaman embed GeoNode ikut dilarang dibingkai; "
    fi
    if [ $ganti_nginx = 1 ] && [ -n "$hdr" ]; then
      nv=$(nginx_kontainer "$nx")
      { [ -n "$nv" ] && ! nginx_usang "$nv"; } || gagal_cek+="nginx berjalan dengan versi ${nv:-tak terbaca}; "
    fi
    if [ $mit_nginx = 1 ] && [ -n "$hdr" ]; then
      for u in "${UJI_MITIGASI[@]}"; do
        k=$(web_kode "$nx" "$u"); [ "$k" = 403 ] || gagal_cek+="mitigasi nginx tidak menolak $u (HTTP $k); "
      done
      tunggu_sampai "Menunggu GeoServer menjawab WMS lewat nginx" 60 3 wms_dijawab || true
      [[ "$k" =~ ^[23] ]] || gagal_cek+="WMS GetCapabilities lewat nginx tidak lagi dijawab (HTTP $k); "
    fi
  fi
  if [ $rm_mati = 1 ]; then
    [ "$(rememberme_kontainer "$(kontainer_layanan "$p" geoserver)")" = mati ] || gagal_cek+="filter remember-me GeoServer masih aktif; "
  fi
  if [ $mnt_tomcat = 1 ]; then
    tc=$(versi_tomcat "$(kontainer_layanan "$p" geoserver)")
    [ -n "$tc" ] && gagal_cek+="versi Tomcat masih terlihat ($tc); "
  fi
  if [ $cek_publik = 1 ] && [[ "$publik_sebelum" =~ ^[23] ]]; then
    tunggu_sampai "Memeriksa $situs tetap terjangkau" 90 4 situs_terjangkau || true
    [[ "$publik_sesudah" =~ ^[23] ]] || gagal_cek+="$situs tidak lagi terjangkau (HTTP $publik_sesudah; tunnel mengarah ke IP LAN?); "
  fi
  if [ -n "$gagal_cek" ]; then
    echo "ERROR verifikasi: ${gagal_cek%; }."
    echo "Hardening menu 3 kali ini dibatalkan ($BERKAS_KONF dilepas) ..."
    [ $rm_mati = 1 ] && { rememberme_ubah "$vol_gs" aktif || echo "  PERINGATAN: remember-me GeoServer gagal diaktifkan lagi (backup di cadangan-geomdb-aman/)."; }
    kembalikan_konf "$wd" "$dj"; rm -rf "$simpan"
    (cd "$wd" && docker compose up -d 2>&1 | grep --line-buffered -vE 'Running|Waiting' | sed 's/^/  /')
    echo "Konfigurasi Docker kembali seperti sebelum menu 3."
    [ -n "$dbimg" ] && echo "Image PostgreSQL pengganti ($BERKAS_PG) tetap dipakai: katalog PostGIS sudah di-update."
    exit 1
  fi
  [ $hdr_nginx = 1 ] && echo "Terverifikasi: header anti-clickjacking aktif, versi nginx tersembunyi; halaman embed tetap bisa di-embed."
  [ $ganti_nginx = 1 ] && echo "Terverifikasi: nginx $(nginx_kontainer "$nx") berjalan dan menjawab."
  [ $mit_nginx = 1 ] && echo "Terverifikasi: nginx menolak request GET berbahaya ke /geoserver; WMS tetap dijawab."
  [ $rm_mati = 1 ] && echo "Terverifikasi: filter remember-me GeoServer mati."
  [ $mit_pilih = 1 ] && echo "Ingat: mitigasi bukan perbaikan - ganti image GeoServer begitu image yang sudah di-patch tersedia (menu 1 memantaunya)."
  [ $mnt_tomcat = 1 ] && echo "Terverifikasi: halaman error GeoServer tanpa versi Tomcat."
  [ $cek_publik = 1 ] && echo "Terverifikasi: $situs tetap terjangkau (HTTP $publik_sesudah) setelah port nginx hanya localhost."
  if [ -n "$dbimg" ]; then
    db=$(kontainer_layanan "$p" db)
    if [ -n "$db" ] && [ "$(docker inspect -f '{{.Config.Image}}' "$db")" = "$dbimg" ] && pg_siap "$db"; then
      echo "PostgreSQL $(pg_versi "$db") siap dengan $dbimg. Meng-update ekstensi PostGIS ..."
      pg_perbarui_ekstensi "$db" || echo "  Periksa pesan di atas; backup ada di $wd/cadangan-geomdb-aman/."
    else
      echo "ERROR: PostgreSQL tidak siap dengan $dbimg - image di-rollback (katalog PostGIS belum diubah)."
      rm -f "$wd/$BERKAS_PG"; [ -f "$simpan/$BERKAS_PG" ] && cp -p "$simpan/$BERKAS_PG" "$wd/"
      compose_file_alat "$wd" "$dj"
      (cd "$wd" && docker compose up -d --no-deps db 2>&1 | grep --line-buffered -vE 'Running|Waiting' | sed 's/^/  /')
    fi
  fi
  rm -rf "$simpan"
  read -r -a sebelum_arr <<< "$(tr '\n' ' ' <<< "$sebelum")"
  pasang_lagi "$lama_dj" "" "$p" ${sebelum_arr[@]+"${sebelum_arr[@]}"}
  echo "Selesai. Backup .env: $wd/.env.geomdb-aman-$tgl ."
  [ ${#aman[@]} -gt 0 ] && echo "Hardening di-rollback lewat menu 5 → 4."
  [ -n "$dbimg" ] && echo "Image PostgreSQL pengganti ($BERKAS_PG) tetap dipakai walau menu 5 → 4 dijalankan."
  return 0
}

kembalikan_konf() {  # $1 = folder proyek, $2 = kontainer django: lepas $BERKAS_KONF (image PostgreSQL pengganti tetap)
  rm -f "$1/$BERKAS_KONF"; rm -rf "$1/${FOLDER_AMAN:?}"
  compose_file_alat "$1" "$2"
}

kembalikan() {
  local p wd dj gs sebelum lama_dj ganti_image
  p=$(proyek_tunggal) || exit 1
  dj=$(kontainer_layanan "$p" django); gs=$(kontainer_layanan "$p" geoserver)
  wd=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$dj")
  if [ ! -f "$wd/$BERKAS_KONF" ]; then
    echo "Konfigurasi belum di-hardening oleh alat ini ($wd/$BERKAS_KONF tidak ada) - tidak ada yang di-rollback."
    [ -f "$wd/$BERKAS_PG" ] && echo "Image PostgreSQL pengganti ($BERKAS_PG) sengaja tidak dilepas menu 5 → 4: katalog PostGIS sudah di-update."
    if [ -n "$gs" ] && [ "$(rememberme_kontainer "$gs")" = mati ] \
       && tanya "Filter remember-me GeoServer masih dimatikan alat ini. Aktifkan lagi (GeoServer di-restart)?" n; then
      rememberme_ubah "$(gs_volume_data "$gs")" aktif && docker restart "$gs" >/dev/null && echo "Filter remember-me GeoServer aktif lagi."
    fi
    return 0
  fi
  bisa_tulis "$wd" || exit 1
  echo "Project Docker \"$p\" di $wd. File $BERKAS_KONF:"; sed 's/^/  /' "$wd/$BERKAS_KONF"
  tanya "Rollback konfigurasi Docker seperti sebelum menu 3?" n || { echo "Dibatalkan."; return 0; }
  sebelum=$(tambalan_terpasang "$dj"); lama_dj=$(docker inspect -f '{{.Id}}' "$dj")
  ganti_image=$(grep -cE '^[[:space:]]*image: geonode/geoserver:' "$wd/$BERKAS_KONF" || true)
  if [ -n "$gs" ] && [ "$(rememberme_kontainer "$gs")" = mati ]; then  # sebelum GeoServer dibuat ulang tanpa label
    if rememberme_ubah "$(gs_volume_data "$gs")" aktif; then
      echo "Filter remember-me GeoServer diaktifkan lagi."
    else
      echo "PERINGATAN: filter remember-me GeoServer gagal diaktifkan lagi - restore security/config.xml dari"
      echo "            $wd/cadangan-geomdb-aman/geoserver-security-config-*.xml bila perlu."
    fi
  elif [ -n "$gs" ] && grep -q 'geomdb-aman.rememberme' "$wd/$BERKAS_KONF"; then
    echo "Catatan: marker remember-me di security/config.xml sudah hilang (GeoServer menyimpan ulang setting keamanannya);"
    echo "         remember-me tetap mati. Aktifkan lagi lewat GeoServer > Security > Authentication > Filter chains > web."
  fi
  kembalikan_konf "$wd" "$dj"
  (cd "$wd" && docker compose up -d 2>&1 | grep --line-buffered -vE 'Running|Waiting' | sed 's/^/  /')
  read -r -a sebelum_arr <<< "$(tr '\n' ' ' <<< "$sebelum")"
  pasang_lagi "$lama_dj" "" "$p" ${sebelum_arr[@]+"${sebelum_arr[@]}"}
  echo "Konfigurasi di-rollback."
  if [ "${ganti_image:-0}" -gt 0 ]; then
    echo "Image GeoServer kembali ke versi lama. Bila GeoServer bermasalah, restore folder datanya dari"
    echo "$wd/cadangan-geomdb-aman/ (backup sebelum menu 3)."
  fi
  if [ -f "$wd/$BERKAS_PG" ]; then
    echo "Image PostgreSQL pengganti ($BERKAS_PG) TETAP dipakai: katalog PostGIS sudah di-update dan kembali ke image"
    echo "lama tidak didukung. Backup sebelum penggantian: $wd/cadangan-geomdb-aman/postgres-*."
  fi
  return 0
}

uji_aman() {  # menu 4: simulasikan serangan K1..K6 ke GeoNode LOKAL ini, lalu bersihkan jejaknya; cek header/versi web
  local p dj ce py wd sandi hdj marker lulus=0 gagal=0 out nx gs hdr v tc u k rmst baris st teks
  marker=/tmp/geomdb_uji_$$
  p=$(proyek_tunggal) || exit 1
  dj=$(kontainer_layanan "$p" django); ce=$(kontainer_layanan "$p" celery)
  [ -n "$dj" ] || { echo "ERROR: container django tidak ditemukan."; return 1; }
  py=$(python_kontainer "$dj"); [ -n "$py" ] || { echo "ERROR: python tidak ada di $dj."; return 1; }
  wd=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$dj")
  sandi=$(grep -m1 '^ADMIN_PASSWORD=' "$wd/.env" 2>/dev/null | cut -d= -f2-)
  [ -n "$sandi" ] || { echo "ERROR: ADMIN_PASSWORD tidak ditemukan di $wd/.env."; return 1; }
  # nama host yang diterima Django (ALLOWED_HOSTS tidak selalu memuat "localhost"; tanpa ini semua permintaan uji dijawab 400)
  hdj=$(docker exec "$dj" "$py" -c '
import ast, os, re
v = os.getenv("ALLOWED_HOSTS") or ""
try:
    d = [str(x) for x in ast.literal_eval(v)]
except Exception:
    d = [x for x in re.split(r" *[,|:;] *", v) if x]
print(next((h for h in ("localhost", "django", "geonode") if not d or "*" in d or h in d), d[0].lstrip(".") if d else "localhost"))
' </dev/null 2>/dev/null)

  echo "Uji keamanan project Docker \"$p\" (django=$dj)"
  echo "Uji ini MENSIMULASIKAN serangan sungguhan ke GeoNode LOKAL ini: nama layer berisi perintah,"
  echo "XML ber-DOCTYPE/XSLT, script di abstrak, link aset ke luar foldernya, dan pembuatan dokumen lewat API."
  echo "Jejaknya (dataset uji, abstrak) dibersihkan sesudahnya. Juga memeriksa header web, kebocoran versi, versi"
  echo "Tomcat/nginx/GeoServer/Django, mitigasi GeoServer, dan berbagi pakai data (service terbuka tanpa login, tulis/REST tertutup)."
  echo "Jalankan HANYA pada server yang Anda kelola sendiri atau dengan izin tertulis pengelolanya."
  tanya "Lanjutkan uji keamanan?" n || { echo "Dibatalkan."; return 0; }
  echo

  # ── K1 injeksi perintah lewat nama layer (unggahan nyata, diproses celery) ──
  echo "== K1 injeksi perintah lewat nama layer upload"
  [ -n "$ce" ] && docker exec "$ce" rm -f "$marker" >/dev/null 2>&1
  out=$(docker exec -i -e GEOMDB_SANDI="$sandi" -e GEOMDB_HOST="$hdj" -e GEOMDB_MARKER="$marker" "$dj" "$py" - <<'PY'
import os, re, sys, time, tempfile, json
import requests
B = "http://localhost:8000"; A = ("admin", os.environ["GEOMDB_SANDI"]); M = os.environ["GEOMDB_MARKER"]
S = requests.Session(); S.headers["Host"] = os.environ.get("GEOMDB_HOST") or "localhost"
def unggah(isi):
    fh = tempfile.NamedTemporaryFile("w", suffix=".geojson", delete=False); fh.write(isi); fh.close()
    with open(fh.name, "rb") as f:
        r = S.post(B + "/api/v2/uploads/upload", files={"base_file": f},
                          data={"store_spatial_files": "false", "action": "upload"}, auth=A, timeout=90)
    m = re.search(r'"execution_id":\s*"([^"]+)"', r.text); return m.group(1) if m else None
def tunggu(eid, apa):
    # tampilan "sedang proses" di stderr (stdout ditangkap skrip): celery bisa butuh beberapa menit
    mulai = time.time(); tty = sys.stderr.isatty(); s = "timeout"
    if not tty:
        print("  menunggu celery memproses %s ..." % apa, file=sys.stderr, flush=True)
    for _ in range(80):
        if not eid:
            return "?"
        t = S.get(B + "/api/v2/executionrequest/" + eid, auth=A, timeout=30).text
        m = re.search(r'"status":\s*"([a-z_]+)"', t); s = m.group(1) if m else ""
        if s in ("finished", "failed"):
            break
        if tty:
            d = int(time.time() - mulai)
            print("\r  menunggu celery memproses %s ... %dm%02ds " % (apa, d // 60, d % 60), end="", file=sys.stderr, flush=True)
        time.sleep(3)
    else:
        s = "timeout"
    d = int(time.time() - mulai)
    print("\r  menunggu celery memproses %s ... %s (%dm%02ds)" % (apa, s, d // 60, d % 60), file=sys.stderr, flush=True)
    return s
jahat = '{"type":"FeatureCollection","name":"uji\\"; touch %s; echo \\"","features":[{"type":"Feature","properties":{"n":1},"geometry":{"type":"Point","coordinates":[107.6,-2.8]}}]}' % M
st = tunggu(unggah(jahat), "upload berisi perintah")
print("STATUS_JAHAT", st)
nama = "geomdb_uji_normal_%d" % int(time.time())
biasa = '{"type":"FeatureCollection","name":"%s","features":[{"type":"Feature","properties":{"nama":"A"},"geometry":{"type":"Polygon","coordinates":[[[107.6,-2.8],[107.7,-2.8],[107.7,-2.7],[107.6,-2.8]]]}}]}' % nama
stb = tunggu(unggah(biasa), "upload biasa")
n = re.search(r'"total":\s*(\d+)', S.get(B + "/api/v2/datasets?search=" + nama, auth=A, timeout=30).text)
print("STATUS_BIASA", stb, "TOTAL", (n.group(1) if n else "0"), "NAMA", nama)
PY
)
  if [ -n "$ce" ] && docker exec "$ce" test -f "$marker" 2>/dev/null; then
    echo "  GAGAL  perintah sisipan TERJALANKAN di server (RENTAN) — patch dengan menu 3"; gagal=$((gagal+1))
    docker exec "$ce" rm -f "$marker" >/dev/null 2>&1
  elif grep -qE 'STATUS_JAHAT (\?|timeout)' <<< "$out"; then
    echo "  (lewati) upload uji tidak diproses ($(sed -n 's/.*STATUS_JAHAT \([^ ]*\).*/status: \1/p' <<< "$out")) - K1 tidak teruji;"
    echo "           periksa ADMIN_PASSWORD di .env dan container celery, lalu ulangi"
  else
    echo "  OK     perintah sisipan tidak dijalankan ($(sed -n 's/.*STATUS_JAHAT \([^ ]*\).*/status upload: \1/p' <<< "$out"))"; lulus=$((lulus+1))
  fi
  if grep -q 'STATUS_BIASA finished' <<< "$out" && ! grep -q 'TOTAL 0' <<< "$out"; then
    echo "  OK     upload GeoJSON biasa tetap berhasil"; lulus=$((lulus+1))
  else
    echo "  (catatan) upload GeoJSON biasa tidak selesai — $(grep -o 'STATUS_BIASA [^ ]* TOTAL [0-9]*' <<< "$out")"
  fi

  # ── K2 /proxy, K2 pendaftaran layanan, K3 XML, K4 XSS, K5 tautan aset, K6 API dokumen (di dalam Django) ──
  echo "== K2 SSRF /proxy · K2 service · K3 XML/SLD · K4 XSS · K5 link aset · K6 API dokumen"
  out=$(docker exec -i -e GEOMDB_SANDI="$sandi" -e GEOMDB_HOST="$hdj" "$dj" "$py" manage.py shell 2>/dev/null <<'PY'
import os, re, tempfile
import requests
L = {"lulus": 0, "gagal": 0}
def hasil(ok, teks):
    L["lulus" if ok else "gagal"] += 1
    print(("  OK     " if ok else "  GAGAL  ") + teks)

B = "http://localhost:8000"; A = ("admin", os.environ["GEOMDB_SANDI"])
S = requests.Session(); S.headers["Host"] = os.environ.get("GEOMDB_HOST") or "localhost"
for u in ("http://db:5432/", "http://169.254.169.254/latest/meta-data/", "http://localhost:8080/geoserver/ows"):
    try:
        k = S.get(B + "/proxy/", params={"url": u}, auth=A, timeout=20, allow_redirects=False).status_code
    except Exception as e:
        k = "err"
    hasil(k == 403, "/proxy ke %s ditolak (HTTP %s; diharapkan 403)" % (u, k))

try:
    from geonode.services.forms import CreateServiceForm
    for url in ("http://127.0.0.1:8080/geoserver/ows", "http://169.254.169.254/", "http://db:5432/"):
        f = CreateServiceForm(data={"url": url, "type": "WMS"})
        hasil(not f.is_valid() and "url" in f.errors, "registrasi service ke %s ditolak" % url)
except Exception as e:
    print("  (lewati) uji registrasi service:", e)

try:
    try:
        from importer.handlers.xml.handler import XMLFileHandler
    except Exception:
        from geonode.upload.handlers.xml.handler import XMLFileHandler
    def xml_lolos(isi):
        fh = tempfile.NamedTemporaryFile("w", suffix=".xml", delete=False); fh.write(isi); fh.close()
        try:
            XMLFileHandler.is_valid({"base_file": fh.name}); return True
        except Exception:
            return False
    hasil(not xml_lolos('<!DOCTYPE a [<!ENTITY e SYSTEM "file:///etc/passwd">]><a>&e;</a>'), "XML ber-DOCTYPE/entitas ditolak")
    hasil(not xml_lolos('<a xmlns:xsl="http://www.w3.org/1999/XSL/Transform"><xsl:value-of select="1"/></a>'), "XML berisi XSLT ditolak")
    hasil(xml_lolos('<?xml version="1.0"?><gmd:MD_Metadata xmlns:gmd="http://www.isotc211.org/2005/gmd"/>'), "XML metadata biasa diterima")
except Exception as e:
    print("  (lewati) uji XML:", e)

PAY = '<p>Uji <b>tebal</b></p><script>alert(1)</script><img src=x onerror=alert(1)><a href="javascript:alert(2)">x</a>'
def berbahaya(teks):
    t = (teks or "").lower()
    return any(x in t for x in ("<script", "onerror", "javascript:", "<img"))
aman_k4 = False; cara = []
# jalur 1: editor metadata (perbaikan resmi GeoNode 5.0.3+ di metadata/handlers/meta.py)
try:
    from geonode.metadata.handlers import meta as _meta
    _cls = next((getattr(_meta, n) for n in dir(_meta)
                 if isinstance(getattr(_meta, n), type) and hasattr(getattr(_meta, n), "_sanitize_string")), None)
    if _cls is not None:
        r = _cls._sanitize_string(PAY); r = r[0] if isinstance(r, tuple) else r
        if not berbahaya(r):
            aman_k4 = True; cara.append("editor metadata membersihkan")
except Exception:
    pass
# jalur 2: pembersihan saat disimpan (tambalan GeoMDB di base.save)
try:
    from geonode.layers.models import Dataset
    d = Dataset.objects.order_by("-pk").first()
    if d is not None:
        asli = d.abstract
        d.abstract = PAY; d.save(); d.refresh_from_db()
        if not berbahaya(d.abstract):
            aman_k4 = True; cara.append("dibersihkan saat disimpan")
        d.abstract = "Data < 2020 & tahun 2019"; d.save(); d.refresh_from_db()
        hasil(d.abstract == "Data < 2020 & tahun 2019", "abstrak teks biasa tidak diubah")
        d.abstract = asli; d.save()
    else:
        print("  (catatan) uji simpan abstrak dilewati: belum ada dataset")
except Exception as e:
    print("  (lewati) uji simpan abstrak:", e)
hasil(aman_k4, "script di abstrak dinetralkan" + (" (%s)" % "; ".join(cara) if cara else " — TIDAK: abstrak rentan XSS"))

# K5 tautan aset: berkas di luar folder aset harus ditolak (400). Hanya membaca; respons ditutup, tidak ada yang diubah.
try:
    from geonode.assets.local import LocalAssetDownloadHandler
    from geonode.assets.models import LocalAsset
    diuji = False
    for a in LocalAsset.objects.all()[:50]:
        loc = (a.location or [None])[0]
        if not loc or not os.path.exists(loc):
            continue
        kode = []
        for jalur in ("../geomdb-uji-tidak-ada", "/etc/hostname"):
            r = LocalAssetDownloadHandler().create_response(a, path=jalur)
            kode.append(r.status_code)
            try:
                r.close()
            except Exception:
                pass
        hasil(all(k == 400 for k in kode),
              "link aset ke luar folder asetnya ditolak (HTTP %s; diharapkan 400)" % "/".join(map(str, kode)))
        diuji = True
        break
    if not diuji:
        print("  (lewati) uji link aset: belum ada aset file lokal")
except ImportError:
    print("  (catatan) uji link aset dilewati: GeoNode versi ini belum punya modul aset")
except Exception as e:
    print("  (lewati) uji link aset:", e)

# K6 API dokumen: POST harus 405. Badan kosong: walau POST masih terbuka, tidak ada dokumen yang dibuat (400).
try:
    k = S.post(B + "/api/v2/documents", json={}, auth=A, timeout=30).status_code
    hasil(k == 405, "pembuatan dokumen lewat API /api/v2/documents ditolak (HTTP %s; diharapkan 405)" % k)
except Exception as e:
    print("  (lewati) uji API dokumen:", e)

print("RINGKAS", L["lulus"], L["gagal"])
PY
)
  echo "$out" | grep -E '^  (OK|GAGAL|\(lewati\)|\(catatan\))'
  lulus=$((lulus + $(sed -n 's/^RINGKAS \([0-9]*\) .*/\1/p' <<< "$out")))
  gagal=$((gagal + $(sed -n 's/^RINGKAS [0-9]* \([0-9]*\)/\1/p' <<< "$out")))

  # ── bersihkan dataset uji (unggahan biasa & unggahan sisipan, termasuk sisa uji sebelumnya) ──
  out=$(docker exec -i -e GEOMDB_SANDI="$sandi" -e GEOMDB_HOST="$hdj" "$dj" "$py" - <<'PY' 2>/dev/null
import os, requests
B = "http://localhost:8000"; A = ("admin", os.environ["GEOMDB_SANDI"])
S = requests.Session(); S.headers["Host"] = os.environ.get("GEOMDB_HOST") or "localhost"
n = 0
try:
    r = S.get(B + "/api/v2/datasets", params={"search": "geomdb_uji", "page_size": 100}, auth=A, timeout=30).json()
except Exception:
    r = {}
for d in r.get("datasets") or []:
    nm = d.get("name") or ""
    # hanya dataset buatan uji ini: geomdb_uji_normal_<waktu> dan nama sisipan yang memuat geomdb_uji_<pid>
    if nm.startswith("geomdb_uji_normal_") or ("geomdb_uji_" in nm and "touch" in nm):
        # DELETE /api/v2/datasets/<pk> dijawab 405 di GeoNode 4.x/5.x; hapus lewat resource service (diproses celery)
        if S.delete(B + "/api/v2/resources/%s/delete" % d["pk"], auth=A, timeout=30).status_code in (200, 202, 204):
            n += 1
print("DIHAPUS", n)
PY
)
  echo "  (catatan) $(sed -n 's/^DIHAPUS \([0-9]*\)/\1/p' <<< "$out") dataset uji dihapus (diproses celery)"

  # ── konfigurasi web: header & kebocoran versi (temuan VA umum; tanpa serangan) ──
  echo "== Konfigurasi web: header anti-clickjacking, kebocoran versi & Tomcat GeoServer"
  nx=$(kontainer_layanan "$p" geonode); gs=$(kontainer_layanan "$p" geoserver)
  hdr=""; [ -n "$nx" ] && hdr=$(web_header "$nx")
  if [ -z "$hdr" ]; then
    echo "  (lewati) header web: halaman depan GeoNode tidak terbaca lewat container nginx"
  else
    if anti_framing "$hdr"; then echo "  OK     halaman GeoNode mengirim header anti-clickjacking"; lulus=$((lulus + 1))
    else echo "  GAGAL  halaman GeoNode tanpa header anti-clickjacking (menu 3, key header-nginx)"; gagal=$((gagal + 1)); fi
    v=$(versi_nginx "$hdr")
    if [ -z "$v" ]; then echo "  OK     versi nginx tidak ditampilkan"; lulus=$((lulus + 1))
    else echo "  GAGAL  nginx menampilkan versinya ($v) (menu 3, key header-nginx)"; gagal=$((gagal + 1)); fi
  fi
  if [ -n "$gs" ]; then
    tc=$(versi_tomcat "$gs")
    if [ -z "$tc" ]; then echo "  OK     halaman error GeoServer tanpa versi Tomcat"; lulus=$((lulus + 1))
    else echo "  GAGAL  halaman error GeoServer menampilkan $tc (menu 3, key tomcat-info)"; gagal=$((gagal + 1)); fi
    tc=$(tomcat_kontainer "$gs")
    if [ -z "$tc" ]; then echo "  (lewati) versi Tomcat di container GeoServer tidak terbaca"
    elif tomcat_usang "$tc"; then
      echo "  GAGAL  Tomcat $tc di GeoServer tertinggal rilis keamanan (perlu >= $TOMCAT_AMAN) (menu 3, key image-geoserver)"
      gagal=$((gagal + 1))
    else echo "  OK     Tomcat $tc di GeoServer tidak tertinggal rilis keamanan yang relevan"; lulus=$((lulus + 1)); fi
  fi
  if [ -n "$nx" ]; then
    v=$(nginx_kontainer "$nx")
    if [ -z "$v" ]; then echo "  (lewati) versi nginx tidak terbaca"
    elif nginx_usang "$v"; then
      echo "  GAGAL  nginx $v tertinggal rilis keamanan (perlu >= $NGINX_AMAN) (menu 3, key image-nginx)"; gagal=$((gagal + 1))
    else echo "  OK     nginx $v tidak tertinggal rilis keamanan"; lulus=$((lulus + 1)); fi
  fi

  # ── GeoServer: advisory 23-11-2026 (rantai RCE tanpa login) dan mitigasinya; tanpa serangan ──
  if [ -n "$gs" ]; then
    echo "== GeoServer: advisory 23-11-2026 & mitigasi"
    v=$(docker exec "$gs" sh -c 'ls /usr/local/tomcat/webapps/geoserver/WEB-INF/lib 2>/dev/null' </dev/null | sed -n 's/^gs-main-\([0-9][0-9.]*[0-9]\)\.jar$/\1/p' | head -n1)
    if [ -z "$v" ]; then echo "  (lewati) versi GeoServer tidak terbaca"
    elif ! gs_rantai_rce "$v"; then echo "  OK     GeoServer $v tidak terdampak advisory 23-11-2026"; lulus=$((lulus + 1))
    else
      echo "  GAGAL  GeoServer $v terdampak advisory 23-11-2026 - tertutup hanya dengan mengganti image (menu 1 memberi saran)"
      gagal=$((gagal + 1))
      rmst=$(rememberme_kontainer "$gs")
      if [ "$rmst" = aktif ]; then
        echo "  GAGAL  filter remember-me GeoServer aktif dengan key bawaan (menu 3, key mitigasi-geoserver)"; gagal=$((gagal + 1))
      else echo "  OK     filter remember-me GeoServer tidak aktif (mitigasi)"; lulus=$((lulus + 1)); fi
      if [ -n "$nx" ]; then
        for u in "${UJI_MITIGASI[@]}"; do
          k=$(web_kode "$nx" "$u")
          if [ "$k" = 403 ]; then echo "  OK     nginx menolak ${u%%&*}... (403)"; lulus=$((lulus + 1))
          else echo "  GAGAL  nginx tidak menolak ${u%%&*}... (HTTP $k) (menu 3, key mitigasi-geoserver)"; gagal=$((gagal + 1)); fi
        done
      fi
    fi
  fi

  # ── Berbagi pakai data: terbuka untuk instansi lain tanpa login/pengecualian, tertutup di sisi kita ──
  if [ -n "$nx" ]; then
    echo "== Berbagi pakai data: terbuka untuk instansi lain, tertutup di sisi kita"
    while IFS='|' read -r st teks; do
      case "$st" in
        OK) echo "  OK     $teks"; lulus=$((lulus + 1)) ;;
        PERINGATAN) echo "  GAGAL  $teks"; gagal=$((gagal + 1)) ;;
        CATATAN) echo "  (catatan) $teks" ;;
        *) echo "  (lewati) $teks" ;;
      esac
    done < <(periksa_berbagi "$nx" "$(docker exec "$dj" sh -c 'echo "$SITEURL"' </dev/null 2>/dev/null)" "$gs" uji)
  fi

  # ── Django & celah yang tidak bisa ditambal alat ini (dari penambal di kontainer django) ──
  echo "== Django & celah GeoNode yang perlu upgrade"
  out=$(status_kode_aman "$dj")
  baris=$(grep -m1 '^  Django ' <<< "$out")
  case "$baris" in
    "") echo "  (lewati) versi Django tidak terbaca" ;;
    *RENTAN*|*END-OF-LIFE*) echo "  GAGAL  ${baris#  }"; gagal=$((gagal + 1)) ;;
    *) echo "  OK     ${baris#  }"; lulus=$((lulus + 1)) ;;
  esac
  while read -r baris; do
    [ -n "$baris" ] || continue
    echo "  GAGAL  ${baris#- } (tidak bisa di-patch; upgrade GeoNode)"; gagal=$((gagal + 1))
  done < <(grep -E '^    - GHSA' <<< "$out")
  echo
  echo "Hasil uji keamanan: LULUS $lulus, GAGAL $gagal."
  if [ "$gagal" -gt 0 ]; then
    echo "Ada yang masih terbuka. Jalankan menu 3 (Amankan server: patch kode, lalu hardening - key yang"
    echo "disebut di baris GAGAL)."
    return 3
  fi
  echo "Semua uji lulus: celah K1..K6 tertutup, konfigurasi web aman, dan service tetap terbuka untuk berbagi pakai."
}

# ── Upgrade GeoNode 4.4.x → 5.1.1 otomatis (menu 6 → 1) dan rollback-nya (menu 6 → 3, atau menu 6 di 5.x) ─────────
# Prinsip: folder GeoNode 4.x TIDAK diubah; 5.1.1 disiapkan di folder baru dengan rahasia & nama project yang sama
# (volume data dipakai ulang, migrasi database berjalan otomatis). Sebelum 5.1.1 dijalankan: pg_dumpall (4.x masih
# berjalan) dan salinan SEMUA volume project (4.x sudah berhenti, jadi konsisten), masing-masing diperiksa keutuhannya.
# Jumlah data (dataset/peta/dokumen, user, grup, layer & style GeoServer) dibandingkan sebelum/sesudah. Gagal di
# tengah jalan: 4.x dijalankan lagi (tahap 3) atau rollback ditawarkan (tahap 4-5). Tiap tahap yang mengubah sesuatu
# ditanyakan dulu; -y tidak melewati pertanyaan itu.
URL_UPGRADE="https://github.com/GeoNode/geonode/archive/refs/tags/$VERSI_UPGRADE.tar.gz"
RAHASIA_UPGRADE=(ADMIN_PASSWORD GEOSERVER_ADMIN_PASSWORD POSTGRES_PASSWORD GEONODE_DATABASE_PASSWORD
                 GEONODE_GEODATABASE_PASSWORD SECRET_KEY OAUTH2_CLIENT_ID OAUTH2_CLIENT_SECRET)
# Setelan .env 4.x yang dibawa ke .env 5.x (hanya bila kuncinya ada di keduanya dan nilainya berbeda).
BAWA_UPGRADE=(SITEURL HTTP_HOST HTTPS_HOST HTTP_PORT HTTPS_PORT PUBLIC_PORT LETSENCRYPT_MODE RESOLVER ALLOWED_HOSTS
  CSRF_TRUSTED_ORIGINS SECURE_PROXY_SSL_HEADER GEOSERVER_WEB_UI_LOCATION GEOSERVER_PUBLIC_LOCATION GEOSERVER_PUBLIC_HOST
  GEOSERVER_PUBLIC_PORT GEOSERVER_ADMIN_USER ADMIN_USERNAME ADMIN_EMAIL POSTGRES_USER GEONODE_DATABASE
  GEONODE_DATABASE_USER GEONODE_DATABASE_SCHEMA GEONODE_GEODATABASE GEONODE_GEODATABASE_USER GEONODE_GEODATABASE_SCHEMA
  DATABASE_HOST DATABASE_PORT DATABASE_URL GEODATABASE_URL ACCOUNT_OPEN_SIGNUP ACCOUNT_APPROVAL_REQUIRED
  ACCOUNT_EMAIL_REQUIRED ACCOUNT_CONFIRM_EMAIL_ON_GET EMAIL_ENABLE DJANGO_EMAIL_BACKEND DJANGO_EMAIL_HOST
  DJANGO_EMAIL_PORT DJANGO_EMAIL_HOST_USER DJANGO_EMAIL_HOST_PASSWORD DJANGO_EMAIL_USE_TLS DJANGO_EMAIL_USE_SSL
  DEFAULT_FROM_EMAIL DEFAULT_MAX_UPLOAD_SIZE DEFAULT_MAX_PARALLEL_UPLOADS_PER_USER CLIENT_RESULTS_LIMIT
  API_LIMIT_PER_PAGE INITIAL_MEMORY MAXIMUM_MEMORY TIME_ZONE)
TANDA_SUDAH_UPGRADE=JANGAN-DIJALANKAN-SUDAH-UPGRADE.txt  # ditaruh di folder 4.x sesudah upgrade (dihapus saat rollback)

kontainer_proyek() {  # $1 = project, $2 = service → nama container, juga yang sedang berhenti / restart
  docker ps -a --filter "label=com.docker.compose.project=$1" --filter "label=com.docker.compose.service=$2" \
    --format '{{.Names}}' | head -n1
}
layanan_sehat() { local c; c=$(kontainer_proyek "$1" "$2"); [ -n "$c" ] && kontainer_sehat "$c"; }
kb_bebas() { df -Pk "$1" 2>/dev/null | awk 'NR == 2 {print $4}'; }
compose_di() { (cd "$1" && shift && docker compose "$@"); }  # $1 = folder project, sisanya argumen docker compose

volume_proyek() {  # $1 = project → volume bernama milik project (label compose + mount container), tanpa -tmp & anonim
  { docker volume ls -q --filter "label=com.docker.compose.project=$1"
    docker ps -aq --filter "label=com.docker.compose.project=$1" \
      | xargs -r docker inspect -f '{{range .Mounts}}{{if eq .Type "volume"}}{{.Name}}{{"\n"}}{{end}}{{end}}'
  } 2>/dev/null | grep -vE '^$|^[0-9a-f]{64}$|-tmp$' | sort -u
}

# Backup/restore volume dengan GNU tar --numeric-owner dari image django GeoNode (Ubuntu): pemilik file disimpan
# sebagai angka. tar BusyBox (alpine) memetakan nama "postgres" ke uid 70, padahal PostgreSQL di image GeoNode
# memakai uid 999 - volume database hasil restore-nya tidak bisa dibuka PostgreSQL.
tar_vol() {  # $1 = image, $2 = volume, $3 = folder backup, $4 = buat | pulihkan | ukuran (KB)
  case "$4" in
    buat) docker run --rm -u 0:0 --entrypoint tar -v "$2":/d:ro -v "$3":/c "$1" --numeric-owner -czf "/c/$2.tgz" -C /d . ;;
    pulihkan) docker run --rm -u 0:0 --entrypoint sh -v "$2":/d -v "$3":/c:ro "$1" -c \
        'rm -rf /d/* /d/.[!.]* /d/..?* 2>/dev/null; [ -z "$(ls -A /d)" ] && tar --numeric-owner -xzpf "/c/$0.tgz" -C /d' "$2" ;;
    ukuran) docker run --rm -u 0:0 --entrypoint du -v "$2":/d:ro "$1" -sk /d 2>/dev/null | cut -f1 ;;
  esac
}

unduh_kode() {  # $1 = curl | wget, $2 = URL .tar.gz, $3 = folder tujuan
  if [ "$1" = curl ]; then curl -fsSL "$2"; else wget -qO- "$2"; fi | tar xz --strip-components=1 -C "$3"
}

hitung_data() {  # $1 = project, $2 = database GeoNode → "kunci=jumlah" per baris (dibandingkan sebelum/sesudah)
  local db gs d
  db=$(kontainer_layanan "$1" db); gs=$(kontainer_layanan "$1" geoserver)
  pg_q "$db" "$2" "SELECT resource_type || '=' || count(*) FROM base_resourcebase GROUP BY resource_type ORDER BY 1"
  pg_q "$db" "$2" "SELECT 'user=' || count(*) FROM people_profile"
  pg_q "$db" "$2" "SELECT 'grup=' || count(*) FROM groups_groupprofile"
  [ -n "$gs" ] || return 0
  d=$(gs_folder_data "$gs")
  echo "layer_geoserver=$(docker exec "$gs" sh -c 'find "$0/workspaces" -name layer.xml 2>/dev/null | wc -l' "$d" </dev/null 2>/dev/null | tr -dc 0-9)"
  echo "style_geoserver=$(docker exec "$gs" sh -c 'find "$0" -path "*/styles/*.xml" 2>/dev/null | wc -l' "$d" </dev/null 2>/dev/null | tr -dc 0-9)"
}

bandingkan_data() {  # $1 = hitungan sebelum, $2 = sesudah → tabel; 1 bila ada yang berkurang atau tidak terbaca
  local k a b hasil=0
  while IFS='=' read -r k a; do
    [ -n "$k" ] || continue
    b=$(grep -m1 "^$k=" <<< "$2" | cut -d= -f2)
    if [[ $a =~ ^[0-9]+$ ]] && [[ $b =~ ^[0-9]+$ ]] && [ "$b" -ge "$a" ]; then
      printf '    OK         %-16s %7s -> %s\n' "$k" "$a" "$b"
    else
      printf '    BERKURANG  %-16s %7s -> %s\n' "$k" "$a" "${b:-tidak terbaca}"; hasil=1
    fi
  done <<< "$1"
  return $hasil
}

gs_rest_crs() {  # $1 = container GeoServer: aturan REST /rest/crs untuk folder data lama → 0 ditambah, 2 sudah ada, 1 gagal
  local gs=$1 r
  r="$(gs_folder_data "$gs")/security/rest.properties"
  docker exec "$gs" grep -q '^/rest/crs;' "$r" </dev/null 2>/dev/null && { echo "  Aturan REST /rest/crs GeoServer sudah ada."; return 2; }
  if ! docker exec "$gs" grep -q '^/\*\*;GET,POST,DELETE,PUT=ROLE_ADMINISTRATOR' "$r" </dev/null 2>/dev/null; then
    echo "  PERINGATAN: baris /**;GET,POST,DELETE,PUT=ROLE_ADMINISTRATOR tidak ada di $r -"
    echo "              tambahkan aturan /rest/crs manual (README, Upgrade langkah 5)."; return 1
  fi
  docker exec "$gs" sh -c '[ -f "$0.sebelum-5x" ] || cp -p "$0" "$0.sebelum-5x"
    sed -i "/^\/\*\*;GET,POST,DELETE,PUT=ROLE_ADMINISTRATOR/i /rest/crs;GET=IS_AUTHENTICATED_FULLY\n/rest/crs/**;GET=IS_AUTHENTICATED_FULLY" "$0"' \
    "$r" </dev/null 2>/dev/null
  docker exec "$gs" grep -q '^/rest/crs;' "$r" </dev/null 2>/dev/null || { echo "  PERINGATAN: aturan /rest/crs gagal ditambahkan."; return 1; }
  echo "  Aturan REST /rest/crs ditambahkan (salinan lama: rest.properties.sebelum-5x)."
}

upgrade_batal() {  # $1 = folder 4.x, $2 = file status: gagal di tahap 3 (data belum diubah) → jalankan lagi GeoNode 4.x
  proses "Menjalankan lagi GeoNode 4.x" compose_di "$1" up -d
  env_set "$2" STATUS batal
  echo "Upgrade dibatalkan. GeoNode 4.x berjalan lagi dengan data yang sama; volume tidak diubah."
}

upgrade_geonode() {  # menu 6 → 1
  local p dj gs db cel nx wd induk B C st tgl versi unduh="" py_host="" img dbn situs host skema email cf x a b k i
  local vols=() kbs=() bawa=() beda=() total=0 bebas henti=0 pakai_ulang=0 hasil_up=0 patch_lama bind
  local dbimg pg_lama pg_baru gis_lama="" gis_baru sebelum sesudah args
  p=$(proyek_tunggal) || return 1
  dj=$(kontainer_layanan "$p" django); gs=$(kontainer_layanan "$p" geoserver); db=$(kontainer_layanan "$p" db)
  [ -n "$dj" ] && [ -n "$db" ] || { echo "ERROR: container django / db project \"$p\" tidak berjalan."; return 1; }
  wd=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$dj")
  versi=$(docker exec "$dj" sh -c 'python3 -c "import geonode;print(geonode.__version__)" 2>/dev/null || python -c "import geonode;print(geonode.__version__)"' </dev/null 2>/dev/null | tail -n1)
  tgl=$(date +%Y%m%d-%H%M)
  induk=$(dirname "$wd")
  B=${GEOMDB_UPGRADE_FOLDER:-$wd-$VERSI_UPGRADE}
  C=${GEOMDB_UPGRADE_CADANGAN:-$induk/cadangan-upgrade-$p-$tgl}
  img=$(docker inspect -f '{{.Image}}' "$dj")  # image django 4.x (Ubuntu, GNU tar): alat backup/restore volume
  dbn=$(env_nilai "$wd/.env" GEONODE_DATABASE); dbn=${dbn:-geonode}
  situs=$(env_nilai "$wd/.env" SITEURL); skema=${situs%%://*}; host=${situs#*://}; host=${host%%/*}; host=${host%%:*}
  email=$(env_nilai "$wd/.env" ADMIN_EMAIL)

  echo "== Upgrade GeoNode ${versi:-?} -> $VERSI_UPGRADE · project Docker \"$p\" ($wd)"
  echo
  echo "Tahap 1 dari 5: pemeriksaan (belum ada yang diubah)"
  case "$versi" in
    4.4.*) echo "  OK      GeoNode $versi (jalur resmi 4.4.x -> 5.x)" ;;
    4.*) echo "  ERROR   GeoNode $versi: naik dulu ke 4.4.4, baru ke 5.x (wiki resmi \"Upgrade from GeoNode 4 to 5\")."; henti=1 ;;
    5.*) echo "  ERROR   GeoNode $versi sudah 5.x."; henti=1 ;;
    *) echo "  ERROR   versi GeoNode tidak terbaca dari $dj."; henti=1 ;;
  esac
  if [ $henti = 0 ] && { [ ! -d "$wd" ] || [ ! -f "$wd/.env" ]; }; then
    echo "  ERROR   folder project Docker ($wd) atau .env-nya tidak ditemukan."; henti=1
  fi
  [ $henti = 1 ] && { echo; echo "Upgrade tidak bisa dimulai. Tidak ada yang diubah."; return 1; }
  if pg_siap_sekarang "$db"; then echo "  OK      PostgreSQL ($db) menjawab"
  else echo "  ERROR   PostgreSQL ($db) tidak menjawab - pg_dumpall tidak bisa dibuat."; henti=1; fi
  kontainer_sehat "$dj" && echo "  OK      django ($dj) sehat" || echo "  CATATAN django ($dj) tidak berstatus healthy"
  if docker compose version >/dev/null 2>&1; then echo "  OK      docker compose v2"
  else echo "  ERROR   perintah \"docker compose\" (v2) tidak ada."; henti=1; fi
  command -v wget >/dev/null 2>&1 && unduh=wget; command -v curl >/dev/null 2>&1 && unduh=curl
  case "$unduh" in
    curl) curl -fsIL -m 30 "$URL_UPGRADE" >/dev/null 2>&1 ;;
    wget) wget -q -T 30 --spider "$URL_UPGRADE" >/dev/null 2>&1 ;;
    *) false ;;
  esac && echo "  OK      kode GeoNode $VERSI_UPGRADE bisa di-download (GitHub)" \
       || { echo "  ERROR   $URL_UPGRADE tidak terjangkau (perlu internet dan curl/wget)."; henti=1; }
  if command -v python3 >/dev/null 2>&1; then py_host=python3; echo "  OK      python3 di server (untuk create-envfile.py)"
  else echo "  OK      create-envfile.py dijalankan di image django 4.x (python3 tidak ada di server)"; fi
  if [ -w "$induk" ]; then echo "  OK      $induk bisa ditulis"
  else echo "  ERROR   $induk tidak bisa ditulis user $(id -un) - jalankan dengan sudo."; henti=1; fi
  if [ "$B" = "$wd" ]; then echo "  ERROR   folder 5.x sama dengan folder 4.x."; henti=1
  elif [ -e "$B" ]; then
    if [ -f "$B/.geomdb-upgrade-persiapan" ]; then pakai_ulang=1; echo "  OK      $B berisi persiapan sebelumnya (dipakai ulang)"
    else echo "  ERROR   $B sudah ada (bukan buatan alat ini). Pindahkan, atau: GEOMDB_UPGRADE_FOLDER=/folder/lain $0 upgrade"; henti=1; fi
  fi
  echo "  ...     menghitung ukuran volume project (baca saja)"
  mapfile -t vols < <(volume_proyek "$p")
  if [ ${#vols[@]} -eq 0 ]; then echo "  ERROR   volume data project \"$p\" tidak ditemukan."; henti=1; fi
  for x in "${vols[@]}"; do
    k=$(tar_vol "$img" "$x" "" ukuran); k=${k:-0}; kbs+=("$k"); total=$((total + k))
  done
  bebas=$(kb_bebas "$induk")
  if [ "${bebas:-0}" -lt $((total + 2097152)) ]; then
    echo "  ERROR   ruang disk di $induk: bebas $((${bebas:-0} / 1024)) MB, perlu ±$((total / 1024 + 2048)) MB untuk backup."; henti=1
  else echo "  OK      ruang disk untuk backup: perlu ±$((total / 1024)) MB, bebas $((bebas / 1024)) MB"; fi
  x=$(docker info -f '{{.DockerRootDir}}' 2>/dev/null); bebas=$(kb_bebas "${x:-/var/lib/docker}")
  [ "${bebas:-0}" -ge 6291456 ] || echo "  CATATAN ruang Docker (${x:-?}) bebas $((${bebas:-0} / 1024)) MB; image $VERSI_UPGRADE butuh ±3-5 GB."
  bind=$(docker ps -q --filter "label=com.docker.compose.project=$p" \
    | xargs -r docker inspect -f '{{range .Mounts}}{{if eq .Type "bind"}}{{.Source}}{{"\n"}}{{end}}{{end}}' 2>/dev/null \
    | grep -vE "^$|^/var/run/docker.sock$|^/etc/(localtime|timezone)$|^$wd/" | sort -u)
  if [ -n "$bind" ]; then
    echo "  CATATAN folder server yang di-mount container 4.x (tidak di-backup alat ini & tidak dipasang compose 5.x):"
    sed 's/^/            /' <<< "$bind"
  fi
  if [ $henti = 1 ]; then echo; echo "Upgrade tidak bisa dimulai. Tidak ada yang diubah."; return 1; fi
  patch_lama=$(tambalan_terpasang "$dj" | tr '\n' ' '); patch_lama=${patch_lama% }

  echo
  echo "Rencana:"
  echo "  GeoNode 4.x   : $wd  (TIDAK diubah; tetap ada untuk rollback)"
  echo "  GeoNode $VERSI_UPGRADE : $B  (folder baru; .env dengan rahasia & nama project yang sama)"
  echo "  Backup        : $C  (pg_dumpall + ${#vols[@]} volume, ±$((total / 1024)) MB sebelum dikompres)"
  echo "  Volume        : ${vols[*]}"
  [ -n "$patch_lama" ] && echo "  Patch 4.x     : $patch_lama (ditawarkan lagi sesudah upgrade)"
  echo "  Jeda layanan  : dari tahap 3 (backup volume) sampai tahap 4 selesai (migrasi database), biasanya 15-45 menit"
  echo
  konfirmasi "Lanjut ke tahap 2 (persiapan: download GeoNode $VERSI_UPGRADE & image-nya; GeoNode 4.x tetap berjalan)?" y \
    || { echo "Dibatalkan. Tidak ada yang diubah."; return 0; }

  echo
  echo "Tahap 2 dari 5: persiapan di $B (GeoNode 4.x tetap berjalan)"
  if [ $pakai_ulang = 1 ] && [ -f "$B/create-envfile.py" ] && [ -f "$B/docker-compose.yml" ]; then
    echo "  Kode GeoNode $VERSI_UPGRADE sudah ada (persiapan sebelumnya)."
  else
    mkdir -p "$B" && touch "$B/.geomdb-upgrade-persiapan" || { echo "ERROR: $B tidak bisa dibuat."; return 1; }
    proses "Download kode GeoNode $VERSI_UPGRADE" unduh_kode "$unduh" "$URL_UPGRADE" "$B" \
      || { echo "ERROR: download gagal. GeoNode 4.x tidak diubah."; return 1; }
  fi
  for x in create-envfile.py .env.sample docker-compose.yml; do
    [ -f "$B/$x" ] || { echo "ERROR: $B/$x tidak ada - kode GeoNode $VERSI_UPGRADE tidak lengkap."; return 1; }
  done
  # .env 5.x dari .env.sample-nya sendiri (create-envfile.py), dengan rahasia 4.x - seperti langkah manual yang teruji.
  args=(--noinput --hostname "${host:-localhost}"
        --geonodepwd "$(env_nilai "$wd/.env" ADMIN_PASSWORD)" --geoserverpwd "$(env_nilai "$wd/.env" GEOSERVER_ADMIN_PASSWORD)"
        --pgpwd "$(env_nilai "$wd/.env" POSTGRES_PASSWORD)" --dbpwd "$(env_nilai "$wd/.env" GEONODE_DATABASE_PASSWORD)"
        --geodbpwd "$(env_nilai "$wd/.env" GEONODE_GEODATABASE_PASSWORD)" --clientid "$(env_nilai "$wd/.env" OAUTH2_CLIENT_ID)"
        --clientsecret "$(env_nilai "$wd/.env" OAUTH2_CLIENT_SECRET)" --secret_key "$(env_nilai "$wd/.env" SECRET_KEY)")
  [ "$skema" = https ] && args+=(--https --email "${email:-admin@$host}")
  rm -f "$B/.env"
  if [ -n "$py_host" ]; then (cd "$B" && python3 create-envfile.py "${args[@]}") >/dev/null 2>&1
  else docker run --rm -u 0:0 --entrypoint python3 -v "$B":/w -w /w "$img" create-envfile.py "${args[@]}" >/dev/null 2>&1; fi
  [ -s "$B/.env" ] || { echo "ERROR: create-envfile.py gagal membuat $B/.env. GeoNode 4.x tidak diubah."; return 1; }
  chmod 600 "$B/.env"
  env_set "$B/.env" COMPOSE_PROJECT_NAME "$p"
  for k in "${RAHASIA_UPGRADE[@]}"; do
    a=$(env_nilai "$wd/.env" "$k"); b=$(env_nilai "$B/.env" "$k")
    if [ -z "$a" ]; then echo "  CATATAN $k tidak ada di .env 4.x: nilai baru dibuat"
    elif [ "$a" != "$b" ]; then beda+=("$k"); fi
  done
  if [ ${#beda[@]} -gt 0 ]; then
    echo "ERROR: rahasia di .env 5.x tidak sama dengan 4.x (${beda[*]}). Periksa $B/.env. GeoNode 4.x tidak diubah."; return 1
  fi
  echo "  OK      rahasia sama dengan 4.x (password, SECRET_KEY, klien OAuth2); COMPOSE_PROJECT_NAME=$p"
  for k in "${BAWA_UPGRADE[@]}"; do
    env_ada "$wd/.env" "$k" && env_ada "$B/.env" "$k" || continue
    a=$(env_mentah "$wd/.env" "$k"); [ "$a" = "$(env_mentah "$B/.env" "$k")" ] || { env_set "$B/.env" "$k" "$a"; bawa+=("$k"); }
  done
  if [ ${#bawa[@]} -gt 0 ]; then
    echo "  Setelan 4.x yang dibawa ke .env 5.x:"
    for k in "${bawa[@]}"; do
      if [[ $k =~ PASSWORD|SECRET|_URL$ ]]; then echo "    $k = (sama dengan 4.x)"; else echo "    $k = $(env_mentah "$B/.env" "$k")"; fi
    done
  fi
  case "$(env_nilai "$B/.env" BROKER_URL)" in  # 5.x memakai Redis, bukan RabbitMQ
    amqp*) env_set "$B/.env" BROKER_URL redis://redis:6379/0; env_set "$B/.env" CELERY_RESULT_BACKEND redis://redis:6379/1 ;;
  esac
  x=$(grep -oE '^[A-Za-z_][A-Za-z0-9_]*=' "$wd/.env" | tr -d = | sort -u | while read -r k; do env_ada "$B/.env" "$k" || echo "$k"; done \
      | grep -vE '^(COMPOSE_FILE|BROKER_URL|CELERY_RESULT_BACKEND|RABBITMQ_.*)$' | paste -sd' ' -)
  if [ -n "$x" ]; then
    echo "  CATATAN $(wc -w <<< "$x") kunci .env 4.x tidak ada di .env 5.x dan tidak dibawa (umumnya fitur yang sudah dihapus di 5.x;"
    echo "          periksa bila Anda sendiri yang menambahkan/mengubahnya):"
    fold -s -w 100 <<< "$x" | sed 's/^/            /'
  fi
  cf=docker-compose.yml
  if [ -f "$wd/$BERKAS_PG" ]; then  # image PostgreSQL pengganti dari menu 3: database tetap di image yang sama
    cp -p "$wd/$BERKAS_PG" "$B/"; cf+=":$BERKAS_PG"
    echo "  Image PostgreSQL 4.x ($(sed -n 's/^ *image: *//p' "$B/$BERKAS_PG")) ikut dipakai ($BERKAS_PG)."
  fi
  if [ -f "$wd/docker-compose.override.yml" ]; then
    echo "  Folder 4.x punya docker-compose.override.yml (pengaturan tambahan buatan sendiri)."
    if konfirmasi "  Salin ke folder 5.x? (n bila isinya khusus 4.x; bisa disalin manual nanti)" n; then
      cp -p "$wd/docker-compose.override.yml" "$B/"; cf+=":docker-compose.override.yml"
    fi
  fi
  if [ "$cf" = docker-compose.yml ]; then sed -i '/^COMPOSE_FILE=/d' "$B/.env"; else env_set "$B/.env" COMPOSE_FILE "$cf"; fi
  echo "  Perbandingan .env (4.x | 5.x):"
  for k in SITEURL HTTP_HOST HTTPS_HOST HTTP_PORT HTTPS_PORT LETSENCRYPT_MODE COMPOSE_PROJECT_NAME; do
    printf '    %-21s %s | %s\n' "$k" "$(env_nilai "$wd/.env" "$k")" "$(env_nilai "$B/.env" "$k")"
  done
  konfirmasi "Lanjut dengan .env ini? (bisa diperiksa dulu di terminal lain: $B/.env)" y \
    || { echo "Berhenti. GeoNode 4.x tidak diubah; menu 6 lagi memakai ulang persiapan di $B."; return 0; }
  if ! proses "Download image GeoNode $VERSI_UPGRADE (docker compose pull; sekali, bisa 10-20 menit)" compose_di "$B" pull -q; then
    echo "  Sebagian image belum ter-download; saat dijalankan akan diunduh/di-build lagi (jeda lebih lama)."
    konfirmasi "Tetap lanjut?" n || { echo "Berhenti. GeoNode 4.x tidak diubah."; return 0; }
  fi
  # Volume database dipakai ulang: seri PostgreSQL harus sama, PostGIS image 5.x tidak boleh lebih lama dari katalog.
  dbimg=$(compose_di "$B" config 2>/dev/null | awk '/^  db:$/ {f = 1; next} f && /^  [^ ]/ {f = 0} f && /^    image:/ {print $2; exit}')
  pg_lama=$(pg_versi "$db"); pg_lama=${pg_lama%%.*}
  pg_baru=$(docker run --rm --entrypoint postgres "$dbimg" --version 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)?' | head -n1)
  pg_baru=${pg_baru%%.*}
  if [ -z "$dbimg" ] || [ -z "$pg_baru" ] || [ "$pg_lama" != "$pg_baru" ]; then
    echo "ERROR: PostgreSQL 4.x = ${pg_lama:-?}, image db 5.x (${dbimg:-?}) = ${pg_baru:-?}: volume database tidak bisa dipakai"
    echo "       langsung. Upgrade dihentikan sebelum GeoNode 4.x dihentikan; tidak ada yang diubah."; return 1
  fi
  for x in $(pg_q "$db" postgres "SELECT datname FROM pg_database WHERE datallowconn AND datname <> 'template0'"); do
    a=$(pg_q "$db" "$x" "SELECT extversion FROM pg_extension WHERE extname = 'postgis'")
    if [ -n "$a" ] && { [ -z "$gis_lama" ] || versi_lt "$gis_lama" "$a"; }; then gis_lama=$a; fi
  done
  gis_baru=$(docker run --rm --entrypoint sh "$dbimg" -c 'f=$(find /usr -name postgis.control 2>/dev/null | head -n1)
    [ -n "$f" ] && sed -n "s/^default_version *= *.\([0-9.]*\).*/\1/p" "$f"' 2>/dev/null)
  if [ -n "$gis_lama" ] && { [ -z "$gis_baru" ] || versi_lt "$gis_baru" "$gis_lama"; }; then
    echo "ERROR: PostGIS di database $gis_lama, image db 5.x ($dbimg) ${gis_baru:-tanpa PostGIS}: katalog lebih baru dari"
    echo "       library-nya. Upgrade dihentikan sebelum GeoNode 4.x dihentikan; tidak ada yang diubah."; return 1
  fi
  echo "  OK      database cocok: PostgreSQL $pg_lama, PostGIS ${gis_lama:-tidak dipakai} -> ${gis_baru:-?} ($dbimg)"

  echo
  echo "Tahap 3 dari 5: backup & hentikan GeoNode 4.x"
  echo "  Mulai di sini GeoNode tidak bisa diakses sampai tahap 4 selesai. Backup ke $C:"
  echo "  pg_dumpall (4.x masih berjalan), lalu salinan ${#vols[@]} volume sesudah 4.x berhenti (konsisten)."
  konfirmasi "Hentikan GeoNode 4.x dan mulai upgrade sekarang?" n \
    || { echo "Belum dihentikan. GeoNode 4.x tetap berjalan; menu 6 lagi memakai ulang persiapan di $B."; return 0; }
  mkdir -p "$C/volume" "$C/konfig-4x" && chmod 700 "$C" || { echo "ERROR: $C tidak bisa dibuat."; return 1; }
  st="$C/upgrade.status"; : > "$st"; chmod 600 "$st"
  for x in "PROYEK=$p" "FOLDER_LAMA=$wd" "FOLDER_BARU=$B" "VERSI_LAMA=$versi" "VERSI_BARU=$VERSI_UPGRADE" \
           "DATABASE=$dbn" "IMAGE_TAR=$img" "VOLUME=${vols[*]}" "PATCH_LAMA=$patch_lama" "WAKTU=$tgl" "STATUS=backup"; do
    env_set "$st" "${x%%=*}" "${x#*=}"
  done
  cp -p "$wd/.env" "$C/konfig-4x/" && cp -p "$wd"/docker-compose*.y*ml "$C/konfig-4x/" 2>/dev/null
  sebelum=$(hitung_data "$p" "$dbn"); printf '%s\n' "$sebelum" > "$C/data-sebelum.txt"
  echo "  Data sebelum upgrade: $(paste -sd' ' <<< "$sebelum")"
  proses "pg_dumpall semua database (GeoNode 4.x masih berjalan)" pg_dumpall_gz "$db" "$C/pg_dumpall.sql.gz" \
    && gzip -t "$C/pg_dumpall.sql.gz" 2>/dev/null \
    && [ "$(gzip -dc "$C/pg_dumpall.sql.gz" 2>/dev/null | head -c 200 | wc -c)" -ge 50 ] \
    || { env_set "$st" STATUS batal; echo "ERROR: pg_dumpall gagal. GeoNode 4.x masih berjalan; tidak ada yang diubah."; return 1; }
  if ! proses "Menghentikan GeoNode 4.x (docker compose down, TANPA -v: volume tetap)" compose_di "$wd" down \
     || [ -n "$(docker ps -q --filter "label=com.docker.compose.project=$p")" ]; then
    echo "ERROR: GeoNode 4.x tidak berhenti sepenuhnya."; upgrade_batal "$wd" "$st"; return 1
  fi
  i=0
  for x in "${vols[@]}"; do
    if ! proses "Backup volume $x (±$((kbs[i] / 1024)) MB)" tar_vol "$img" "$x" "$C/volume" buat \
       || ! proses "Memeriksa keutuhan backup $x" gzip -t "$C/volume/$x.tgz"; then
      echo "ERROR: backup volume $x gagal."; upgrade_batal "$wd" "$st"; return 1
    fi
    i=$((i + 1))
  done
  env_set "$st" STATUS cadangan
  echo "$st" > "$PENUNJUK_UPGRADE" 2>/dev/null || true
  echo "  Backup lengkap & utuh: $C ($(du -sh "$C" 2>/dev/null | cut -f1))"

  echo
  echo "Tahap 4 dari 5: menjalankan GeoNode $VERSI_UPGRADE (migrasi database berjalan otomatis)"
  env_set "$st" STATUS berjalan
  echo "Sudah di-upgrade ke GeoNode $VERSI_UPGRADE ($B) pada $tgl. Database di volume sudah dimigrasi: JANGAN jalankan
docker compose di folder ini. Kembali ke 4.x hanya lewat: $0 rollback-upgrade (memulihkan volume dari $C)." \
    > "$wd/$TANDA_SUDAH_UPGRADE" 2>/dev/null
  proses "docker compose up -d (folder $VERSI_UPGRADE)" compose_di "$B" up -d || hasil_up=1
  until tunggu_sampai "Menunggu django sehat (migrasi database; biasanya 5-20 menit)" 1800 10 layanan_sehat "$p" django; do
    x=$(kontainer_proyek "$p" django)
    [ -n "$x" ] && { echo "  20 baris terakhir log $x:"; docker logs --tail 20 "$x" 2>&1 | sed 's/^/    /'; }
    konfirmasi "django belum sehat. Tunggu 30 menit lagi?" y && continue
    if konfirmasi "Rollback ke GeoNode 4.x sekarang (semua volume dipulihkan dari backup)?" n; then rollback_jalan "$st"; return 1; fi
    echo "Dibiarkan. Rollback kapan saja: menu 6, atau $0 rollback-upgrade"; return 1
  done
  [ $hasil_up = 0 ] || proses "docker compose up -d (service yang menunggu django)" compose_di "$B" up -d
  tunggu_sampai "Menunggu GeoServer sehat" 900 5 layanan_sehat "$p" geoserver \
    || echo "  PERINGATAN: GeoServer belum sehat - lihat: docker logs $(kontainer_proyek "$p" geoserver)"

  echo
  echo "Tahap 5 dari 5: pemeriksaan & pembenahan sesudah upgrade"
  dj=$(kontainer_layanan "$p" django); gs=$(kontainer_layanan "$p" geoserver); db=$(kontainer_layanan "$p" db)
  cel=$(kontainer_layanan "$p" celery); nx=$(kontainer_layanan "$p" geonode)
  x=$(docker exec "$dj" sh -c 'python3 -c "import geonode;print(geonode.__version__)"' </dev/null 2>/dev/null)
  echo "  GeoNode sekarang: ${x:-?}"
  if [ -n "$gs" ]; then
    gs_rest_crs "$gs"
    [ $? = 0 ] && proses "Restart GeoServer (aturan REST baru)" docker restart "$gs" \
      && tunggu_sampai "Menunggu GeoServer sehat" 900 5 kontainer_sehat "$gs"
  fi
  if [ "$(pg_status_ekstensi "$db")" = tertinggal ] \
     && konfirmasi "Ekstensi PostGIS lebih lama dari image 5.x. Update sekarang (ALTER EXTENSION ... UPDATE; backup sudah ada)?" y; then
    pg_perbarui_ekstensi "$db"
  fi
  sesudah=$(hitung_data "$p" "$dbn"); printf '%s\n' "$sesudah" > "$C/data-sesudah.txt"
  echo "  Jumlah data (sebelum -> sesudah):"
  if ! bandingkan_data "$sebelum" "$sesudah"; then
    echo "  PERINGATAN: ada data yang berkurang atau tidak terbaca sesudah upgrade."
    if konfirmasi "Rollback ke GeoNode 4.x sekarang (semua volume dipulihkan dari backup)?" y; then rollback_jalan "$st"; return 1; fi
  fi
  if [ -n "$nx" ]; then
    echo "  Halaman depan GeoNode: HTTP $(web_kode "$nx" /) · WMS GetCapabilities: HTTP $(web_kode "$nx" "/geoserver/ows?service=WMS&request=GetCapabilities")"
  fi
  env_set "$st" STATUS selesai
  echo
  echo "Upgrade ke GeoNode $VERSI_UPGRADE selesai."
  if [[ " $patch_lama " == *" tambal "* ]] \
     && konfirmasi "4.x memakai patch GeoMDB. Pasang patch upload metadata (menu 2 → 1; disarankan di 5.x, termasuk patch GeoMDB)?" y; then
    KONTAINER="$dj $cel" "$0" tambal-unggah -y
  fi
  echo "GeoNode $VERSI_UPGRADE membawa nginx & Django yang perlu di-update dan port yang terbuka (menu 1 melaporkannya)."
  if konfirmasi "Jalankan menu 3 (Amankan server: update Django, lalu hardening Docker) sekarang?" y; then
    KONTAINER="$dj $cel" "$0" amankan
  fi
  echo
  echo "Backup tetap di $C dan folder 4.x di $wd. Rollback: menu 6, atau $0 rollback-upgrade"
  echo "(semua perubahan sesudah $tgl ikut hilang). Hapus keduanya hanya bila 5.x sudah terbukti berjalan beberapa hari."
}

rollback_jalan() {  # $1 = upgrade.status: hentikan 5.x, pulihkan semua volume dari backup, jalankan lagi folder 4.x
  local st=$1 C p lama baru img v x gagal=0
  C=$(dirname "$st"); p=$(env_nilai "$st" PROYEK); lama=$(env_nilai "$st" FOLDER_LAMA); baru=$(env_nilai "$st" FOLDER_BARU)
  img=$(env_nilai "$st" IMAGE_TAR)
  docker image inspect "$img" >/dev/null 2>&1 || img=$(docker images -q geonode/geonode 2>/dev/null | head -n1)
  [ -n "$img" ] || { echo "ERROR: image GeoNode (alat restore) tidak ada. Tidak ada yang diubah."; return 1; }
  echo
  echo "== Rollback ke GeoNode $(env_nilai "$st" VERSI_LAMA) ($lama), data saat backup $(env_nilai "$st" WAKTU)"
  [ -f "$baru/docker-compose.yml" ] && proses "Menghentikan GeoNode $(env_nilai "$st" VERSI_BARU)" compose_di "$baru" down
  x=$(docker ps -q --filter "label=com.docker.compose.project=$p")
  [ -z "$x" ] || proses "Menghentikan container project $p yang tersisa" docker stop $x
  for v in $(env_nilai "$st" VOLUME); do
    docker volume inspect "$v" >/dev/null 2>&1 || docker volume create "$v" >/dev/null
    proses "Restore volume $v" tar_vol "$img" "$v" "$C/volume" pulihkan || { gagal=1; echo "ERROR: restore volume $v gagal."; }
  done
  if [ $gagal = 1 ]; then
    echo "Rollback berhenti sebelum GeoNode 4.x dijalankan. Backup di $C tidak berubah: ulangi $0 rollback-upgrade."; return 1
  fi
  rm -f "$lama/$TANDA_SUDAH_UPGRADE"
  proses "Menjalankan lagi GeoNode 4.x" compose_di "$lama" up -d
  tunggu_sampai "Menunggu django 4.x sehat" 1200 10 layanan_sehat "$p" django \
    || echo "PERINGATAN: django 4.x belum sehat - lihat: docker logs $(kontainer_proyek "$p" django)"
  env_set "$st" STATUS rollback
  if [ -f "$C/data-sebelum.txt" ]; then
    echo "  Jumlah data (sebelum upgrade -> sesudah rollback):"
    bandingkan_data "$(cat "$C/data-sebelum.txt")" "$(hitung_data "$p" "$(env_nilai "$st" DATABASE)")"
  fi
  echo "Rollback selesai: GeoNode $(env_nilai "$st" VERSI_LAMA) berjalan lagi dengan data saat backup."
  x=$(env_nilai "$st" PATCH_LAMA)
  if [ -n "$x" ] && konfirmasi "Pasang lagi patch yang dulu terpasang di 4.x ($x)?" y; then
    for v in $x; do KONTAINER="$(kontainer_layanan "$p" django) $(kontainer_layanan "$p" celery)" "$0" "$v" -y; done
  fi
  echo "Folder $baru tidak dipakai lagi dan boleh dihapus; backup $C juga, bila 4.x sudah dipastikan normal."
}

rollback_upgrade() {  # menu 6 → 3 (4.x) / menu 6 (5.x) / perintah rollback-upgrade
  local st=${GEOMDB_UPGRADE_STATUS:-} C p v j
  [ -n "$st" ] || st=$(upgrade_status)
  if [ -z "$st" ] || [ ! -f "$st" ]; then
    echo "Tidak ada catatan upgrade alat ini di server ($PENUNJUK_UPGRADE). Bila backup ada di tempat lain:"
    echo "  GEOMDB_UPGRADE_STATUS=/jalur/cadangan-upgrade-<project>-<waktu>/upgrade.status $0 rollback-upgrade"
    return 1
  fi
  C=$(dirname "$st"); p=$(env_nilai "$st" PROYEK)
  case "$(env_nilai "$st" STATUS)" in
    cadangan|berjalan|selesai) ;;
    rollback) echo "Upgrade $(env_nilai "$st" WAKTU) sudah di-rollback sebelumnya."; return 0 ;;
    *) echo "Backup upgrade $(env_nilai "$st" WAKTU) tidak lengkap (status: $(env_nilai "$st" STATUS)): GeoNode 4.x tidak"
       echo "pernah dijalankan ulang sebagai 5.x, jadi tidak ada yang perlu di-rollback."; return 1 ;;
  esac
  echo "Rollback upgrade project \"$p\":"
  echo "  Backup      : $C ($(du -sh "$C" 2>/dev/null | cut -f1)), dibuat $(env_nilai "$st" WAKTU)"
  echo "  GeoNode 4.x : $(env_nilai "$st" FOLDER_LAMA) ($(env_nilai "$st" VERSI_LAMA))"
  echo "  GeoNode 5.x : $(env_nilai "$st" FOLDER_BARU) (dihentikan; folder tidak dihapus)"
  echo "  Volume      : $(env_nilai "$st" VOLUME)"
  [ -f "$(env_nilai "$st" FOLDER_LAMA)/.env" ] || { echo "ERROR: folder GeoNode 4.x tidak ada lagi - rollback otomatis tidak bisa."; return 1; }
  for v in $(env_nilai "$st" VOLUME); do
    proses "Memeriksa keutuhan backup $v" gzip -t "$C/volume/$v.tgz" \
      || { echo "ERROR: backup volume $v rusak atau hilang. Rollback dibatalkan; tidak ada yang diubah."; return 1; }
  done
  echo
  echo "PERHATIAN: semua perubahan SESUDAH $(env_nilai "$st" WAKTU) (dataset, dokumen, user, setelan baru) akan hilang."
  read -r -p "Ketik nama project ($p) untuk rollback, atau Enter untuk batal: " j || j=""
  [ "$j" = "$p" ] || { echo "Dibatalkan. Tidak ada yang diubah."; return 0; }
  rollback_jalan "$st"
}

if [ "$AKSI" = upgrade ]; then upgrade_geonode; exit $?; fi
if [ "$AKSI" = rollback-upgrade ]; then rollback_upgrade; exit $?; fi
if [ "$AKSI" = perketat ]; then perketat; exit $?; fi
if [ "$AKSI" = kembalikan ]; then kembalikan; exit $?; fi
if [ "$AKSI" = uji-aman ]; then uji_aman; exit $?; fi

CEK_SAJA=0; case "$AKSI" in cek|cek-aman|cek-semua) CEK_SAJA=1 ;; esac
[ "$AKSI" = amankan ] && { echo "== Tahap 1 dari 2: patch keamanan kode GeoNode + Django"; echo; }
echo "Container GeoNode: ${DAFTAR[*]}"
BERUBAH=()
BASI=()
GAGAL=0
for nama in "${DAFTAR[@]}"; do
  echo "== $nama"
  py=$(python_kontainer "$nama")
  if [ -z "$py" ]; then echo "   ERROR: python tidak ditemukan"; GAGAL=1; continue; fi
  ENV_MODUL=()
  if [ -n "$MODUL" ]; then  # modul tambalan unggah disalin ke kontainer; penambal memasangnya ke paket geonode
    if docker cp "$MODUL" "$nama:$MODUL_KONTAINER" >/dev/null 2>&1; then
      ENV_MODUL=(-e "GEOMDB_MODUL=$MODUL_KONTAINER")
    elif [ "$AKSI" = tambal-unggah ]; then
      echo "   ERROR: $MODUL gagal disalin ke container"; GAGAL=1; continue
    fi
  fi
  if [ -n "$MODUL_MDB" ]; then  # modul + XSLT tambalan CSW ISO 19115-3, dengan cara yang sama
    docker exec -u root "$nama" rm -rf "$XSLT_KONTAINER" >/dev/null 2>&1  # docker cp ke folder yang ada = subfolder
    if docker cp "$MODUL_MDB" "$nama:$MODUL_MDB_KONTAINER" >/dev/null 2>&1        && docker cp "$XSLT_MDB" "$nama:$XSLT_KONTAINER" >/dev/null 2>&1; then
      ENV_MODUL+=(-e "GEOMDB_MDB_MODUL=$MODUL_MDB_KONTAINER" -e "GEOMDB_XSLT=$XSLT_KONTAINER")
    elif [ "$AKSI" = tambal-mdb ]; then
      echo "   ERROR: $MODUL_MDB / $XSLT_MDB gagal disalin ke container"; GAGAL=1; continue
    fi
  fi
  if [ -n "$MODUL_AMAN" ]; then  # modul tambalan keamanan, dengan cara yang sama
    if docker cp "$MODUL_AMAN" "$nama:$MODUL_AMAN_KONTAINER" >/dev/null 2>&1; then
      ENV_MODUL+=(-e "GEOMDB_AMAN_MODUL=$MODUL_AMAN_KONTAINER")
    elif [ "$AKSI_PENAMBAL" = tambal-aman ]; then
      echo "   ERROR: $MODUL_AMAN gagal disalin ke container"; GAGAL=1; continue
    fi
  fi
  [ -n "${GEOMDB_LEWATI_DJANGO:-}" ] && ENV_MODUL+=(-e GEOMDB_LEWATI_DJANGO=1)  # tambal-aman tanpa menaikkan Django
  keluaran=$(docker exec -i -u root ${ENV_MODUL[@]+"${ENV_MODUL[@]}"} "$nama" "$py" - "$AKSI_PENAMBAL" < "$PENAMBAL" 2>&1)
  kode=$?
  [ ${#ENV_MODUL[@]} -gt 0 ] && docker exec -u root "$nama" rm -rf "$MODUL_KONTAINER" "$MODUL_MDB_KONTAINER" "$XSLT_KONTAINER" "$MODUL_AMAN_KONTAINER" >/dev/null 2>&1
  echo "$keluaran" | sed 's/^/   /'
  # kode/paket yang berubah harus dimuat ulang walau langkah berikutnya gagal (mis. tambal-aman: kode K1..K6 tertambal,
  # Django gagal diunduh)
  grep -qE '^(Di-patch|Di-update|Dilepas|Kode asli GeoNode di-restore)' <<< "$keluaran" && BERUBAH+=("$nama")
  case "$kode" in
    0) ;;
    2|3) [ "$CEK_SAJA" = 1 ] || GAGAL=1 ;;  # pada cek/cek-aman/cek-semua, 2/3 hanyalah status
    *) GAGAL=1 ;;
  esac
  berkas=$(head -n1 <<< "$keluaran" | sed -n 's/^GeoNode .* | //p')
  modul_aman=${berkas%/catalogue/models.py}/security/geomdb_aman.py  # dipasang/diperbarui oleh tambalan keamanan
  if [ -n "$berkas" ] && { kode_lebih_baru "$nama" "$berkas" || kode_lebih_baru "$nama" "$modul_aman"; }; then
    BASI+=("$nama")
    echo "   File kode diubah setelah container ini dimulai - prosesnya masih memakai kode LAMA."
  fi
done

# Kontainer GeoNode sering berbagi berkas kode (volume /usr/src/geonode): kontainer yang tidak "diubah" bisa ikut
# berubah karena berkasnya sama. Proses baru memakai kode baru setelah dimulai ulang, jadi setelah ada perubahan
# SEMUA kontainer GeoNode dimulai ulang; tanpa perubahan, yang dimulai ulang hanya kontainer yang prosesnya basi.
ULANG=()
if [ ${#BERUBAH[@]} -gt 0 ]; then
  ULANG=("${DAFTAR[@]}")
  echo
  echo "Kode berubah (lewat: ${BERUBAH[*]}). SEMUA container GeoNode perlu DI-RESTART agar perubahan dipakai,"
  echo "karena container bisa berbagi file kode yang sama: ${ULANG[*]}"
elif [ ${#BASI[@]} -gt 0 ]; then
  ULANG=("${BASI[@]}")
  echo
  echo "Container berikut masih menjalankan kode lama dan perlu DI-RESTART: ${ULANG[*]}"
fi
if [ "$AKSI" = cek-aman ] || [ "$AKSI" = cek-semua ]; then
  cek_konfigurasi_geoserver
fi
if [ ${#ULANG[@]} -gt 0 ] && [ "$CEK_SAJA" = 1 ]; then  # cek tidak pernah mengubah apa pun
  echo "Jalankan: docker restart ${ULANG[*]}   (atau pasang lewat $0, yang menawarkan restart)"
elif [ ${#ULANG[@]} -gt 0 ]; then
  echo "(django & celery berhenti sebentar, beberapa detik)."
  jawab=y
  if [ "$YA" != "-y" ]; then read -r -p "Restart sekarang? [y/N] " jawab; fi
  if [[ "$jawab" =~ ^[yY]$ ]]; then
    docker restart "${ULANG[@]}" >/dev/null && echo "Di-restart: ${ULANG[*]}"
  else
    echo "Belum di-restart. Jalankan sendiri: docker restart ${ULANG[*]}"
  fi
fi
if [ "$AKSI" = amankan ]; then  # tahap 2: perketat (hanya butir yang masih terbuka; berhenti sendiri bila gagal)
  echo; echo "== Tahap 2 dari 2: hardening konfigurasi server (Docker)"; echo
  perketat; k=$?
  [ "$GAGAL" = 0 ] || echo "Catatan: tahap 1 (patch kode) tidak sepenuhnya berhasil - lihat pesan di atas."
  exit $(( GAGAL || k ))
fi
exit $GAGAL
