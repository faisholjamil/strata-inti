# Strata Inti — CLAUDE.md

## 1. Ringkasan
- **Nama:** Strata Inti (skema Supabase `inti`).
- **Tujuan:** data bersama Strata Suite. Isi sekarang: **katalog barang 3 lapis** (barang generik, produk bermerek, catatan harga). Kelak juga akun, organisasi, dan anggota bersama.
- **Pengguna:** aplikasi Strata, bukan orang. Strata Vendor mengisi katalog dan harga; Strata Estim membaca lewat kontrak (bagian 4).
- **Profil:** tanpa tampilan. Isinya migrasi SQL, data acuan, skrip pembuat, dan tes PGlite.
- **Server:** proyek Supabase yang sama dengan Strata Ledger, Vendor, dan Estim (pindah ke proyek berbayar sebelum dijual).

## 2. Keputusan tetap
- Mengikuti skill **mulai-aplikasi-strata** bagian 8 (Suite Strata) dan rancangan rinci di `strata-vendor` CLAUDE.md bagian 3B (jawaban Fais T1–T8, 03/12/2026).
- Migrasi skema `inti` **hanya** ditulis di repo ini, bernomor sendiri. Repo aplikasi tidak pernah membuat atau mengubah objek `inti`, dan migrasi di sini tidak pernah mengubah skema aplikasi.
- Satu-satunya rujukan ke skema lain: `inti.peran_di` membaca `vendor.anggota` (sementara, lewat SQL dinamis dan `to_regclass`, jadi `inti` tetap terpasang tanpa skema `vendor`).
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
- `tests/migrasi.test.ts` — uji PGlite.

## 4. Kontrak baca (versi 1, untuk Estim dan aplikasi lain)
Hanya objek ini yang boleh dipakai aplikasi lain. Perubahan yang merusak = nama baru; nama lama dipertahankan sampai semua aplikasi pindah. Semua view `security_invoker` dan tanpa baris terhapus.
- `inti.siap()` → 1.
- `inti.katalog_generik` — kode, kode_lama, golongan (tenaga/bahan/alat), uraian, satuan, standar, org_id.
- `inti.katalog_produk` — kode_produk, kode_generik, kode_generik_lama, merek, tipe, spesifikasi, satuan, isi_baku, org_id.
- `inti.catatan_harga` — id, kode_generik, kode_generik_lama, kode_produk, merek, kode_kab, tanggal, harga, satuan_jual, isi, harga_per_satuan_baku (harga ÷ isi presisi penuh; kosong bila borongan), satuan_baku, sumber, vendor_ref, vendor_label, termasuk_antar, umur_hari (Asia/Jakarta), org_id, diubah. Harga produk atau barang yang terhapus tidak ikut.
- `inti.harga_terkini(p_kode_kab, p_kode[])` — per kode generik: harga per satuan baku terbaru (tanggal terakhir, lalu `diubah` terbesar), tanggal, sumber, kode_kab, catatan_id, vendor_label, jumlah_12_bulan. `p_kode_kab` kosong = semua wilayah; `p_kode` boleh kode baru atau lama.
- `inti.sebaran_harga(p_kode[], p_kode_kab, p_hari = 365)` — jumlah, terendah, median, tertinggi, terbaru.
- Akses (T5): akun hanya melihat data organisasi yang ia ikuti menurut `inti.peran_di` (sementara = anggota organisasi Strata Vendor) ditambah barang standar.

## 5. Kiriman dan tarikan (untuk aplikasi pengisi)
- Tulis **hanya** lewat `inti.kirim_katalog(p_org, p_baris)`; aplikasi tidak punya hak insert/update/delete langsung.
- Baris: `{tabel: 'generik'|'produk'|'harga', id, diubah, dihapus_pada, isi}`. Maksimal 500 baris per kiriman. Hasil per baris: `{tabel, id, ok, diterapkan, kode?, pesan?}`. Satu baris gagal tidak menggagalkan yang lain; baris dengan `diubah` ≤ yang di server diabaikan (`diterapkan: false`).
- Kunci `isi` (snake_case):
  - generik: `golongan` (T/M/E, wajib saat baru), `uraian`, `satuan`, `catatan`, `kode_lama` (opsional, tidak boleh kode lama barang standar), `dibuat`. Id barang baru tidak boleh berbentuk kode. Kode diberikan server dan dikembalikan di hasil.
  - produk: `generik_id`, `merek`, `tipe`, `spesifikasi`, `satuan`, `isi_baku`, `catatan`, `dibuat`. Kode `P-` dikembalikan di hasil.
  - harga: `generik_id` atau `produk_id` (tepat satu), `vendor_ref`, `vendor_label`, `kode_kab`, `tanggal` (YYYY-MM-DD), `harga`, `satuan_jual`, `isi`, `sumber` (survei/penawaran/nota/telepon/hsd/lainnya), `termasuk_antar`, `catatan`, `dibuat`.
