# Strata Inti — CLAUDE.md

## 1. Ringkasan
- **Nama:** Strata Inti (skema Supabase `inti`).
- **Tujuan:** data bersama Strata Suite. Isi sekarang: **katalog barang 3 lapis** (barang generik, produk bermerek, catatan harga). Kelak juga akun, organisasi, dan anggota bersama.
- **Pengguna:** aplikasi Strata, bukan orang. Strata Vendor dilebur ke Strata Estim (24/12/2026): Strata Estim yang mengisi dan membaca. Pencatatan harga dari Estim dibuat di paket lebur 2; sampai itu tidak ada aplikasi yang mengirim.
- **Profil:** tanpa tampilan. Isinya migrasi SQL, data acuan, skrip pembuat, dan tes PGlite.
- **Server:** proyek Supabase yang sama dengan Strata Ledger, Vendor, dan Estim (pindah ke proyek berbayar sebelum dijual).

## 2. Keputusan tetap
- Mengikuti skill **mulai-aplikasi-strata** bagian 8 (Suite Strata) dan rancangan rinci di `strata-vendor` CLAUDE.md bagian 3B (jawaban Fais T1–T8, 03/12/2026).
- Migrasi skema `inti` **hanya** ditulis di repo ini, bernomor sendiri. Repo aplikasi tidak pernah membuat atau mengubah objek `inti`, dan migrasi di sini tidak pernah mengubah skema aplikasi.
- **Sejak 0004:** organisasi `inti` = organisasi Strata Estim. `inti.peran_di` membaca anggota Estim (tanpa tamu), `inti.vendor_aktif` membaca `pemasok` di `estim.rekaman` (id vendor sama dengan id lama). Skema `vendor` tidak dibaca lagi, kecuali sekali oleh 0004 untuk memetakan organisasi.
- Rujukan ke skema lain hanya lewat dua fungsi penyesuai (sementara, SQL dinamis + `to_regclass`, jadi `inti` tetap terpasang tanpa skema `vendor`): `inti.peran_di` membaca `vendor.anggota`, `inti.vendor_aktif` membaca `vendor.rekaman` (sejak 0003).
- **Kode barang** (T2): huruf golongan + 5 angka acak (`M.58213`), tidak berurutan, tidak pernah diubah atau dipakai ulang. 2,686 kode HSD lama diganti satu kali; kode lama disimpan di `kode_lama`. Urutan tampilan di aplikasi menurut uraian, bukan kode.
- **Barang standar** (`org_id` kosong) berlaku untuk semua organisasi dan hanya berubah lewat migrasi (T1). Barang tambahan, produk, dan harga milik satu organisasi (T3).
- **Kode produk** `P-000001`: urutan global, dikunci, boleh berlubang (kiriman yang ditolak tetap memakai nomor), tidak pernah dipakai ulang.
- **Hak hapus** (T6): barang dan produk organisasi hanya pemilik/admin; catatan harga pemilik/admin atau pembuatnya.
- Harga selalu catatan bertanggal dengan kab/kota (kode Kemendagri `33.19`). `isi` = banyaknya satuan baku generik per satuan jual, juga untuk harga produk; kosong = borongan (tidak dibandingkan).

## 3. Isi repo
- `data/sumber-daya-strata.json` — daftar 2,686 kode standar (salinan dari `strata-estim` commit `868e436`, dari HSD Master). Jangan disunting.
- `data/padanan-kode.json` — padanan tetap kode lama → kode baru. **Dibuat satu kali** (`tools/buat-padanan.mjs`, menolak bila berkas sudah ada), dikunci sidik SHA-256 di tes. Aplikasi lain menyalin berkas ini (dikunci ke commit) untuk memetakan data lama.
- `tools/buat-standar.mjs` — membuat `supabase/migrations/0002_inti_standar.sql`. Satuan dirapikan: `nan` → kosong, `Jam` → `jam`. `--cek` memastikan berkas migrasi sama dengan hasil pembuatan ulang.
- `supabase/migrations/0001_inti_katalog.sql` — skema, tabel, kode, pemicu, kirim/tarik, kontrak, RLS, Realtime.
- `supabase/migrations/0002_inti_standar.sql` — isi barang standar (dibuat otomatis).
- `supabase/migrations/0003_inti_perbaikan_k1k2.sql` — perbaikan pemeriksaan independen K1 + K2: kunci generik produk & satuan baku, kontrak v2, kursor gabungan.
- `supabase/migrations/0004_akses_dari_estim.sql` — peleburan Vendor: harga dan barang organisasi dipindah ke organisasi Estim (`inti.peta_org`), dua fungsi penyesuai membaca `estim`. Pembatalan: `supabase/pembatalan/0004_batal_akses_dari_estim.sql`.
- `tests/akses0004.test.ts` — uji 0004 dan pembatalannya.
- `tests/bantu.ts` — tiruan Supabase/Vendor dan pembantu uji bersama; `tests/migrasi.test.ts` — uji skema; `tests/perbaikan0003.test.ts` — uji 0003.

