# Patch GeoNode untuk GeoMDB

*Patches for GeoNode used with the GeoMDB metadata tools: a one-line fix for a GeoNode bug (4.2.5 → master) where
`metadata_uploaded_preserve` stores `metadata_xml` as a Python bytes repr, an optional GeoNode 5.x patch that
makes ISO 19139 XML uploaded through the GeoNode UI be served complete by CSW, and an optional GeoNode 5.x patch that
makes CSW serve ISO 19115-3:2018 (MDB) like GeoNetwork, converted with GeoNetwork's XSLT on Saxon-HE, plus security
patches for GeoNode 4.x – 5.1.x (command injection, SSRF, unsafe XML, stored XSS, asset path traversal, document API),
Django security updates, and Docker hardening for GeoServer, PostgreSQL and nginx (patched images, a temporary
mitigation for the November 2026 GeoServer advisories, security headers, hidden server versions).
Instructions below are in Indonesian.*

Alat untuk **admin server GeoNode**. Ada tiga patch metadata dan satu paket [keamanan](#keamanan):

| Patch | Untuk apa | GeoNode |
|---|---|---|
| **GeoMDB (preserve)** | Memperbaiki bug mode *preserve*: mode yang membuat CSW GeoNode menyajikan metadata lengkap apa adanya. Wajib untuk *Kirim ke GeoNode* di plugin QGIS **GeoMDB – Metadata Editor**. | 4.2.5 – master |
| **Upload metadata UI** | XML ISO 19139 yang di-upload lewat UI GeoNode (*Edit → Upload Metadata*) tersaji **lengkap** di CSW dan download ISO, tanpa API. Sudah termasuk patch GeoMDB. | 5.x |
| **CSW ISO 19115-3 (MDB)** | CSW GeoNode juga menyajikan **ISO 19115-3:2018** (`outputSchema=http://standards.iso.org/iso/19115/-3/mdb/2.0`), hasil konversi XSLT seperti GeoNetwork, lolos XSD + Schematron resmi. Berdiri sendiri, bisa dipasang bersama dua patch lainnya. | 5.x |

**Panduan bergambar** (PowerPoint, 44 slide): langkah demi langkah dengan screenshot GeoNode 5.1.1 asli dan kotak
perintah yang bisa disalin, termasuk keamanan (K1–K6, Django, advisory GeoServer 23-11-2026 & mitigasinya), berbagi pakai data, hardening
Docker, temuan scanner VA, dan upgrade 4.x → 5.x —
[`docs/Panduan-Penambalan-GeoNode-GeoMDB.pptx`](docs/Panduan-Penambalan-GeoNode-GeoMDB.pptx).

## Download

```bash
git clone https://github.com/hariHK1/geonode-tambal-preserve.git
cd geonode-tambal-preserve
```

atau tanpa git:

```bash
curl -fsSL https://github.com/hariHK1/geonode-tambal-preserve/archive/refs/heads/main.tar.gz | tar xz
cd geonode-tambal-preserve-main
```

| File | Fungsi |
|---|---|
| `tambal-geonode-preserve.sh` | Dijalankan di **server Docker**. Menu pilihan; mencari semua container GeoNode (django, celery, …) lalu menjalankan patcher di masing-masing. |
| `tambal_preserve.py` | Patcher. Dijalankan di dalam environment Python GeoNode, otomatis lewat script di atas, atau langsung untuk GeoNode tanpa Docker. |
| `geomdb_unggah.py` | Modul patch upload metadata. Dipasang patcher ke `geonode/catalogue/geomdb_unggah.py`. |
| `geomdb_mdb.py` | Modul patch CSW ISO 19115-3. Dipasang ke `geonode/catalogue/geomdb_mdb.py`. |
| `geomdb_aman.py` | Modul patch keamanan. Dipasang ke `geonode/security/geomdb_aman.py`. |
| `xslt-mdb/` | XSLT konversi ISO 19139 → ISO 19115-3 (GeoNetwork + perbaikan GeoMDB, lihat `xslt-mdb/SUMBER.md`). Dipasang ke `geonode/catalogue/geomdb_xslt/`. |

## Pemakaian (GeoNode dengan Docker)

Jalankan tanpa argumen. Versi GeoNode yang sedang berjalan **terdeteksi otomatis** (ditanya hanya bila tidak
terdeteksi), lalu muncul **satu menu per tugas**. Nomornya **sama untuk GeoNode 4.x dan 5.x**; pilihan yang khusus 5.x
tetap tampil dengan tanda *(hanya GeoNode 5.x)*.

```bash
./tambal-geonode-preserve.sh
```

```
GeoNode 5.x - pilih tugas:
  1) Cek semuanya          status patch, celah keamanan & konfigurasi server (tidak mengubah apa pun)
  2) Patch metadata        upload metadata UI, GeoMDB (preserve), CSW ISO 19115-3
  3) Amankan server        patch kode rentan + Django, lalu hardening Docker (hanya butir yang masih terbuka)
  4) Uji keamanan          simulasi serangan & berbagi pakai, lalu dibersihkan
  5) Uninstall / rollback  uninstall patch, rollback konfigurasi Docker, restore kode asli
  6) Upgrade ke 5.x        otomatis ke GeoNode 5.1.1, dengan konfirmasi; data di-backup dulu   (hanya di 4.x)
  0) Keluar
```

**Menu 3 (Amankan server)** berjalan dua tahap: (1) patch kode GeoNode yang masih rentan + Django, tanpa
pertanyaan; (2) hardening konfigurasi Docker, ditanya per butir, hanya butir yang masih terbuka. Server yang sudah
di-hardening tidak ditanya ulang (cukup satu baris keterangan; image & ekstensi PostgreSQL tetap diperiksa). Sesudah
upgrade GeoNode, menu 3 sekaligus memasang ulang patch kode yang hilang. Kedua tahap tetap bisa dijalankan sendiri
lewat command line `tambal-aman` dan `perketat`.

Menu 2 dan 5 punya pilihan lanjutan:

| Menu 2 · Patch metadata | Menu 5 · Uninstall / rollback |
|---|---|
| 2 → 1 Upload metadata UI (**disarankan**, 5.x; termasuk 2 → 2) | 5 → 1 Uninstall patch upload metadata (5.x) |
| 2 → 2 GeoMDB (preserve) saja | 5 → 2 Uninstall patch CSW ISO 19115-3 (5.x) |
| 2 → 3 CSW ISO 19115-3 / MDB (opsional, 5.x) | 5 → 3 Uninstall patch keamanan |
| | 5 → 4 Rollback konfigurasi Docker (batalkan tahap 2 menu 3) |
| | 5 → 5 Restore kode asli GeoNode (uninstall semua patch kode) |

atau langsung dengan perintahnya (sama untuk versi apa pun; perintah 5.x ditolak di 4.x dengan kode 2):

```bash
./tambal-geonode-preserve.sh cek-semua        # menu 1: status patch + celah keamanan + konfigurasi server
./tambal-geonode-preserve.sh cek              # status patch semua container GeoNode, tidak mengubah apa pun
./tambal-geonode-preserve.sh tambal           # patch GeoMDB (preserve)
./tambal-geonode-preserve.sh tambal-unggah    # patch upload metadata UI (termasuk patch GeoMDB)
./tambal-geonode-preserve.sh pulihkan-unggah  # uninstall patch upload metadata; patch GeoMDB tetap
./tambal-geonode-preserve.sh tambal-mdb       # patch CSW ISO 19115-3 (MDB)
./tambal-geonode-preserve.sh pulihkan-mdb     # uninstall patch CSW ISO 19115-3
./tambal-geonode-preserve.sh cek-aman         # celah kode K1..K6, Django + konfigurasi GeoServer, nginx, PostgreSQL & header web
./tambal-geonode-preserve.sh amankan          # menu 3: tambal-aman lalu hardening
./tambal-geonode-preserve.sh tambal-aman      # patch keamanan pada kode yang masih rentan + Django ke rilis keamanan terbaru
./tambal-geonode-preserve.sh pulihkan-aman    # uninstall patch keamanan (Django kembali ke versi asli)
./tambal-geonode-preserve.sh perketat         # hardening konfigurasi Docker (image GeoServer/nginx/PostgreSQL, mitigasi, Tomcat, registrasi)
./tambal-geonode-preserve.sh kembalikan       # batalkan hardening
./tambal-geonode-preserve.sh uji-aman         # simulasi serangan K1..K6 + cek header/versi web & mitigasi, lalu dibersihkan
./tambal-geonode-preserve.sh pulihkan         # restore kode asli GeoNode (uninstall semua patch)
./tambal-geonode-preserve.sh upgrade          # menu 6 → 1: upgrade GeoNode 4.4.x ke 5.1.1 (selalu bertanya dulu)
./tambal-geonode-preserve.sh rollback-upgrade # kembali ke 4.x dari backup upgrade (ketik nama project untuk lanjut)
./tambal-geonode-preserve.sh panduan-upgrade  # cetak langkah upgrade manual, tidak mengubah apa pun
```

- Setelah ada perubahan, script menanyakan dulu sebelum me-restart container. Tambahkan `-y` untuk langsung
  me-restart (django & celery berhenti beberapa detik).
- Pilih container sendiri bila perlu: `KONTAINER="django4geonode celery4geonode" ./tambal-geonode-preserve.sh cek`.
- **django dan celery wajib di-patch semua.** Pemrosesan upload metadata berjalan di celery.

## Pemakaian (GeoNode tanpa Docker)

```bash
source /path/ke/virtualenv-geonode/bin/activate
python tambal_preserve.py cek | tambal | tambal-unggah | tambal-mdb | pulihkan-unggah | pulihkan-mdb | pulihkan
python tambal_preserve.py cek-aman | tambal-aman | pulihkan-aman
```

`geomdb_unggah.py`, `geomdb_mdb.py`, `geomdb_aman.py`, dan folder `xslt-mdb/` harus berada di folder yang sama dengan
`tambal_preserve.py` (atau isi jalurnya di variabel `GEOMDB_MODUL`, `GEOMDB_MDB_MODUL`, `GEOMDB_AMAN_MODUL`,
`GEOMDB_XSLT`). Tahap 2 menu 3 (hardening) dan menu 5 → 4 (konfigurasi Docker) hanya untuk GeoNode dengan Docker. Lalu restart service GeoNode dan celery (mis. `systemctl restart uwsgi celery`, sesuaikan
dengan server).

## Patch GeoMDB (preserve)

Di GeoNode 4.2.5 sampai versi terbaru (`master`), fungsi pembuat record CSW (`geonode/catalogue/models.py`)
menyimpan XML ber-preserve sebagai *bytes* ke kolom teks. Isinya menjadi `b'<gmd:MD_Metadata …'`, sehingga:

- record CSW dataset itu tidak bisa dibaca (`GetRecordById` format ISO → HTTP 500);
- setiap penyimpanan dataset berikutnya gagal (`Start tag expected, '<' not found`) dan dataset bisa berstatus
  `INVALID`.

Data spasial (layer, WMS/WFS) **tidak** terpengaruh, hanya metadata. Patch-nya **satu baris**:

```python
md_doc = etree.tostring(dlxml.fromstring(instance.metadata_xml))                       # sebelum
md_doc = etree.tostring(dlxml.fromstring(instance.metadata_xml), encoding="unicode")   # sesudah
```

Setelah di-patch, uji preserve pada **satu dataset** dulu. Di plugin GeoMDB: buka *Kirim ke GeoNode*, centang
**"Server GeoNode ini sudah ditambal"**, lalu *Perbarui*. Bila ternyata belum berhasil, plugin otomatis kembali ke mode
biasa dan me-restore record CSW-nya.

## Patch upload metadata UI (GeoNode 5.x)

Tanpa patch ini, XML yang di-upload lewat UI hanya dipakai GeoNode untuk mengisi beberapa field (judul, abstrak,
keyword, …); CSW dan download ISO dibuat ulang dari database, sehingga kualitas data, lineage, tahap proses,
sumber, edisi, kredit, skala, kontak organisasi, dan lisensi hilang. Mode preserve hanya bisa dinyalakan lewat API.

Setelah di-patch:

- **XML ISO 19139 yang di-upload otomatis dipertahankan** (preserve), baik lewat *Edit → Upload Metadata* maupun
  `.xml` yang ikut di-upload bersama data. XML FGDC / Dublin Core tetap diperlakukan seperti biasa.
- **XML dirapikan sebelum disajikan CSW**:
  - `fileIdentifier` diganti UUID dataset di GeoNode;
  - deklarasi `<?xml … encoding="UTF-8"?>` aman (sebelumnya membuat upload ber-preserve gagal);
  - lineage yang ditaruh di blok `dataQualityInfo` terpisah (plugin GeoMDB 1.0.5) dipindah ke blok pertama bila
    cakupannya sama, karena tampilan XSL GeoNode, OWSLib, dan banyak harvester hanya membaca blok pertama;
  - link GeoNode ditambahkan bila pasangan URL + protokolnya belum ada di XML: halaman dataset, download,
    WMS/WFS/WCS. Link yang sudah ditulis di XML tetap.
- **"Data Quality" di halaman GeoNode terisi**: lineage, dari blok `dataQualityInfo` mana pun (GeoNode hanya membaca
  blok pertama), ditambah ringkasan laporan kualitas, misalnya
  `1. Konsistensi domain – Kesesuaian format kode wilayah: lulus (49 dari 49 …)`.
- **Perubahan lewat form metadata GeoNode ikut ditulis ke XML.** Judul, abstrak, keyword, kategori, dan tanggal
  (beserta jenisnya) yang **diubah** di form ditulis ke XML yang dipertahankan, `dateStamp` di-update, lalu record
  CSW di-update. Field lain (kontak, wilayah, lisensi, …) tidak disinkronkan: ubah di GeoMDB lalu upload ulang XML.
- **GeoNode 5.0.x – 5.1.0: record CSW di-update setelah form metadata disimpan.** Di versi itu form tidak meng-update
  CSW sama sekali, juga untuk dataset biasa (GeoNode memperbaikinya di 5.1.1).
- Tampilan metadata XSL untuk dataset ber-preserve tidak lagi gagal ("Resource Metadata not available!").

Catatan:

- Dataset yang XML-nya di-upload **sebelum** di-patch: upload ulang XML-nya agar dipertahankan.
- XML disajikan apa adanya, jadi isinya harus sudah bersih. Contohnya, hapus sisa template ekspor plugin GeoMDB
  1.0.5 sebelum di-upload.
- Bagian yang diubah di kode GeoNode bertanda `# geomdb-unggah` (5 file + modul `catalogue/geomdb_unggah.py`).
  Setiap fungsi modul menangkap error-nya sendiri: kegagalan patch tidak menggagalkan penyimpanan dataset.

## Patch CSW ISO 19115-3 / MDB (GeoNode 5.x)

pycsw di GeoNode 5.x sudah punya profil ISO 19115-3 (`iso19115p3`), tetapi GeoNode tidak mengaktifkannya. Kalaupun
diaktifkan, isinya dibuat dari kolom database sehingga kualitas data, lineage, dan banyak elemen lain hilang.
Patch ini:

- **mengaktifkan profil itu**: `GetCapabilities` mengiklankan outputSchema
  `http://standards.iso.org/iso/19115/-3/mdb/2.0` dan typeName `mdb:MD_Metadata`;
- **mengonversi XML ISO 19139 dataset** (yang dipertahankan / preserve maupun buatan GeoNode) **dengan XSLT**, seperti
  GeoNetwork: XSLT konversi GeoNetwork dijalankan Saxon-HE (XSLT 2.0). `elementSetName` brief/summary dipotong dari
  hasil lengkapnya dengan XSLT CSW GeoNetwork.

Contoh request:

```
/catalogue/csw?service=CSW&version=2.0.2&request=GetRecordById&id=<UUID>&elementSetName=full&outputSchema=http://standards.iso.org/iso/19115/-3/mdb/2.0
/catalogue/csw?service=CSW&version=2.0.2&request=GetRecords&typeNames=mdb:MD_Metadata&resultType=results&outputSchema=http://standards.iso.org/iso/19115/-3/mdb/2.0
```

**Penyempurnaan atas XSLT GeoNetwork** (`xslt-mdb/geomdb-ke-mdb.xsl`; file GeoNetwork tidak disunting):

- *Sebelum konversi*, gmd dirapikan: urutan elemen disusun ulang menurut XSD ISO 19139, dan properti laporan
  kualitas yang dibungkus berlapis diratakan. XML ekspor plugin GeoMDB 1.0.5 yang tidak valid pun menjadi
  ISO 19115-3 yang valid.
- *Bug / celah GeoNetwork*: setiap hasil kualitas data tertulis **dua kali** (`DQ.xsl` menerapkan `gmd:result` dua
  kali); template `updateScope` yang tidak pernah terpanggil (nama mode salah); `associatedResource` kehilangan
  judul; bahasa sumber daya ditulis sebagai `otherLocale`; `dataSetURI` hilang bila sitasi tanpa
  `citedResponsibleParty`; elemen ekstensi codelist tanpa `code`/`conceptName`; `gco:LocalName` (tidak ada di
  ISO 19115-3) → `gco:ScopedName`; aturan ganda untuk `gmd:locale`; deklarasi `mda/1.0`.
- *Kelengkapan ISO 19115-1*: tanggal `creation` metadata (dari tanggal dataset dibuat di GeoNode), `gco:DateTime`
  untuk tanggal sitasi, `MD_Scope` untuk scope lineage, `characterEncoding` locale, dan elemen wajib
  `DQ_ConformanceResult` yang kosong ditandai `gco:nilReason`. Data yang tidak ada **tidak dikarang**.
- *Bug GeoNode*: kode peran berupa label ("Metadata Author", "Point of Contact") → kode ISO (`author`,
  `pointOfContact`); organisasi tanpa nama yang hanya membungkus satu orang → `CI_Individual`.
- Namespace mengikuti set ISO 19115-3:2018 yang diimpor XSD resmi `mds/2.0` (mdb, mds, cit, mrl, mrc, mac, mda, msr,
  srv = 2.0; lainnya 1.0); `xsi:schemaLocation` menunjuk `mdb/2.0/mdb.xsd` resmi.

Diuji pada XML buatan GeoNode 5.1.1, XML ber-preserve, ekspor lengkap & minimal geomdb-hub, dan ekspor plugin GeoMDB
1.0.5 (asli maupun setelah patch upload) dan 1.1.0: semuanya **valid XSD + Schematron ISO 19115-3:2018**, setiap
nilai sumber terbawa, dan jumlah elemen utama (laporan & hasil kualitas, tahap proses, sumber, link, keyword,
format, ekstensi) sama dengan sumbernya. Pengecualiannya disengaja: label peran diganti kode ISO, nama standar menjadi "ISO 19115-3:2018", dan
pihak tanpa nama dibuang.

Catatan:

- **Butuh paket `saxonche`** (Saxon-HE 13.1.1, sekitar 40 MB download / 110 MB terpasang per container). `tambal-mdb`
  memasangnya lewat pip bila belum ada, **perlu internet**. Saxon diuji dulu di proses terpisah; bila tidak berfungsi
  di CPU/OS server itu, tidak ada kode GeoNode yang diubah. `pulihkan-mdb` melepas saxonche lagi bila dulu dipasang
  oleh patcher ini. Server tanpa internet: download wheel `saxonche` (manylinux, versi Python GeoNode) di komputer
  lain, `pip install` di container, lalu jalankan `tambal-mdb`.
- **Memori**: Saxon dimuat per proses worker uwsgi saat rekaman ISO 19115-3 pertama diminta, sekitar **+120 MB per
  worker** yang pernah melayaninya. Worker didaur ulang uwsgi GeoNode (`max-requests`, `max-worker-lifetime`).
  Perhatikan batas memori container django bila ada.
- Output gmd (ISO 19139) dan format lain **tidak berubah**. Rekaman yang XML-nya rusak atau gagal dikonversi
  dibuat pycsw dari kolom database seperti biasa, dan sebabnya dicatat di log.
- brief/summary tidak lolos XSD karena elemen wajib (contact, dateInfo) memang tidak disertakan. Ini sama dengan
  GeoNetwork dan himpunan brief/summary CSW ISO AP.
- **Pihak tanpa nama dibuang.** Kontak yang nama individu, organisasi, dan jabatannya kosong (GeoNode menulisnya
  untuk akun yang profilnya belum diisi) tidak bisa dijadikan pihak ISO 19115-3. Lengkapi nama dan organisasi di
  profil akun GeoNode.
- Bagian yang diubah di kode GeoNode bertanda `# geomdb-mdb` (satu baris di `catalogue/views.py` + modul + folder
  XSLT).

## Keamanan

Menu yang dipakai bagian ini: **1** cek, **3** amankan server (patch kode, lalu hardening), **4** uji keamanan,
**5 → 3** uninstall patch keamanan, **5 → 4** rollback konfigurasi Docker. Nomornya sama di GeoNode 4.x dan 5.x.

### Celah kode GeoNode (menu 1 cek, 3 patch, 5 → 3 uninstall)

| | Celah | Rentan | Patch GeoMDB (setara perbaikan resmi) |
|---|---|---|---|
| **K1** | Injeksi perintah lewat nama layer upload (CVE-2026-33050): nama layer di GeoJSON/KML disisipkan ke perintah `ogr2ogr` yang dijalankan shell, sehingga user yang boleh meng-upload bisa menjalankan perintah di server | semua 4.x, 5.0.0 – 5.0.2 (advisory resmi: < 5.1.0) | argumen dikutip (`shlex.quote`) dan `ogr2ogr` dijalankan tanpa shell. Di 4.x yang di-patch paket `importer` |
| **K2** | SSRF lewat registrasi *Remote Service* dan `/proxy` (CVE-2026-39922): server GeoNode bisa disuruh mengambil URL jaringan dalam (database, metadata cloud `169.254.169.254`, service internal) | 4.0 – 4.4.x, 5.0.0 – 5.0.2 | URL ditolak bila bukan http(s), memuat userinfo, atau salah satu IP address-nya bukan URL publik. Host GeoServer/GeoNode sendiri tetap boleh lewat `/proxy` |
| **K3** | XML/SLD upload berisi DTD, entitas, XSLT, atau script | 4.x – 5.1.0 | XML ditolak bila memuat DOCTYPE, *processing instruction*, XSLT, elemen script/iframe/objek, atribut `on*`, atau URL `javascript:` |
| **K4** | XSS tersimpan di abstrak & field HTML metadata (CVE-2026-55649): script di abstrak dijalankan di browser pengunjung halaman dataset | 4.x, 5.0.0 – 5.0.2 | abstrak, tujuan, batasan, informasi tambahan, dan pernyataan kualitas data dibersihkan saat disimpan (daftar tag aman; script dan atribut berbahaya dibuang). Teks biasa tidak diubah |
| **K5** | Path traversal di link aset `/api/v2/assets/<pk>/link/<path>` (CVE-2026-65830): user yang punya satu aset bisa membaca file aset user lain, karena cek lama hanya menolak `/../` | 4.4.x, 5.0.0 – 5.0.2 | sama dengan perbaikan resmi 5.0.3: file yang diminta harus berada di dalam folder aset itu (`realpath` + `commonpath`); `../` di depan dan jalur absolut ditolak (HTTP 400) |
| **K6** | Pembuatan dokumen lewat API `POST /api/v2/documents` (GHSA-hw9r-6m78-w6h3): `doc_url` diambil server (SSRF ke URL dalam) dan `file_path` menunjuk file di server | 4.2 – 5.0.2 | sama dengan 5.0.3: API dokumen hanya menerima GET dan PATCH. Upload dokumen lewat UI (`/documents/upload`, juga dari URL) tetap jalan; script pihak lain yang membuat dokumen lewat API perlu beralih ke `/documents/upload` |

- **Hanya kode yang masih rentan yang di-patch.** Bagian yang sudah diperbaiki GeoNode sendiri dilaporkan
  "aman (sudah diperbaiki di GeoNode versi ini)" dan tidak diubah. Di GeoNode 5.1.1, K1–K6 sudah diperbaiki.
- **Django ikut dinaikkan** ke rilis keamanan terbaru serinya (pip `--no-deps`, paket lain tidak disentuh), di setiap
  container GeoNode. GeoNode 5.1.1 membawa Django 5.2.18, padahal Django 5.2.19 (3-11-2026) dan 5.2.20 (2-12-2026)
  menutup 13 celah, a.l. SQL injection di lookup `__range`/`__in` (CVE-2026-132092), penulisan file lewat
  `RasterField` (CVE-2026-124827), dan SSRF lewat `crs` GeoJSON (CVE-2026-111362). Versi asli dicatat dan di-rollback
  oleh menu 5 → 3. Butuh internet; server tanpa internet atau yang ingin melewatinya: `GEOMDB_LEWATI_DJANGO=1`. GeoNode 4.x
  memakai Django 4.2 yang dukungan keamanannya sudah berakhir (April 2026): dilaporkan, tidak bisa dinaikkan.
- **Celah yang hanya tertutup dengan upgrade** dilaporkan menu 1 dan 4 tetapi tidak di-patch: GHSA-fqpv-mq26-pr4j
  (pemeriksaan jenis file upload dokumen bisa dilewati; GeoNode < 5.0.3) dan GHSA-7vj5-f7gq-96m5 (XSS di GeoStory,
  mapstore-client < 4.4.5 atau 5.0.0 – 5.0.1). Perbaikan resminya perombakan besar, tidak bisa dibawa mundur dengan aman.
- Bagian yang diubah bertanda `# geomdb-aman`, file asli di-backup sebagai `*.geomdb-aman-asli`. Bila
  pemeriksaan setelah mem-patch gagal, semua file di-rollback.
- Patch ini **bukan pengganti upgrade**. GeoNode 4.x tidak lagi mendapat perbaikan keamanan, dan K1 tidak pernah
  diperbaiki untuk 4.x. Rencanakan [upgrade ke 5.x](#upgrade-geonode-4x-ke-5x).
- K5, K6, dan update Django (7-12-2026) diuji pada kode asli GeoNode 4.4.5, 5.0.2, 5.0.3, dan 5.1.1: menu 3
  mem-patch 4.4.5/5.0.2, 5.0.3/5.1.1 dilaporkan sudah diperbaiki, dan menu 5 → 3 me-rollback file identik dengan aslinya.
  **Belum diuji di server Docker yang berjalan**: jalankan menu 4 sesudah mem-patch.

### Konfigurasi Docker (menu 3 tahap 2 hardening, 5 → 4 rollback)

Menu 1 juga memeriksa konfigurasi yang tidak bisa diperbaiki dengan mem-patch kode. Tahap 2 menu 3 memperbaikinya, dengan
pertanyaan satu per satu. Sebelum tiap pertanyaan tampil penjelasan singkat bertanda key-nya:

```
[header-nginx]
  Masalah  : halaman GeoNode bisa dibingkai (iframe) situs lain (temuan VA 'Clickjacking') ...
  Perubahan: Content-Security-Policy frame-ancestors 'self' (+ domain yang Anda izinkan), X-Frame-Options ...
  Dampak   : peta/GeoStory GeoNode yang DI-EMBED (iframe) di situs LAIN berhenti tampil, kecuali ...
Tambahkan header keamanan di nginx GeoNode? [Y/n]
```

Yang diperiksa dan ditawarkan:

- **Image GeoServer** diganti versi yang sudah di-patch bila versinya terdampak celah GeoServer yang sudah dieksploitasi
  aktif: RCE CVE-2024-36401 (< 2.23.6, 2.24.0 – 2.24.3, 2.25.0 – 2.25.1), XXE CVE-2025-58360 (≤ 2.25.5,
  2.26.0 – 2.26.1), dan SQL injection GHSA-mqjf-5f49-2fjh (< 2.27.6, 2.28.0 – 2.28.4, 3.0.0). Sejak 23-11-2026 juga
  **advisory GeoServer yang bisa dirangkai menjadi eksekusi kode tanpa login** (GHSA-hgm3-wq4h-8vvq, -39mw-5chv-jh47,
  -rv5g-g2r9-58rj, -9wf2-fcgq-vxhq, dll.; < 2.27.7, 2.28.0 – 2.28.5, 3.0.0 – 3.0.1): baca file lewat WFS
  `GetFeatureById`, session admin palsu lewat key remember-me bawaan, lalu deserialisasi JDBC. Juga bila **Tomcat**
  di image itu tertinggal rilis keamanan (di bawah 9.0.122; temuan VA "Apache Tomcat 9.0.x < 9.0.NNN multiple
  vulnerabilities"). Target GeoNode 5.x: `2.28.6-latest` (Tomcat 9.0.123; teruji di GeoNode 5.1.1, untuk 5.0.x uji
  dulu di staging). GeoNode 4.x tetap di seri 2.27 (teruji 4.4.4): `2.27.7-latest` begitu geonode/geoserver
  merilisnya (alat ini memeriksanya di registry). **Per 7-12-2026 image itu belum ada**, sehingga `2.27.6-latest`
  hanya menutup celah lama. Untuk advisory 23-11-2026 di GeoNode 4.x ada dua pilihan: key
  `image-geoserver-228` (naik ke 2.28.6, **belum teruji di GeoNode 4.x**, bawaannya "tidak") atau mitigasi sementara
  di bawah. Solusi tuntasnya [upgrade ke GeoNode 5.x](#upgrade-geonode-4x-ke-5x).
  Versi Tomcat dibaca dengan `docker buildx imagetools` tanpa download image (bila tidak tersedia, image di-download).
  **Folder data GeoServer di-backup dulu** ke `<folder compose>/cadangan-geomdb-aman/`. Celah ini hanya tertutup
  dengan mengganti image: K3 mem-patch XML upload di kode GeoNode, bukan GeoServer, dan port `127.0.0.1` tidak
  menolong karena `/geoserver/` tetap dilayani nginx. Key `PERKETAT_HANYA=image-geoserver` mengganti image
  GeoServer saja.
- **Mitigasi sementara GeoServer** (`mitigasi-geoserver`): ditawarkan bila GeoServer tetap terdampak advisory
  23-11-2026 sesudah keputusan image di atas. (1) Filter **remember-me** dilepas dari filter chain GeoServer, sesuai
  mitigasi resmi advisory. Data dir GeoNode memasangnya di chain `web` dengan key bawaan `geoserver`, padahal siapa
  pun yang bisa membaca data dir bisa memalsukan session admin. Barisnya di `security/config.xml` dijadikan komentar
  bertanda (file di-backup dulu); GeoServer dibuat ulang agar membacanya. (2) **nginx menolak (403)** parameter
  `service` bergaris miring (`x/WFS`, juga dalam bentuk `%XX`), stored query `GetFeatureById` berisi `< > " '`,
  serta `/geoserver/rest/resource` dan `/geoserver/rest/security` dari luar. GeoNode memanggil REST GeoServer lewat
  URL internal, jadi tidak terpengaruh. Dampaknya: centang "ingat saya" di login GeoServer tidak berlaku lagi.
  **Ini mitigasi, bukan perbaikan**: nginx tidak bisa menyaring badan POST, jadi varian lewat POST tetap terbuka
  sampai image diganti. Menu 5 → 4 mengaktifkan remember-me lagi. Bila sementara itu setting keamanan GeoServer
  disimpan ulang lewat UI, marker-nya hilang dan remember-me tetap mati; menu 5 → 4 memberitahukannya.
- **Image nginx** (`image-nginx`): nginx di image `geonode/nginx` yang tertinggal rilis keamanan (di bawah 1.31.9;
  1.30.x di bawah 1.30.7) diganti `geonode/nginx:1.31.9-latest`. GeoNode 5.1.1 membawa nginx 1.31.7, yang terkena
  a.l. kerusakan memori di flow control HTTP/2 (CVE-2026-123007) dan use-after-free di resolver (CVE-2026-123634);
  HTTP/2 aktif bawaan di image GeoNode. Konfigurasi & sertifikat di volume nginx tetap dipakai. Sesudahnya alat ini
  memeriksa nginx menjawab dengan versi baru; bila tidak, semuanya dibatalkan. Menyembunyikan versi (`header-nginx`)
  tidak menutup celah ini. Di GeoNode 4.x (nginx 1.26.3) bawaannya "tidak" karena **belum teruji**. CVE-2026-132779
  (TLS 1.3 + `ssl_early_data`, tidak aktif di GeoNode) baru tertutup di 1.31.10.
- **Port GeoServer hanya `127.0.0.1`.** Port yang dibuka Docker melewati ufw, jadi GeoServer bisa diakses langsung
  dari luar tanpa lewat nginx/GeoNode. **Port PostgreSQL** (service `db`) juga diikat ke `127.0.0.1` bila terbuka —
  database cukup diakses antar-container.
- **CSRF admin GeoServer aktif** (whitelist = host `SITEURL`), **JSONP mati**, **CORS baca-saja untuk semua origin**
  (`csrf-geoserver`): CSRF GeoServer hanya berlaku di halaman admin (Wicket), service OGC & REST tidak terpengaruh.
  CORS dinyalakan untuk semua origin dengan GET/POST/HEAD/OPTIONS tanpa kredensial, menggantikan JSONP: aplikasi web
  instansi lain tetap bisa memakai WMS/WFS langsung dari browser tanpa daftar domain, tetapi tidak bisa menumpang
  session login user. Lihat [Berbagi pakai data](#berbagi-pakai-data).
- **Self-signup akun ditutup** (`ACCOUNT_OPEN_SIGNUP=False`): akun dibuat Walidata/admin. Celah yang butuh
  login (K1, K3) tidak bisa dipakai orang luar yang mendaftar sendiri.
- **Image PostgreSQL** (service `db`) diganti image resmi `postgis/postgis:<seri>-<minor PostGIS>-alpine` bila lebih
  baru — lihat di bawah.
- **Versi Tomcat disembunyikan** (`tomcat-info`): halaman error GeoServer menampilkan versi Tomcat, juga lewat URL
  publik `https://domain/geoserver/…`. `server.xml` dari image yang dipakai disalin, ditambah
  `ErrorReportValve showReport="false" showServerInfo="false"`, lalu dipasang hanya-baca. File di image tidak diubah.
  Key ini hanya **menyembunyikan** versi: temuan VA berbasis versi Tomcat hilang dari laporan, tetapi Tomcat yang
  usang tetap rentan sampai image GeoServer diganti (`image-geoserver`). Menu 1 dan 4 tetap membaca versi Tomcat
  yang sebenarnya dari container.
- **Header keamanan nginx** (`header-nginx`): template nginx GeoNode sengaja membuang `X-Frame-Options` dari Django,
  sehingga halaman GeoNode bisa dibingkai situs lain (*clickjacking*). Ditambahkan `Content-Security-Policy:
  frame-ancestors 'self'`, `X-Frame-Options: SAMEORIGIN`, `X-Content-Type-Options: nosniff`, `Referrer-Policy`, dan
  `server_tokens off` (versi nginx tidak ditampilkan). **Halaman embed GeoNode** (`/maps/<id>/embed`,
  `/datasets/<nama>/embed`, `/apps/<id>/embed` untuk GeoStory/dashboard, `/documents/<id>/embed`) **tetap bisa
  dipasang di situs mana pun tanpa daftar domain**: GeoNode sendiri menandai halaman itu boleh dibingkai, dan halaman
  itu hanya untuk dilihat. Header pelarang bingkai berlaku untuk halaman lain (login, katalog, editor). Hanya bila ada
  situs yang membingkai halaman GeoNode *biasa*, sebutkan domainnya saat ditanya (contoh `https://peta.pemda.go.id`,
  pisahkan spasi) atau lewat `GEOMDB_FRAME_ANCESTORS` pada mode `-y`. Bila ada domain yang diizinkan,
  `X-Frame-Options` tidak dikirim karena header itu tidak bisa memuat daftar domain. Template nginx bertambahan
  dipasang hanya-baca; volume konfigurasi nginx tidak diubah. Server yang memasang `header-nginx` sebelum 7-12-2026
  masih memblokir halaman embed: jalankan menu 5 → 4 lalu menu 3.
- **Port nginx hanya `127.0.0.1`** (`port-nginx`): hanya ditawarkan bila server memakai tunnel (`cloudflared`) di host,
  dan bawaannya **tidak**. Tanpa ini login GeoNode bisa dilakukan lewat `http://IP-server` tanpa enkripsi dari jaringan
  lokal. Syaratnya, tunnel mengarah ke `http://localhost` atau `http://127.0.0.1` (lihat dashboard Cloudflare Zero Trust
  → Networks → Tunnels → Public Hostname). Sesudah diterapkan, alat ini membuka `SITEURL`. Bila tidak lagi
  terjangkau, perubahan dibatalkan otomatis. Scanner VA di jaringan lokal juga tidak bisa lagi memindai lewat IP,
  jadi pasang setelah scan ulang selesai. Pada mode `-y` key ini hanya diterapkan bila disebut di
  `PERKETAT_HANYA`.

Menu 3 dan 5 → 4 menulis ke folder project Docker GeoNode. Bila folder itu milik root (misalnya dibuat dengan
`sudo`), jalankan alat dengan `sudo bash tambal-geonode-preserve.sh perketat`. Tanpa izin tulis, alat berhenti
sebelum pertanyaan pertama dan tidak mengubah apa pun.

Langkah yang lama menampilkan apa yang sedang dikerjakan dan waktu berjalannya, lalu "selesai" atau "GAGAL" beserta
pesan error-nya. Contohnya download image (download pertama GeoServer bisa beberapa menit), mem-backup folder data
GeoServer dan PostgreSQL (selama volume PostgreSQL disalin, database berhenti), serta menunggu GeoServer, nginx,
atau PostgreSQL siap. Jangan hentikan alat di tengah langkah ini.

Perubahan ditulis ke file tambahan `docker-compose.geomdb-aman.yml` dan baris `COMPOSE_FILE` di `.env`
(`docker-compose.yml` tidak disunting; `.env` di-backup sebagai `.env.geomdb-aman-<tanggal>`). File pendukung
(`server.xml` Tomcat, template nginx) ada di folder `geomdb-aman/` di samping `docker-compose.yml`. Container lalu
dibuat ulang, dan patch kode yang tadinya terpasang dipasang lagi otomatis. Hasilnya **diverifikasi** (nginx
menjawab, header terkirim, versi tersembunyi, `SITEURL` terjangkau). Bila ada yang gagal, semuanya di-rollback
seperti semula. Menu 5 → 4 menghapus file tambahan, folder `geomdb-aman/`, dan baris itu lalu membuat ulang container.
Bila `docker-compose.geomdb-aman.yml` sudah ada, server dianggap sudah di-hardening: tahap 2 menu 3 tidak menanyakan
butir-butirnya lagi dan tidak menimpa file itu (setting lama bisa hilang tanpa terasa), cukup satu baris
keterangan; image & ekstensi PostgreSQL tetap diperiksa. Temuan yang masih terbuka terlihat di menu 1. Untuk menilai
ulang semuanya: menu 5 → 4 lalu menu 3.

Pertanyaan menu 3 bisa dibatasi untuk pemakaian lewat script, misalnya hanya mengganti image PostgreSQL:

```bash
PERKETAT_HANYA=image-db ./tambal-geonode-preserve.sh perketat -y
```

Key: `image-geoserver`, `image-geoserver-228`, `mitigasi-geoserver`, `port-geoserver`, `csrf-geoserver`,
`tomcat-info`, `header-nginx`, `image-nginx`, `port-nginx`, `port-db`, `image-db`, `ekstensi-db`, `signup`; yang tidak
disebut dijawab "tidak". Pada mode `-y`, pertanyaan yang bawaannya "tidak" (`port-nginx`, `image-geoserver-228`,
`image-nginx` di GeoNode 4.x) hanya diterapkan bila disebut. Contoh header web saja, dengan satu situs yang boleh
membingkai halaman GeoNode biasa (halaman `…/embed` tidak perlu didaftarkan):

```bash
PERKETAT_HANYA=header-nginx,tomcat-info GEOMDB_FRAME_ANCESTORS="https://peta.pemda.go.id" \
  ./tambal-geonode-preserve.sh perketat -y
```

GeoNode 4.x yang belum bisa upgrade, mitigasi GeoServer saja:

```bash
PERKETAT_HANYA=mitigasi-geoserver ./tambal-geonode-preserve.sh perketat -y
```

Menu 3 dan alat-alat sesudahnya (header, mitigasi) memakai satu file `docker-compose.geomdb-aman.yml`. Server yang
sudah di-hardening sebelum 7-12-2026 menjalankan **menu 5 → 4 lalu menu 3** untuk mendapat mitigasi GeoServer dan image
nginx baru. Template nginx GeoNode yang lebih baru sudah memuat `server_tokens off`; `header-nginx` tidak
menggandakannya, karena direktif ganda membuat nginx gagal start.

Hardening 7-12-2026 (`image-geoserver-228`, `mitigasi-geoserver`, `image-nginx`) diuji pada template nginx dan data dir
GeoServer asli GeoNode. Aturan nginx diuji terhadap 27 contoh request berbahaya dan normal: WMS/WFS, `CQL_FILTER`
dengan `<`, dan `/rest/styles` tetap lolos. Mematikan dan mengaktifkan remember-me menghasilkan `config.xml` yang sah
dan identik dengan aslinya. **Belum diuji di server Docker yang berjalan**: verifikasi otomatis menu 3 membatalkan
semuanya bila nginx/GeoServer tidak menjawab seperti seharusnya, tetapi coba dulu di staging.

#### Temuan scanner kerentanan (Nessus dan sejenisnya)

Temuan umum laporan VA atas server GeoNode Docker dan key menu 3 yang menutupnya:

| Temuan VA | Penyebab | Key menu 3 |
|---|---|---|
| Apache Tomcat 9.0.x < 9.0.NNN multiple vulnerabilities (Critical/High/Medium) | Tomcat di image GeoServer tertinggal rilis keamanan (mis. `2.27.4`/`2.27.6-latest`: Tomcat 9.0.115) | `image-geoserver` (ke `2.28.6-latest`) |
| GeoServer < 2.27.7 / 2.28.x < 2.28.6 multiple vulnerabilities (Critical/High) | advisory GeoServer 23-11-2026 | `image-geoserver`; GeoNode 4.x: `image-geoserver-228` atau `mitigasi-geoserver` (sementara) |
| nginx 1.x < 1.31.9 multiple vulnerabilities (High/Medium) | nginx di image `geonode/nginx` usang (GeoNode 5.1.1: 1.31.7) | `image-nginx` (ke `geonode/nginx:1.31.9-latest`) |
| Apache Tomcat Default Files (Medium) | halaman error GeoServer menampilkan versi Tomcat, di port 8080 maupun `/geoserver/` publik | `tomcat-info` + `port-geoserver` |
| Web Application Potentially Vulnerable to Clickjacking (Medium) | nginx GeoNode membuang `X-Frame-Options` | `header-nginx` |
| Web Server Transmits Cleartext Credentials (Low) | port 80 nginx terbuka ke jaringan lokal | `port-nginx` (server bertunnel) atau HTTPS di nginx |
| HTTP Server Type and Version (Info) | header `Server: nginx/1.x` | `header-nginx` |
| Web Server Allows Password Auto-Completion (Low) | kolom password login memakai `autocomplete="current-password"` (bawaan django-allauth). Browser modern mengabaikan `autocomplete="off"` pada kolom password, dan NIST SP 800-63B serta OWASP ASVS menganjurkan pengelola password tetap diizinkan | — terima risiko; tandai di Nessus *Resources → Plugin Rules* (plugin 42057) |
| Cookie tanpa `HttpOnly` (`csrftoken`), robots.txt, sitemap, dsb. (Info) | perilaku bawaan Django/GeoNode, bukan celah | — |

Jalankan menu 1 untuk melihat temuan mana yang masih terbuka di server Anda, dan menu 4 untuk membuktikan hasilnya.
Saat memindai GeoNode di balik Cloudflare, isi target Nessus dengan `domain[IP-server]` (misalnya
`geonode.pemda.go.id[10.0.0.5]`) supaya yang di-scan server Anda, bukan *edge* Cloudflare. Jangan menyertakan `#/`
pada URL target.

#### PostgreSQL (menu 1 & 3)

Menu 1 **memeriksa versi PostgreSQL** (service `db`): membandingkan minor yang berjalan dengan rilis keamanan terakhir
(per 2026-11-12: seri 15 → **15.20**, 16 → 16.16, 17 → 17.12, 18 → 18.7; **seri ≤ 14 END-OF-LIFE**). Rilis itu menutup
52 CVE termasuk **CVE-2026-6460** (RCE terautentikasi, CVSS 8.8) dan **PostGREShell CVE-2026-6471**. Menu 1 juga
memperingatkan bila **versi ekstensi PostGIS tidak cocok dengan image**: tertinggal (belum di-`UPDATE`) atau justru
lebih baru (image DB kembali ke versi lama, misalnya sesudah upgrade GeoNode mengganti file compose).

Image `geonode/postgis` tidak selalu cepat dirilis ulang (per 15-11-2026: `15-3.5-latest` masih PostgreSQL 15.17).
Bila image resmi `postgis/postgis` dengan seri PostgreSQL dan minor PostGIS yang sama lebih baru, menu 3 menawarkannya:

- **Hanya bila image sekarang juga Alpine** (`geonode/postgis` berbasis Alpine). Pindah musl ↔ glibc mengubah urutan
  collation sehingga indeks teks bisa rusak tanpa peringatan; karena itu varian Debian tidak ditawarkan.
- **Backup dulu**: `pg_dumpall` dan salinan volume data (PostgreSQL berhenti sebentar) ke
  `<folder compose>/cadangan-geomdb-aman/postgres-*`; ruang disk diperiksa lebih dulu.
- Hanya container `db` yang dibuat ulang (`--no-deps`); django/celery/GeoServer tetap berjalan dan patch kode di
  dalamnya tidak tersentuh. Bila PostgreSQL tidak siap dengan image baru, image di-rollback otomatis.
- Sesudahnya **`ALTER EXTENSION … UPDATE`** dijalankan untuk ekstensi `postgis*` yang tertinggal (semua database).
- Image pengganti disimpan di **`docker-compose.geomdb-pg.yml`** dan **tidak dilepas menu 5 → 4**: setelah katalog PostGIS
  di-update, kembali ke image lama tidak didukung. Restore penuh lewat salinan volume di atas.
- **Hanya untuk instalasi yang sudah berjalan.** Image resmi tidak membawa script pembuat database GeoNode
  (`geonode.sh`) yang dijalankan saat instalasi baru.
- Sesudah upgrade GeoNode, jalankan menu 1: bila image DB kembali ke versi lama, menu 3 memasangnya lagi.

Diuji di GeoNode 5.1.1 (dua stack): 15.17 → 15.19, PostGIS 3.5.3/3.5.5 → 3.5.7; jumlah baris semua tabel dan geometri
identik, WMS GetMap dari layer PostGIS menghasilkan gambar yang sama persis, patch GeoMDB tetap terpasang. Pada
salinan database, `amcheck` memeriksa 787 indeks B-tree tanpa error. Skenario "image kembali ke versi lama"
terdeteksi menu 1 dan di-restore menu 3.

Diuji pada GeoNode 4.4.4 dan 5.1.1 (Docker). Di 4.4.4, nama layer berisi perintah benar-benar dijalankan sebelum
di-patch. Setelah menu 3, ke-14 uji lulus: perintah sisipan tidak dijalankan, upload biasa tetap terbit,
`/proxy` dan registrasi service ke URL dalam ditolak, WMS tetap jalan, XML ber-DOCTYPE/XSLT ditolak, XML metadata
biasa diterima, script di abstrak dibuang, teks biasa tidak berubah. Di 5.1.1 menu 3 menutup JSONP, preflight CORS
PUT, dan self-signup, sementara WMS dan upload tetap jalan. Menu 5 → 3 dan 5 → 4 me-rollback file dan
konfigurasi persis seperti semula.

Pengamanan web diuji di GeoNode 5.1.1 di balik Cloudflare Tunnel (nginx 1.31.7, GeoServer 2.28.6, Tomcat 9.0.123),
berdasarkan hasil scan Nessus pada server itu. Setelah `header-nginx`, `tomcat-info`, `port-geoserver`, dan
`port-nginx`, URL publik mengirim `frame-ancestors 'self'` + `X-Frame-Options: SAMEORIGIN`, versi nginx dan Tomcat
tidak tampil, WMS tetap jalan, dan port nginx & GeoServer tidak lagi terbuka ke jaringan lokal. Domain yang diizinkan masuk ke
`frame-ancestors`; field berformat salah diabaikan. Menu 5 → 4 me-rollback semuanya, dan template di volume nginx
tetap utuh.

### Uji keamanan (menu 4)

Menu 1 menebak status celah dari **kode** (mencari marker perbaikan resmi); menu 4 **membuktikannya dengan
simulasi serangan** ke GeoNode lokal, lalu membersihkan jejaknya:

- **K1**: meng-upload GeoJSON dengan nama layer berisi perintah shell (membuat file marker di container celery),
  lalu memastikan perintah itu **tidak** dijalankan; sekaligus memastikan upload biasa tetap berhasil.
- **K2**: `/proxy` dan registrasi *Remote Service* ke URL dalam (`db:5432`, `169.254.169.254`, GeoServer internal)
  harus ditolak.
- **K3**: XML ber-DOCTYPE/entitas dan ber-XSLT ditolak, XML metadata biasa diterima.
- **K4**: script di abstrak dinetralkan, lewat editor metadata (perbaikan resmi 5.x) **atau** saat disimpan (patch
  GeoMDB); teks biasa tidak diubah.
- **K5**: link aset ke `../geomdb-uji-tidak-ada` dan `/etc/hostname` harus dijawab 400 (hanya dibaca dari aset
  pertama yang file-nya ada; tidak ada yang diubah).
- **K6**: `POST /api/v2/documents` harus 405. Badannya kosong, jadi walau masih terbuka tidak ada dokumen yang dibuat.
- **Konfigurasi web** (tanpa serangan): halaman GeoNode mengirim header anti-clickjacking, versi nginx tidak
  ditampilkan, halaman error GeoServer tanpa versi Tomcat, Tomcat di container GeoServer dan nginx tidak tertinggal
  rilis keamanan. Baris GAGAL menyebut key menu 3 yang menutupnya.
- **GeoServer & mitigasi**: versi GeoServer tidak terdampak advisory 23-11-2026. Bila terdampak, uji juga
  mitigasinya: remember-me mati, dan nginx menolak `service=x%2FWFS`, `GetFeatureById` berisi `<`, serta
  `/geoserver/rest/security` & `/rest;x/resource` (request GetCapabilities/baca saja, tidak berbahaya walau lolos).
- **Django & celah yang perlu upgrade**: Django tidak tertinggal rilis keamanan atau END-OF-LIFE; celah GeoNode yang
  tidak bisa di-patch dihitung GAGAL sampai GeoNode di-upgrade.
- **Berbagi pakai data**: semua pemeriksaan [di bawah](#berbagi-pakai-data), ditambah uji tulis WFS-T
  tanpa login: `Delete` untuk fitur yang pasti tidak ada pada dataset publik pertama, harus ditolak (walau
  diizinkan pun tidak ada data yang berubah).

Dataset uji (upload biasa dan upload berisi perintah, termasuk sisa uji sebelumnya) dihapus dan abstrak
di-rollback sesudahnya. Password admin dibaca dari `.env` (tidak ditampilkan). Request uji memakai nama host yang
diizinkan `ALLOWED_HOSTS`, jadi tetap jalan walau `localhost` tidak terdaftar di sana. Bila upload uji tidak
diproses, K1 dilaporkan "(lewati)", bukan OK. Exit code `3` bila masih ada celah terbuka. Teruji: 5.1.1 lulus
17/0 (setelah `header-nginx` dan `tomcat-info`, GeoServer 2.28.6 dengan Tomcat 9.0.123); 4.4.4 tanpa patch
mendeteksi K1 & K4 rentan. Penggantian image GeoServer 2.27.4 (Tomcat 9.0.115) ke 2.28.6 teruji pada project tiruan:
workspace tetap, WMS jalan, menu 5 → 4 me-rollback 2.27.4 dan GeoServer tetap sehat.

> **Hanya untuk server yang Anda kelola sendiri atau dengan izin tertulis pengelolanya.** Uji ini meng-upload data
> uji dan mengubah abstrak untuk sementara. Untuk menilai server pihak lain, cukup baca versinya dari halaman
> publik (`view-source` → cari `geonode-mapstore-client-vX`): klien v4 = GeoNode 4.x (rentan K1..K6), v5 = 5.x.
> Jangan menjalankan simulasi serangan ke server yang bukan milik Anda.

### Berbagi pakai data

Simpul jaringan berbagi data lewat service standar. Instansi lain (Ina-Geoportal, pemda tetangga, aplikasi web, QGIS)
harus bisa memakainya **tanpa login dan tanpa daftar pengecualian** (IP atau domain yang didaftarkan satu per satu),
sementara bagian yang bisa mengubah data atau membuka rahasia tetap tertutup. Hardening alat ini dirancang begitu:

| Untuk instansi lain: tetap terbuka | Sisi kita: tertutup |
|---|---|
| WMS, WFS, WCS, WMTS/GWC di `https://domain/geoserver/…` untuk dataset publik | tulis lewat WFS-T tanpa login; izin per dataset diatur di GeoNode (GeoFence) |
| CSW di `https://domain/catalogue/csw` untuk dipanen (mis. Ina-Geoportal) | REST GeoServer (`/geoserver/rest/…`); `resource` & `security` juga diblok nginx bila mitigasi aktif |
| Aplikasi web di domain lain lewat CORS (semua origin, tanpa kredensial) | session login user: CORS tanpa kredensial, cookie tidak ikut terpakai situs lain |
| Peta/dataset/GeoStory ter-embed lewat link `…/embed` di situs mana pun | halaman login, katalog, editor: tidak bisa dibingkai situs lain (*clickjacking*) |
| Data terbatas untuk instansi tertentu: akun GeoNode + izin dataset, diakses lewat HTTPS | port GeoServer/PostgreSQL langsung, admin GeoServer tanpa CSRF, self-signup akun |

Menu 1 memeriksanya **dari luar** lewat URL publik nginx, hanya dengan request baca:

- **Service terbuka tanpa login:** GetCapabilities WMS, WFS, dan CSW.
- **URL yang diiklankan GetCapabilities adalah URL publik** (`SITEURL`), bukan `localhost`, `geoserver:8080`,
  atau `http://` padahal situsnya `https://`. Bila salah, klien luar dan harvester gagal walau service-nya terbuka.
- **CORS untuk domain lain** dijawab tanpa `Access-Control-Allow-Credentials: true`.
- **Halaman embed** tidak membawa header pelarang bingkai.
- **REST GeoServer** dijawab 401/403 untuk pengunjung tanpa login.
- **control-flow GeoServer aktif** (data dir GeoNode: maksimal 100 request paralel, 10 GetMap), ditambah batas
  WMS 64 MB / 60 detik, supaya service publik tidak mudah dibanjiri.

Menu 4 menjalankan pemeriksaan yang sama sebagai uji LULUS/GAGAL, ditambah uji tulis WFS-T tanpa login. Menu 3
menutup temuannya: `csrf-geoserver` (CORS baca-saja menggantikan JSONP) dan `header-nginx` (halaman embed boleh
dibingkai).

Catatan:

- **Daftarkan service ke instansi lain dengan URL domain**, bukan `http://IP:8080/geoserver`. Port 8080 ditutup oleh
  `port-geoserver`.
- **Data terbatas lewat OGC memakai password akun** (basic auth). Pastikan situsnya HTTPS, supaya password tidak terkirim
  tanpa enkripsi.
- **WFS `maxFeatures` bawaan GeoNode adalah 1.000.000.** Menurunkannya memperingan request anonim, tetapi download
  penuh lewat WFS ikut terpotong. Karena itu alat ini tidak mengubahnya.

Tambahan 7-12-2026 ini diuji pada template nginx asli GeoNode dan dengan jawaban server tiruan (sehat dan salah
setel). **Belum diuji di server Docker yang berjalan**: jalankan menu 1 dan menu 4 sesudah memasang versi ini.

## Upgrade GeoNode 4.x ke 5.x

Instansi dengan GeoNode **4.4.x** bisa langsung upgrade ke **5.1.1** (versi 4.0 – 4.3: naik dulu ke 4.4.4, sesuai
wiki resmi *Upgrade from GeoNode 4 to 5*). Langkah manualnya diuji: GeoNode 4.4.4 berisi dataset bergaya, keyword, metadata, dan
user Produsen, di-upgrade di tempat dengan volume Docker yang sama. Hasilnya: 90 migrasi database berjalan tanpa
error, semua dataset/gaya/keyword/user terbawa, WMS/WFS/CSW berjalan, record lama terbuka di editor metadata
baru, dan upload baru berhasil.

### Otomatis (menu 6 → 1)

Menu 6 di GeoNode 4.x menjalankan langkah manual di bawah dalam lima tahap. Sebelum tiap tahap yang mengubah sesuatu
alat ini bertanya dulu, dan `-y` tidak melewati pertanyaan itu.

| Tahap | Yang dikerjakan | GeoNode 4.x |
|---|---|---|
| 1 · Pemeriksaan | versi 4.4.x, PostgreSQL menjawab, `docker compose` v2, internet ke GitHub, ruang disk ≥ ukuran semua volume + 2 GB | tetap berjalan, tidak diubah |
| 2 · Persiapan | kode 5.1.1 di folder baru `<folder 4.x>-5.1.1`; `.env` dibuat `create-envfile.py` 5.1.1 dengan **rahasia 4.x yang sama** (dicek satu per satu) dan `COMPOSE_PROJECT_NAME` yang sama; setelan 4.x dibawa (domain, port, `LETSENCRYPT_MODE`, nama database, email, akun); image di-download; seri PostgreSQL & versi PostGIS image 5.x dicocokkan dengan database | tetap berjalan |
| 3 · Backup & berhenti | `pg_dumpall` saat 4.x masih berjalan, `docker compose down` (tanpa `-v`), lalu salinan **semua volume** project; tiap file diperiksa dengan `gzip -t` | berhenti (jawaban bawaan: tidak) |
| 4 · Jalankan 5.1.1 | `docker compose up -d`, menunggu django sehat (migrasi database otomatis, 5–20 menit) | berhenti |
| 5 · Verifikasi | jumlah dataset/peta/dokumen, user, grup, layer & style GeoServer **sebelum = sesudah**; aturan `/rest/crs`; update ekstensi PostGIS; halaman depan & WMS dijawab | — |

Sesudah upgrade alat ini menawarkan patch upload metadata (bila 4.x memakai patch GeoMDB) dan menu 3.

**Cara alat ini menjaga data:**
- **Folder 4.x tidak diubah.** Alat ini hanya menambah file `JANGAN-DIJALANKAN-SUDAH-UPGRADE.txt` di sana sesudah
  upgrade, karena volume yang sudah dimigrasi ke 5.x tidak boleh lagi dijalankan dengan 4.x.
- **Backup** disimpan di `cadangan-upgrade-<project>-<waktu>/`, di samping folder 4.x. Isinya `pg_dumpall.sql.gz`,
  `volume/<volume>.tgz`, `.env` dan file compose 4.x, jumlah data sebelum dan sesudah upgrade, serta
  `upgrade.status`. Salinan volume dibuat dengan GNU tar `--numeric-owner` dari image django 4.x. tar BusyBox
  (alpine) memetakan nama `postgres` ke uid 70, padahal PostgreSQL di image GeoNode memakai uid 999, sehingga
  database hasil restore tidak bisa dibuka.
- **Gagal sebelum 5.1.1 dijalankan** (download, `.env`, database tidak cocok, `pg_dumpall`, backup volume): GeoNode
  4.x dijalankan lagi dan data tidak disentuh.
- **django 5.1.1 tidak sehat atau jumlah data berkurang:** rollback ditawarkan.
- **Rollback**: menu 6 → 3 di 4.x, menu 6 (*Rollback upgrade*) di 5.x, atau `./tambal-geonode-preserve.sh
  rollback-upgrade`. Alat ini memeriksa keutuhan semua backup dulu dan meminta nama project diketik. Sesudah itu
  5.x dihentikan, semua volume dipulihkan dari backup, dan folder 4.x dijalankan lagi. Semua perubahan sesudah
  backup hilang.
- **Catatan upgrade terakhir** disimpan di `~/.geomdb-upgrade-terakhir` milik user yang menjalankan upgrade. Jalankan
  rollback dengan user yang sama (misalnya sama-sama lewat `sudo`). Kalau tidak, menu 6 di 5.x tidak menampilkan
  *Rollback upgrade*. Dari user lain, tunjuk file statusnya langsung:
  `GEOMDB_UPGRADE_STATUS=<folder backup>/upgrade.status ./tambal-geonode-preserve.sh rollback-upgrade`.
- `docker-compose.override.yml` 4.x ditanyakan (disalin atau tidak). Image PostgreSQL pengganti dari menu 3 ikut
  dipakai. Kunci `.env` 4.x yang tidak ada di 5.x dicantumkan (tidak dibawa). Folder server yang di-mount
  container 4.x dilaporkan, karena tidak di-backup.
- Lokasi bisa diganti: `GEOMDB_UPGRADE_FOLDER=/opt/geonode-5 GEOMDB_UPGRADE_CADANGAN=/backup/upgrade ./tambal-geonode-preserve.sh upgrade`.
- GeoNode 4.0–4.3 harus naik ke 4.4.4 dulu secara manual (alat ini menolaknya di tahap 1).

**Status pengujian:** diuji 8-12-2026 dengan simulasi Docker yang memakai `create-envfile.py` dan `.env.sample` asli
GeoNode 4.4.4 & 5.1.1: upgrade penuh, rollback, backup volume gagal, data berkurang, berhenti di pertanyaan, nama
project salah, dan server yang sudah 5.x. **Belum dijalankan di server Docker sungguhan:** coba dulu di server
staging. Simpan backup dan folder 4.x sampai 5.x terbukti berjalan beberapa hari.

### Manual

1. **Backup**: `pg_dumpall`, volume data GeoServer (`<proyek>-gsdatadir`), `statics`, `data`, serta `.env` dan
   file compose.
2. `docker compose down` (**tanpa** `-v`, volume tetap).
3. Ambil sumber GeoNode 5.1.1 di folder baru. Buat `.env` dari `.env.sample` 5.1.1 (`create-envfile.py`) dengan
   **rahasia yang sama** dengan 4.x: `ADMIN_PASSWORD`, `GEOSERVER_ADMIN_PASSWORD`, `POSTGRES_PASSWORD`,
   `GEONODE_DATABASE_PASSWORD`, `GEONODE_GEODATABASE_PASSWORD`, `SECRET_KEY`, `OAUTH2_CLIENT_ID/SECRET`. Samakan
   `COMPOSE_PROJECT_NAME` (agar volume lama dipakai) dan `SITEURL`. RabbitMQ diganti Redis:
   `BROKER_URL=redis://redis:6379/0`, `CELERY_RESULT_BACKEND=redis://redis:6379/1`.
4. `docker compose up -d`. Migrasi berjalan otomatis; pantau `docker logs -f django4<proyek>`.
5. **Tambahkan aturan REST `/rest/crs` di GeoServer.** Folder data lama tidak punya aturan yang dibutuhkan 5.x;
   tanpa itu user non-admin mendapat 403 saat klien mencari CRS. Di
   `<data dir>/security/rest.properties`, sebelum baris terakhir `/**;GET,POST,DELETE,PUT=ROLE_ADMINISTRATOR`:

   ```
   /rest/crs;GET=IS_AUTHENTICATED_FULLY
   /rest/crs/**;GET=IS_AUTHENTICATED_FULLY
   ```

   lalu `docker restart geoserver4<proyek>`.
6. **Pasang lagi patch GeoMDB** (menu 2). Container baru tidak membawa patch dari 4.x. Jalankan menu 1: di
   5.1.1 K1–K6 sudah aman tanpa patch; tinggal Django dan konfigurasi Docker (image nginx, header,
   port): menu 3.

## Pengaman

- **Hanya mengubah bila kodenya persis dikenali.** Setiap baris yang dimaksud harus muncul tepat sekali dan utuh
  (untuk patch GeoMDB: di fungsi pembuat record CSW). Kalau GeoNode sudah memperbaikinya sendiri atau kodenya
  berbeda, tidak ada yang diubah (exit code 2). Patch upload dipasang semua atau tidak sama sekali.
- **File asli di-backup** sebagai `*.geomdb-asli` (patch GeoMDB), `*.geomdb-unggah-asli` (patch
  upload), dan `*.geomdb-mdb-asli` (patch CSW ISO 19115-3) di sebelah file aslinya.
- **Hasil patch diperiksa** dengan kompilasi Python sebelum menggantikan file asli.
- **Aman dijalankan berulang.** Yang sudah di-patch tidak diubah lagi. Bila modul (`geomdb_unggah.py`,
  `geomdb_mdb.py`) atau XSLT di repo lebih baru, `cek` melaporkannya dan `tambal-unggah` / `tambal-mdb`
  meng-update-nya.
- Diuji pada kode asli GeoNode 4.2.5, 4.4.5, 5.0.0, 5.0.3, 5.1.0, 5.1.1 dan `master`: `pulihkan` me-rollback file
  identik dengan aslinya. Patch upload dan CSW ISO 19115-3 ditolak di 4.x (exit code 2, tidak ada yang diubah).

Exit code: `0` berhasil/sudah sesuai · `1` error · `2` kode tidak dikenali (tidak diubah) · `3` patch GeoMDB
belum terpasang (hanya pada `cek`) · pada `cek-aman`/`uji-aman` nilai `3` berarti masih ada celah terbuka (termasuk
Django yang tertinggal/END-OF-LIFE dan celah yang hanya tertutup lewat upgrade GeoNode).

## Penting setelah upgrade

Patch tersimpan di file kode yang dipakai container:

- **Kode ada di dalam image** (umum): patch **hilang bila container dibuat ulang** (upgrade image,
  `docker compose up` dengan image baru). Paket `saxonche` selalu terpasang di dalam container, jadi ikut hilang.
- **Kode dipasang dari folder server** (mis. `~/geonode` → `/usr/src/geonode`, sering dipakai bersama oleh django
  & celery): patch bertahan walau container dibuat ulang, tetapi terlihat sebagai perubahan oleh git di folder
  itu dan bisa tertimpa saat folder itu di-update (`git pull`). Cek dengan
  `docker inspect django4geonode --format '{{range .Mounts}}{{.Source}} -> {{.Destination}}{{println}}{{end}}'`.

Karena itu, setelah setiap upgrade atau update kode GeoNode, jalankan `cek`, lalu pasang lagi bila perlu. Script
selalu me-restart **semua** container GeoNode setelah ada perubahan, karena container yang berbagi file ikut
berubah walau tidak dilaporkan "Di-patch".

Supaya permanen, masukkan ke Dockerfile image GeoNode (mis. project *geonode-project*), setelah GeoNode terpasang:

```dockerfile
COPY tambal_preserve.py geomdb_unggah.py /tmp/
# patch GeoMDB saja; 2 = GeoNode sudah memperbaikinya sendiri
RUN python /tmp/tambal_preserve.py tambal || [ $? -eq 2 ]
# atau patch upload metadata (GeoNode 5.x); gagal bila kode GeoNode tidak dikenali
RUN cd /tmp && python tambal_preserve.py tambal-unggah
# patch CSW ISO 19115-3 (GeoNode 5.x); memasang saxonche saat build
COPY geomdb_mdb.py /tmp/
COPY xslt-mdb /tmp/xslt-mdb
RUN cd /tmp && python tambal_preserve.py tambal-mdb
# patch keamanan (hanya bagian yang masih rentan di versi itu) + Django ke rilis keamanan terbaru (pip, perlu
# internet saat build; lewati dengan ENV GEOMDB_LEWATI_DJANGO=1)
COPY geomdb_aman.py /tmp/
RUN cd /tmp && python tambal_preserve.py tambal-aman
```

Setelah GeoNode merilis perbaikan bug preserve, patch GeoMDB tidak diperlukan lagi: `cek` akan melaporkan
"kode tidak dikenali".

## Lisensi

GPL-3.0, sama dengan GeoNode. XSLT GeoNetwork di `xslt-mdb/ISO19139/` dan `xslt-mdb/present/` berlisensi
GPL-2.0-or-later (lihat `xslt-mdb/SUMBER.md`).