- Tarik: `inti.tarik_katalog(p_org, p_sejak, p_batas ≤ 5000)` → baris `{tabel, id, isi, diubah, dihapus_pada, server_waktu}` urut `server_waktu`; `isi` = seluruh kolom tabel (snake_case) tanpa `server_waktu`/`diubah_oleh`. Barang standar ikut (tarikan pertama ±2,700 baris).
- Kolom yang dikunci pemicu: `kode`, `kode_lama`, `org_id`, `dibuat`, `dibuat_oleh`.
- `inti.peta_org(lama, baru)`: memindahkan semua data organisasi (untuk organisasi bersama kelak). Hanya dari SQL Editor.

## 6. Tahapan
- **K0 (v0.1.0, 03/12/2026) — selesai, menunggu Fais:** skema katalog, 2,686 barang standar berkode baru, kontrak baca, tes.
- **K1:** di `strata-vendor` (v0.8.0): pemindahan katalog & harga lama dari skema `vendor`, sinkron Vendor lewat `inti`.
- **K2:** di `strata-vendor` (v0.9.0): produk bermerek.
- Sesi Estim: pindah ke kode baru (berkas padanan), baca harga lewat kontrak.
- Kelak: akun & organisasi bersama di `inti` (ganti isi `inti.peran_di`, jalankan `inti.peta_org`).

## 7. Riwayat versi
| Versi | Tanggal | Perubahan |
|---|---|---|
| 0.1.0 | 03/12/2026 | K0: skema `inti` (generik, produk, harga, kode terpakai, log audit), kode acak + padanan 2,686 kode lama, kirim/tarik per baris, kontrak baca v1, RLS, Realtime, tes PGlite |

## 8. Catatan teknis
- Tes: `npm test` (PGlite meniru `auth.uid()`, publikasi Realtime, dan `vendor.anggota`). `npm run periksa` = cek berkas 0002 + tes. Migrasi dijalankan dua kali di tes (idempoten).
- plpgsql tidak menjamin urutan evaluasi `a or b`/`a and b`: pemicu yang dipakai beberapa tabel membaca kolom lewat `to_jsonb(new)->>'kolom'` (dulu galat "record new has no field produk_id").
- `inti.kode_acak(golongan, min, maks)`: acak lalu cek `inti.kode_terpakai`; setelah 2,000 percobaan mencari yang kosong secara berurutan; habis = galat. `min/maks` hanya untuk tes. Tidak bisa dipanggil aplikasi.
- `inti.kode_terpakai` diisi pemicu setiap barang baru masuk; tidak pernah dikurangi.
- Barang standar memakai `dibuat = diubah = 1` dan tidak dicatat di log audit (riwayatnya ada di git).
- `harga` numeric(18,2), `isi`/`isi_baku` numeric(18,6). `harga_per_satuan_baku` tidak dibulatkan; pembulatan urusan aplikasi pembaca (Estim: dua desimal, dibagi paling akhir).

## 9. Langkah Fais yang tertunda
- **K0:** (1) Gabungkan PR K0. (2) Supabase proyek **Strata Ledger** → SQL Editor → jalankan `supabase/migrations/0001_inti_katalog.sql`, lalu `0002_inti_standar.sql`. (3) Supabase → pengaturan Data API → Exposed schemas → tambahkan `inti` → Save. (4) Periksa: `select count(*) from inti.generik;` = 2686. Aman dijalankan sekarang: aplikasi belum memakai `inti` sampai Vendor v0.8.0.
