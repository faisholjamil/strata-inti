/**
 * Uji migrasi 0003 (perbaikan pemeriksaan independen K1 + K2): kunci generik produk & satuan baku,
 * kontrak Estim versi 2 (harga vendor aktif, acuan HSD terpisah), kursor gabungan tarik_katalog.
 */
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import { PGlite } from '@electric-sql/pglite'
import { MIGRASI, ORG_A, ORG_B, TIRUAN_SUPABASE, TIRUAN_VENDOR, U1, U2, U3, baru, harga, kirim, sebagai, sql } from './bantu'

const generik = (id: string, satuan: string, diubah = 10, uraian = 'Barang ' + id) =>
  ({ tabel: 'generik', id, diubah, isi: { golongan: 'M', uraian, satuan } })
const produk = (id: string, generik_id: string, diubah = 10, dihapus_pada: number | null = null) =>
  ({ tabel: 'produk', id, diubah, dihapus_pada, isi: { generik_id, merek: 'Merek ' + id, satuan: 'zak', isi_baku: 40 } })

let db: PGlite
beforeAll(async () => {
  db = new PGlite()
  await db.exec(TIRUAN_SUPABASE + TIRUAN_VENDOR)
  await db.exec(`insert into auth.users values ('${U1}'), ('${U2}'), ('${U3}');
    insert into vendor.anggota values ('${ORG_A}', '${U1}', 'pemilik'), ('${ORG_A}', '${U2}', 'anggota'), ('${ORG_B}', '${U3}', 'pemilik');`)
  for (let i = 0; i < 2; i++) for (const f of MIGRASI) await db.exec(sql(f)) // seluruh urutan dua kali
  await db.exec(sql('0003_inti_perbaikan_k1k2.sql')) // dan 0003 sekali lagi
}, 60000)
afterAll(async () => { await db.close() })

describe('migrasi 0003', () => {
  it('kontrak versi 2 dan hanya satu fungsi tarik_katalog', async () => {
    expect((await sebagai(db, U1, `select inti.siap() as s`))[0].s).toBe(2)
    const f = (await db.query(`select pg_get_function_identity_arguments(oid) as a from pg_proc
      where proname = 'tarik_katalog' and pronamespace = 'inti'::regnamespace`)).rows
    expect(f).toEqual([{ a: 'p_org uuid, p_sejak timestamp with time zone, p_batas integer, p_sejak_tabel text, p_sejak_id text' }])
  })
})