## 4. Kontrak baca (versi 2 sejak 0003, untuk Estim dan aplikasi lain)
Hanya objek ini yang boleh dipakai aplikasi lain. Perubahan yang merusak = nama baru; nama lama dipertahankan sampai semua aplikasi pindah (pengecualian satu kali: v1 → v2 diubah di tempat karena belum ada aplikasi yang memakai v1). Semua view `security_invoker` dan tanpa baris terhapus.
- `inti.siap()` → 2 (nomor kontrak).
- `inti.katalog_generik` — kode, kode_lama, golongan (tenaga/bahan/alat), uraian, satuan, standar, org_id.
- `inti.katalog_produk` — kode_produk, kode_generik, kode_generik_lama, merek, tipe, spesifikasi, satuan, isi_baku, org_id.
- `inti.catatan_harga` — id, kode_generik, kode_generik_lama, kode_produk, merek, kode_kab, tanggal, harga, satuan_jual, isi, harga_per_satuan_baku (harga ÷ isi presisi penuh; kosong bila borongan), satuan_baku, sumber, vendor_ref, vendor_label, termasuk_antar, umur_hari (Asia/Jakarta), org_id, diubah, **vendor_aktif** (v2: ya/tidak; kosong bila tanpa vendor). Semua catatan tetap ada di sini (termasuk HSD dan vendor terhapus) untuk riwayat. Harga produk atau barang yang terhapus tidak ikut.
- **Harga vendor** (dipakai `harga_terkini` dan `sebaran_harga`) = sumber selain `hsd`, `vendor_ref` terisi, dan `vendor_aktif` — sama dengan yang dibandingkan aplikasi Vendor. Harga tanpa vendor (mis. sumber "lainnya" tanpa vendor) tidak ikut.
- `inti.harga_terkini(p_kode_kab, p_kode[])` — per kode generik: kode_generik, kode_generik_lama, harga_per_satuan_baku, satuan_baku, tanggal, sumber, kode_kab, catatan_id, **vendor_ref**, vendor_label, jumlah_12_bulan (harga vendor 12 bulan terakhir), **acuan_hsd** (harga per satuan baku HSD terbaru), **acuan_tanggal**. "Terbaru" = tanggal terakhir, lalu `diubah` terbesar. Barang yang hanya punya HSD tetap muncul dengan kolom harga vendor kosong dan jumlah 0. `p_kode_kab` kosong = semua wilayah (berlaku juga untuk acuan HSD); `p_kode` boleh kode baru atau lama.
- `inti.sebaran_harga(p_kode[], p_kode_kab, p_hari = 365)` — harga vendor saja: jumlah, terendah, median, tertinggi, terbaru.
- `inti.vendor_aktif(org, vendor_ref)` — penyesuai status vendor (sementara membaca `vendor.rekaman` tabel `vendor`). Aktif kecuali rekaman vendornya ada dan terhapus (vendor yang belum tersinkron dianggap aktif, sama dengan aplikasi Vendor). Kosong bila tanpa vendor atau akun bukan anggota organisasi itu. Kelak diganti bersama `peran_di`.
- Akses: akun hanya melihat data organisasi yang ia ikuti menurut `inti.peran_di` (sejak 0004 = anggota organisasi Strata Estim, tamu tidak termasuk) ditambah barang standar.

## 5. Kiriman dan tarikan (untuk aplikasi pengisi)
- Tulis **hanya** lewat `inti.kirim_katalog(p_org, p_baris)`; aplikasi tidak punya hak insert/update/delete langsung.
- Baris: `{tabel: 'generik'|'produk'|'harga', id, diubah, dihapus_pada, isi}`. Maksimal 500 baris per kiriman. Hasil per baris: `{tabel, id, ok, diterapkan, kode?, pesan?}`. Satu baris gagal tidak menggagalkan yang lain; baris dengan `diubah` ≤ yang di server diabaikan (`diterapkan: false`).
- Kunci `isi` (snake_case):
  - generik: `golongan` (T/M/E, wajib saat baru), `uraian`, `satuan`, `catatan`, `kode_lama` (opsional, tidak boleh kode lama barang standar), `dibuat`. Id barang baru tidak boleh berbentuk kode. Kode diberikan server dan dikembalikan di hasil.
  - produk: `generik_id`, `merek`, `tipe`, `spesifikasi`, `satuan`, `isi_baku`, `catatan`, `dibuat`. Kode `P-` dikembalikan di hasil.
  - **Kunci (0003):** `generik_id` produk yang sudah punya catatan harga (termasuk terhapus) hanya boleh diganti ke generik bersatuan baku sama (huruf besar/kecil dan spasi diabaikan; satuan kosong = tidak sama). `satuan` generik organisasi yang sudah dirujuk catatan harga atau produk (termasuk terhapus) tidak bisa diubah. Ditolak per baris dengan pesan "Barang generik produk tidak bisa diganti …" / "Satuan baku barang tidak bisa diubah …"; baris lain tetap jalan. Kiriman lebih lama tetap diabaikan tanpa galat.
  - harga: `generik_id` atau `produk_id` (tepat satu), `vendor_ref`, `vendor_label`, `kode_kab`, `tanggal` (YYYY-MM-DD), `harga`, `satuan_jual`, `isi`, `sumber` (survei/penawaran/nota/telepon/hsd/lainnya), `termasuk_antar`, `catatan`, `dibuat`.