describe('kirim_katalog: kunci generik produk dan satuan baku', () => {
  beforeAll(async () => {
    const h = await kirim(db, U1, ORG_A, [
      generik('g-kg', 'kg'), generik('g-kg2', 'KG '), generik('g-m3', 'm3'), generik('g-bebas', 'm2'), generik('g-hapus', 'btg'),
      produk('p-harga', 'g-kg'), produk('p-hapus', 'g-kg'), produk('p-kosong', 'g-kg'),
      harga('h-p', { produk_id: 'p-harga', harga: 70000, satuan_jual: 'zak', isi: 40 }),
      harga('h-ph', { produk_id: 'p-hapus', harga: 70000, satuan_jual: 'zak', isi: 40 }),
      harga('h-g', { generik_id: 'g-hapus', harga: 50000, satuan_jual: 'btg', isi: 1 }),
    ])
    expect(h.every((x) => x.ok)).toBe(true)
    // Catatan harga yang terhapus tetap mengunci (bisa dipulihkan).
    const d = await kirim(db, U1, ORG_A, [
      harga('h-ph', { produk_id: 'p-hapus', harga: 70000, satuan_jual: 'zak', isi: 40 }, 11, 11),
      harga('h-g', { generik_id: 'g-hapus', harga: 50000, satuan_jual: 'btg', isi: 1 }, 11, 11),
    ])
    expect(d.every((x) => x.ok && x.diterapkan)).toBe(true)
  })

  it('produk yang punya catatan harga tidak bisa pindah ke generik bersatuan lain; satu baris gagal tidak menggagalkan batch', async () => {
    const h = await kirim(db, U1, ORG_A, [
      produk('p-harga', 'g-m3', 20),
      produk('p-hapus', 'g-m3', 20),
      produk('p-kosong', 'g-m3', 20), // tanpa catatan harga: boleh
      generik('g-baru-batch', 'kg', 20),
    ])
    expect(h.map((x) => x.ok)).toEqual([false, false, true, true])
    expect(h[0].pesan).toBe('Barang generik produk tidak bisa diganti karena produk sudah punya catatan harga dan satuan bakunya berbeda (kg → m3).')
    expect(h[1].pesan).toContain('satuan bakunya berbeda')
    const r = (await db.query(`select id, generik_id from inti.produk where id in ('p-harga', 'p-hapus', 'p-kosong') order by id`)).rows
    expect(r).toEqual([{ id: 'p-hapus', generik_id: 'g-kg' }, { id: 'p-harga', generik_id: 'g-kg' }, { id: 'p-kosong', generik_id: 'g-m3' }])
  })

  it('pindah generik diizinkan bila satuan baku kedua generik sama (huruf besar/kecil dan spasi diabaikan)', async () => {
    const h = await kirim(db, U1, ORG_A, [produk('p-harga', 'g-kg2', 21)])
    expect(h[0]).toMatchObject({ ok: true, diterapkan: true })
    // Perubahan lain pada produk (merek) tanpa ganti generik tetap jalan.
    const m = await kirim(db, U1, ORG_A, [{ ...produk('p-harga', 'g-kg2', 22), isi: { generik_id: 'g-kg2', merek: 'Tiga Roda', satuan: 'zak' } }])
    expect(m[0]).toMatchObject({ ok: true, diterapkan: true })
  })

  it('satuan generik organisasi yang dirujuk harga atau produk tidak bisa diubah', async () => {
    const h = await kirim(db, U2, ORG_A, [
      generik('g-kg', 'zak', 30),          // dirujuk produk
      generik('g-hapus', 'batang', 30),    // dirujuk harga terhapus
      generik('g-m3', 'm3', 30, 'Pasir'),  // satuan sama, uraian berubah: boleh
      generik('g-bebas', 'm²', 30),        // belum dirujuk: boleh
    ])
    expect(h.map((x) => x.ok)).toEqual([false, false, true, true])
    expect(h[0].pesan).toBe('Satuan baku barang tidak bisa diubah (kg → zak) karena sudah dipakai catatan harga atau produk. Buat barang baru untuk satuan lain.')
    expect(h[1].pesan).toContain('(btg → batang)')
    const r = (await db.query(`select id, satuan, uraian from inti.generik where id in ('g-kg', 'g-hapus', 'g-m3', 'g-bebas') order by id`)).rows
    expect(r).toEqual([
      { id: 'g-bebas', satuan: 'm²', uraian: 'Barang g-bebas' },
      { id: 'g-hapus', satuan: 'btg', uraian: 'Barang g-hapus' },
      { id: 'g-kg', satuan: 'kg', uraian: 'Barang g-kg' },
      { id: 'g-m3', satuan: 'm3', uraian: 'Pasir' },
    ])
  })

  it('kiriman yang lebih lama tetap diabaikan tanpa galat walau satuannya beda', async () => {
    const h = await kirim(db, U1, ORG_A, [generik('g-kg', 'zak', 5)])
    expect(h[0]).toMatchObject({ ok: true, diterapkan: false })
  })
})