- Tarik: `inti.tarik_katalog(p_org, p_sejak, p_batas ≤ 5000 (bawaan 1000), p_sejak_tabel, p_sejak_id)` → baris `{tabel, id, isi, diubah, dihapus_pada, server_waktu}` urut (`server_waktu`, `tabel`, `id`) dengan `collate "C"`; `isi` = seluruh kolom tabel (snake_case) tanpa `server_waktu`/`diubah_oleh`. Barang standar ikut (tarikan pertama ±2,700 baris).
  - **Kursor gabungan (0003):** kirim `server_waktu` (teks persis dari server, presisi mikrodetik), `tabel`, dan `id` baris terakhir halaman sebelumnya → hanya baris sesudahnya menurut urutan itu, jadi baris berwaktu sama persis di batas halaman tidak terlewat. Tabel dan id wajib dikirim bersama waktu (kalau tidak: "Kursor tarik tidak lengkap").
  - **Pemanggilan lama** (`p_org, p_sejak, p_batas`, dipakai Strata Vendor v0.9.1) tetap jalan: `server_waktu > p_sejak` seperti dulu. Fungsi 3 parameter lama dibuang (bukan ditumpuk) agar pemanggilan lewat Data API tidak ambigu.
- Kolom yang dikunci pemicu: `kode`, `kode_lama`, `org_id`, `dibuat`, `dibuat_oleh`.
- `inti.peta_org(lama, baru)`: memindahkan semua data organisasi (untuk organisasi bersama kelak). Hanya dari SQL Editor.

## 6. Tahapan
- **K0 (v0.1.0, 03/12/2026) — selesai, terpasang (0001–0002 dijalankan):** skema katalog, 2,686 barang standar berkode baru, kontrak baca, tes.
- **K1:** di `strata-vendor` (v0.8.0): pemindahan katalog & harga lama dari skema `vendor`, sinkron Vendor lewat `inti`.
- **K2:** di `strata-vendor` (v0.9.0): produk bermerek. Pemeriksaan independen K1 + K2 → Vendor v0.9.1 (`strata-vendor` 3B.12).
- **K3 (v0.2.0, 13/12/2026) — selesai, menunggu Fais:** migrasi 0003 = sisi server temuan 3B.12 (kunci generik produk & satuan baku, kontrak Estim v2, kursor gabungan).
- **Lebur Vendor 1 (v0.3.0, 24/12/2026) — selesai, menunggu Fais:** migrasi 0004.
- Sesi Estim: pindah ke kode baru (berkas padanan), baca harga lewat kontrak.
- Kelak: akun & organisasi bersama di `inti` (ganti isi `inti.peran_di`, jalankan `inti.peta_org`).

## 7. Riwayat versi
| Versi | Tanggal | Perubahan |
|---|---|---|
| 0.3.0 | 24/12/2026 | Peleburan Strata Vendor ke Strata Estim, migrasi `0004_akses_dari_estim.sql`: harga dan barang organisasi dipindah ke organisasi Estim, hak akses dan status vendor dibaca dari `estim`; menolak (`BELUM`) bila vendor belum dipindah oleh strata-estim 0014 |
| 0.2.0 | 13/12/2026 | K3, migrasi `0003_inti_perbaikan_k1k2.sql`: `kirim_katalog` menolak ganti generik produk ber-harga ke satuan baku lain dan ubah satuan generik organisasi yang sudah dirujuk; kontrak Estim v2 (`siap()` = 2, harga vendor aktif saja, `acuan_hsd`/`acuan_tanggal`, `vendor_ref` di `harga_terkini`, `catatan_harga.vendor_aktif`, penyesuai `inti.vendor_aktif`); `tarik_katalog` kursor gabungan (pemanggilan lama tetap jalan); 0001 bisa diulang setelah 0003; tes PGlite 0003 |
| 0.1.0 | 03/12/2026 | K0: skema `inti` (generik, produk, harga, kode terpakai, log audit), kode acak + padanan 2,686 kode lama, kirim/tarik per baris, kontrak baca v1, RLS, Realtime, tes PGlite |