describe('kontrak Estim versi 2', () => {
  const semen = baru('M.001')
  const pasir = baru('M.002')
  beforeAll(async () => {
    const h = await kirim(db, U1, ORG_A, [
      harga('k-maju', { generik_id: semen, harga: 2000, satuan_jual: 'kg', isi: 1, tanggal: '2026-12-01', vendor_ref: 'v-maju' }),
      harga('k-jaya', { generik_id: semen, harga: 1800, satuan_jual: 'kg', isi: 1, tanggal: '2026-12-03', vendor_ref: 'v-jaya', vendor_label: 'TB Jaya' }),
      harga('k-tutup', { generik_id: semen, harga: 1000, satuan_jual: 'kg', isi: 1, tanggal: '2026-12-08', vendor_ref: 'v-tutup', vendor_label: 'TB Tutup' }),
      harga('k-hsd', { generik_id: semen, harga: 1500, satuan_jual: 'kg', isi: 1, tanggal: '2026-12-10', sumber: 'hsd', vendor_ref: null, vendor_label: '' }),
      harga('k-hsd-lama', { generik_id: semen, harga: 1400, satuan_jual: 'kg', isi: 1, tanggal: '2026-06-01', sumber: 'hsd', vendor_ref: null, vendor_label: '' }),
      harga('k-tanpa', { generik_id: semen, harga: 900, satuan_jual: 'kg', isi: 1, tanggal: '2026-12-09', sumber: 'lainnya', vendor_ref: null, vendor_label: 'Kenalan' }),
      harga('k-pasir-hsd', { generik_id: pasir, harga: 250000, satuan_jual: 'm3', isi: 1, tanggal: '2026-11-01', sumber: 'hsd', vendor_ref: null, vendor_label: '' }),
    ])
    expect(h.every((x) => x.ok)).toBe(true)
    // Vendor v-tutup dihapus di aplikasi Vendor; v-maju & v-jaya masih ada (v-jaya belum tersinkron = dianggap aktif).
    await db.exec(`insert into vendor.rekaman(tabel, id, org_id, dihapus_pada) values
      ('vendor', 'v-maju', '${ORG_A}', null), ('vendor', 'v-tutup', '${ORG_A}', 99)`)
  })

  it('catatan_harga mendapat kolom vendor_aktif (kosong bila tanpa vendor)', async () => {
    const r = await sebagai(db, U1, `select id, vendor_aktif from inti.catatan_harga where id like 'k-%' and kode_generik = $1 order by id`, [semen])
    expect(r).toEqual([
      { id: 'k-hsd', vendor_aktif: null }, { id: 'k-hsd-lama', vendor_aktif: null }, { id: 'k-jaya', vendor_aktif: true },
      { id: 'k-maju', vendor_aktif: true }, { id: 'k-tanpa', vendor_aktif: null }, { id: 'k-tutup', vendor_aktif: false },
    ])
  })

  it('harga_terkini: hanya harga vendor aktif, acuan HSD di kolom terpisah, barang ber-HSD saja tetap muncul', async () => {
    const t = await sebagai(db, U1, `select kode_generik, kode_generik_lama, harga_per_satuan_baku::float as b, sumber, catatan_id,
      vendor_ref, vendor_label, jumlah_12_bulan, acuan_hsd::float as acuan, acuan_tanggal::text as acuan_tgl
      from inti.harga_terkini('33.19', array['M.001', $1])`, [pasir])
    expect(t).toEqual([
      { kode_generik: semen, kode_generik_lama: 'M.001', b: 1800, sumber: 'nota', catatan_id: 'k-jaya', vendor_ref: 'v-jaya',
        vendor_label: 'TB Jaya', jumlah_12_bulan: 2, acuan: 1500, acuan_tgl: '2026-12-10' },
      { kode_generik: pasir, kode_generik_lama: 'M.002', b: null, sumber: null, catatan_id: null, vendor_ref: null,
        vendor_label: null, jumlah_12_bulan: 0, acuan: 250000, acuan_tgl: '2026-11-01' },
    ].sort((a, b) => (a.kode_generik < b.kode_generik ? -1 : 1)))
    // Vendor dipulihkan → harganya kembali dipakai.
    await db.exec(`update vendor.rekaman set dihapus_pada = null where id = 'v-tutup'`)
    const p = await sebagai(db, U1, `select catatan_id from inti.harga_terkini('33.19', array[$1])`, [semen])
    expect(p).toEqual([{ catatan_id: 'k-tutup' }])
    await db.exec(`update vendor.rekaman set dihapus_pada = 99 where id = 'v-tutup'`)
  })

  it('sebaran_harga: tanpa HSD, tanpa vendor terhapus, tanpa harga tanpa vendor', async () => {
    const s = await sebagai(db, U1, `select jumlah, terendah::float as lo, median::float as med, tertinggi::float as hi, terbaru::float as baru
      from inti.sebaran_harga(array[$1], '33.19')`, [semen])
    expect(s).toEqual([{ jumlah: 2, lo: 1800, med: 1900, hi: 2000, baru: 1800 }])
    expect(await sebagai(db, U1, `select * from inti.sebaran_harga(array[$1])`, [pasir])).toEqual([])
  })

  it('RLS antarorganisasi: organisasi lain tidak melihat harga maupun status vendor', async () => {
    expect(await sebagai(db, U3, `select * from inti.harga_terkini(null)`)).toEqual([])
    expect(await sebagai(db, U3, `select * from inti.sebaran_harga(null)`)).toEqual([])
    expect((await sebagai(db, U3, `select count(*)::int as n from inti.catatan_harga`))[0].n).toBe(0)
    expect((await sebagai(db, U3, `select inti.vendor_aktif($1, 'v-tutup') as a`, [ORG_A]))[0].a).toBe(null)
    expect((await sebagai(db, U2, `select inti.vendor_aktif($1, 'v-tutup') as a`, [ORG_A]))[0].a).toBe(false)
    // Harga organisasi B dengan vendor_ref sama tidak tertukar status vendornya.
    await kirim(db, U3, ORG_B, [harga('kb-1', { generik_id: semen, harga: 1200, satuan_jual: 'kg', isi: 1, tanggal: '2026-12-11', vendor_ref: 'v-tutup' })])
    expect((await sebagai(db, U3, `select catatan_id from inti.harga_terkini(null, array[$1])`, [semen]))).toEqual([{ catatan_id: 'kb-1' }])
    expect((await sebagai(db, U1, `select catatan_id from inti.harga_terkini('33.19', array[$1])`, [semen]))).toEqual([{ catatan_id: 'k-jaya' }])
  })
})