## 8. Catatan teknis
- Tes: `npm test` (PGlite meniru `auth.uid()`, publikasi Realtime, dan `vendor.anggota`). `npm run periksa` = cek berkas 0002 + tes. Migrasi dijalankan dua kali di tes (idempoten).
- plpgsql tidak menjamin urutan evaluasi `a or b`/`a and b`: pemicu yang dipakai beberapa tabel membaca kolom lewat `to_jsonb(new)->>'kolom'` (dulu galat "record new has no field produk_id").
- `inti.kode_acak(golongan, min, maks)`: acak lalu cek `inti.kode_terpakai`; setelah 2,000 percobaan mencari yang kosong secara berurutan; habis = galat. `min/maks` hanya untuk tes. Tidak bisa dipanggil aplikasi.
- `inti.kode_terpakai` diisi pemicu setiap barang baru masuk; tidak pernah dikurangi.
- Barang standar memakai `dibuat = diubah = 1` dan tidak dicatat di log audit (riwayatnya ada di git).
- **Urutan ulang:** 0001 membuang dulu `catatan_harga`, `harga_terkini`, dan `tarik_katalog` 5 parameter sebelum membuat versi v1-nya (Postgres menolak `create or replace view` yang membuang kolom dan `create or replace function` yang mengubah bentuk hasil). Jadi seluruh urutan 0001→0003 bisa diulang; bila 0001 diulang, **0002 dan 0003 wajib diulang sesudahnya** (tanpa itu kontrak kembali ke v1 dan `kirim_katalog` tanpa kunci 0003). Tes menjalankan seluruh urutan dua kali lalu 0003 sekali lagi.
- **Setelah 0004 dijalankan**, 0001 atau 0003 yang diulang mengembalikan dua fungsi penyesuai ke skema `vendor`: 0004 wajib diulang sesudahnya.
- `inti.vendor_aktif` dipanggil per baris di `catatan_harga` (dua kueri berindeks: `peran_di` + kunci utama `vendor.rekaman`). Cukup untuk ribuan catatan; bila kelak lambat, ganti isi fungsi penyesuai saja.
- Harga hasil pemindahan Vendor 0005 punya `dibuat_oleh` kosong, jadi hanya pemilik/admin yang bisa menghapusnya (sesuai T6; dicatat, tidak diubah).
- Tes kursor memaksa `server_waktu` sama dengan `set session_replication_role = replica` (mematikan pemicu `cap_server`) dan memakai waktu masa depan agar baris uji lain tidak ikut.
- `harga` numeric(18,2), `isi`/`isi_baku` numeric(18,6). `harga_per_satuan_baku` tidak dibulatkan; pembulatan urusan aplikasi pembaca (Estim: dua desimal, dibagi paling akhir).

## 9. Langkah Fais yang tertunda
- **Lebur Vendor 1 (v0.3.0):** Supabase proyek **Strata Suite** → SQL Editor, urut: `strata-vendor` 0010 → `strata-estim` 0014 → `0004_akses_dari_estim.sql` di repo ini. Hasil yang benar: `BERES: 1026 catatan harga dipindah, akses harga mengikuti anggota Strata Estim`. Pembatalan berurutan terbalik.
- **K3 (v0.2.0):** (1) Gabungkan PR K3. (2) Supabase proyek **Strata Ledger** → SQL Editor → New query → tempel seluruh isi `supabase/migrations/0003_inti_perbaikan_k1k2.sql` → Run. **Jangan** ulang 0001/0002 (perubahan kecil di 0001 hanya agar bisa diulang kelak). (3) Periksa: `select inti.siap();` = 2. Aman untuk Strata Vendor v0.9.1 (tarik/kirim tetap sama; hanya perubahan yang dilarang kini ditolak server). (4) Sesi Vendor berikutnya: perbarui salinan migrasi `inti` (`scripts/salin-inti.mjs`), pakai kursor gabungan di `tarikKatalog`, sesuaikan tes yang memakai `harga_terkini` (harga uji kini perlu `vendor_ref`; HSD pindah ke `acuan_hsd`). Sesi Estim: pakai kontrak v2.
- **K0 (sudah dijalankan):** (1) Gabungkan PR K0. (2) Supabase proyek **Strata Ledger** → SQL Editor → jalankan `supabase/migrations/0001_inti_katalog.sql`, lalu `0002_inti_standar.sql`. (3) Supabase → pengaturan Data API → Exposed schemas → tambahkan `inti` → Save. (4) Periksa: `select count(*) from inti.generik;` = 2686. Aman dijalankan sekarang: aplikasi belum memakai `inti` sampai Vendor v0.8.0.