describe('tarik_katalog kursor gabungan', () => {
  const W = '2030-01-01 00:00:00.123456+00' // di masa depan: hanya baris uji ini yang sesudahnya
  const W_SESUDAH = '2030-01-01 00:00:01+00'
  beforeAll(async () => {
    await kirim(db, U1, ORG_A, [
      harga('t-1', { generik_id: 'g-kg' }), harga('t-2', { generik_id: 'g-kg' }), harga('t-3', { generik_id: 'g-kg' }),
      produk('t-p', 'g-bebas'),
    ])
    // Tiga harga + satu produk dengan server_waktu sama persis (impor massal dalam satu transaksi), lalu satu yang lebih baru.
    await db.exec(`set session_replication_role = replica;
      update inti.harga set server_waktu = '${W}' where id in ('t-1', 't-2', 't-3');
      update inti.produk set server_waktu = '${W}' where id = 't-p';
      set session_replication_role = origin;`)
    await kirim(db, U1, ORG_A, [harga('t-4', { generik_id: 'g-kg' })])
    await db.exec(`set session_replication_role = replica;
      update inti.harga set server_waktu = '${W_SESUDAH}' where id = 't-4';
      set session_replication_role = origin;`)
  })

  type Hal = { tabel: string; id: string; w: string }
  async function halaman(kursor: Hal | null, batas: number): Promise<Hal[]> {
    return (await sebagai(db, U1, `select tabel, id, server_waktu::text as w from inti.tarik_katalog($1, $2::timestamptz, $3, $4, $5)`,
      [ORG_A, kursor?.w ?? null, batas, kursor?.tabel ?? null, kursor?.id ?? null])) as Hal[]
  }

  it('halaman sekecil apa pun tidak melewatkan baris berwaktu sama', async () => {
    const semua = (await halaman(null, 5000)).map((r) => r.tabel + ':' + r.id)
    // Mulai tepat sebelum kelompok berwaktu sama, tarik satu per satu.
    const sebelum = (await sebagai(db, U1, `select ($1::timestamptz - interval '1 microsecond')::text as w`, [W]))[0].w as string
    let kursor: Hal = { w: sebelum, tabel: 'a', id: 'a' }
    const dapat: string[] = []
    for (let i = 0; i < 20; i++) {
      const h = await halaman(kursor, 1)
      if (!h.length) break
      dapat.push(h[0].tabel + ':' + h[0].id)
      kursor = h[0]
    }
    expect(dapat).toEqual(['harga:t-1', 'harga:t-2', 'harga:t-3', 'produk:t-p', 'harga:t-4'])
    expect(semua.slice(-5)).toEqual(dapat)
  })

  it('pemanggilan lama (hanya p_sejak) tetap jalan dengan urutan dan batas yang sama', async () => {
    const lama = await sebagai(db, U1, `select tabel, id from inti.tarik_katalog($1, $2::timestamptz, $3)`, [ORG_A, W, 10])
    expect(lama.map((r) => r.id)).toEqual(['t-4']) // server_waktu > p_sejak, seperti v0.9.1 sekarang
    const bernama = await sebagai(db, U1, `select id from inti.tarik_katalog(p_org => $1, p_sejak => null, p_batas => 3)`, [ORG_A])
    expect(bernama.length).toBe(3)
    expect((await sebagai(db, U1, `select count(*)::int as n from inti.tarik_katalog($1)`, [ORG_A]))[0].n).toBe(1000) // batas bawaan tetap 1000
  })

  it('kursor tidak lengkap ditolak; organisasi lain tetap ditolak', async () => {
    await expect(sebagai(db, U1, `select * from inti.tarik_katalog($1, $2::timestamptz, 10, 'harga', null)`, [ORG_A, W])).rejects.toThrow('Kursor tarik tidak lengkap')
    await expect(sebagai(db, U1, `select * from inti.tarik_katalog($1, null, 10, 'harga', 't-1')`, [ORG_A])).rejects.toThrow('Kursor tarik tidak lengkap')
    await expect(sebagai(db, U3, `select * from inti.tarik_katalog($1, $2::timestamptz, 10, 'harga', 't-1')`, [ORG_A, W])).rejects.toThrow('Bukan anggota')
    const b = await sebagai(db, U3, `select tabel, id from inti.tarik_katalog($1, null, 5000)`, [ORG_B])
    expect(b.filter((r) => r.tabel !== 'generik').map((r) => r.id)).toEqual(['kb-1'])
    expect(await sebagai(db, U3, `select id from inti.tarik_katalog($1, $2::timestamptz, 10, 'generik', '')`, [ORG_B, W])).toEqual([])
  })
})
