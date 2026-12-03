/**
 * Uji migrasi skema `inti` dengan PGlite (Postgres di Node).
 * Supabase (auth, publikasi realtime) dan keanggotaan Strata Vendor ditiru seperlunya.
 */
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import { PGlite } from '@electric-sql/pglite'
import { createHash } from 'node:crypto'
import { readFileSync, readdirSync } from 'node:fs'

const TIRUAN_SUPABASE = `
create role anon nologin; create role authenticated nologin;
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
grant usage on schema auth to authenticated; grant execute on function auth.uid() to authenticated;
create publication supabase_realtime;
`
const TIRUAN_VENDOR = `
create schema vendor;
create table vendor.anggota (org_id uuid, user_id uuid, peran text, primary key (org_id, user_id));
`
const U1 = '11111111-1111-1111-1111-111111111111' // pemilik org A
const U2 = '22222222-2222-2222-2222-222222222222' // anggota org A
const U3 = '33333333-3333-3333-3333-333333333333' // pemilik org B
const ORG_A = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
const ORG_B = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'

const MIGRASI = readdirSync('supabase/migrations').filter((f) => f.endsWith('.sql')).sort()
const sql = (f: string) => readFileSync('supabase/migrations/' + f, 'utf8')
const padanan = JSON.parse(readFileSync('data/padanan-kode.json', 'utf8')).padanan as { lama: string; baru: string }[]
const standar = JSON.parse(readFileSync('data/sumber-daya-strata.json', 'utf8')).sumberDaya as { kode: string }[]

type Baris = Record<string, unknown>
async function sebagai(db: PGlite, user: string | null, q: string, param: unknown[] = []): Promise<Baris[]> {
  await db.exec(`reset role; select set_config('request.jwt.claim.sub', '${user ?? ''}', false);`)
  if (user) await db.exec('set role authenticated')
  try { return (await db.query(q, param)).rows as Baris[] } finally { await db.exec('reset role') }
}
async function kirim(db: PGlite, user: string, org: string, baris: unknown[]) {
  const r = await sebagai(db, user, `select inti.kirim_katalog($1, $2::jsonb) as h`, [org, JSON.stringify(baris)])
  return r[0].h as { tabel: string; id: string; ok: boolean; diterapkan?: boolean; kode?: string; pesan?: string }[]
}
const harga = (id: string, isi: Record<string, unknown>, diubah = 10, dihapus_pada: number | null = null) => ({
  tabel: 'harga', id, diubah, dihapus_pada,
  isi: { kode_kab: '33.19', tanggal: '2026-12-01', harga: 70000, satuan_jual: 'zak', isi: 1, sumber: 'nota', vendor_label: 'TB Maju', ...isi },
})
const baru = (lama: string) => padanan.find((p) => p.lama === lama)!.baru

describe('berkas padanan kode', () => {
  it('lengkap, unik, berbentuk golongan + 5 angka, dan terkunci', () => {
    expect(padanan.length).toBe(2686)
    expect(new Set(padanan.map((p) => p.baru)).size).toBe(2686)
    expect(new Set(padanan.map((p) => p.lama))).toEqual(new Set(standar.map((s) => s.kode)))
    for (const p of padanan) {
      expect(p.baru).toMatch(/^[TME]\.[1-9]\d{4}$/)
      expect(p.baru[0]).toBe(p.lama[0])
    }
    // Sidik isi: berkas padanan tidak boleh berubah. Bila tes ini gagal, berkas telah disunting atau dibuat ulang.
    const sidik = createHash('sha256').update(readFileSync('data/padanan-kode.json')).digest('hex')
    expect(sidik).toBe('d849eb148d08826ad3d358cfdf94923e3c6df222a0b3409292fdf0ca91b33239')
  })
})

describe('urutan migrasi', () => {
  it('0002 berhenti dengan pesan jelas bila 0001 belum dijalankan', async () => {
    const db = new PGlite()
    await db.exec(TIRUAN_SUPABASE)
    await expect(db.exec(sql('0002_inti_standar.sql'))).rejects.toThrow('Jalankan 0001_inti_katalog.sql dulu')
    await db.close()
  })

  it('terpasang walau skema vendor belum ada: standar terbaca, data organisasi tertutup', async () => {
    const db = new PGlite()
    await db.exec(TIRUAN_SUPABASE)
    for (const f of MIGRASI) await db.exec(sql(f))
    expect((await sebagai(db, U1, `select count(*)::int as n from inti.katalog_generik`))[0].n).toBe(2686)
    expect((await sebagai(db, U1, `select inti.boleh_akses($1) as b`, [ORG_A]))[0].b).toBe(false)
    await expect(kirim(db, U1, ORG_A, [])).rejects.toThrow('Bukan anggota')
    await db.close()
  })
})

describe('skema inti', () => {
  let db: PGlite
  beforeAll(async () => {
    db = new PGlite()
    await db.exec(TIRUAN_SUPABASE + TIRUAN_VENDOR)
    await db.exec(`insert into auth.users values ('${U1}'), ('${U2}'), ('${U3}');
      insert into vendor.anggota values ('${ORG_A}', '${U1}', 'pemilik'), ('${ORG_A}', '${U2}', 'anggota'), ('${ORG_B}', '${U3}', 'pemilik');`)
    for (let i = 0; i < 2; i++) for (const f of MIGRASI) await db.exec(sql(f)) // dua kali: idempoten
  }, 60000)
  afterAll(async () => { await db.close() })

  it('isi standar sesuai padanan, satuan dirapikan, siap() = 1', async () => {
    const r = await sebagai(db, U1, `select count(*)::int as n, count(distinct kode)::int as k from inti.generik where org_id is null`)
    expect(r[0]).toEqual({ n: 2686, k: 2686 })
    const t = await sebagai(db, U1, `select id, kode, kode_lama, golongan, uraian, satuan from inti.generik where kode_lama = 'T.001'`)
    expect(t[0]).toEqual({ id: baru('T.001'), kode: baru('T.001'), kode_lama: 'T.001', golongan: 'tenaga', uraian: 'Pekerja', satuan: 'OH' })
    expect((await sebagai(db, U1, `select count(*)::int as n from inti.generik where satuan in ('nan', 'Jam')`))[0].n).toBe(0)
    expect((await sebagai(db, U1, `select inti.siap() as s`))[0].s).toBe(1)
    expect((await sebagai(db, null, `select count(*)::int as n from inti.kode_terpakai`))[0].n).toBe(2686)
  })

  it('barang tambahan organisasi mendapat kode acak; barang standar tidak bisa diubah', async () => {
    const h = await kirim(db, U2, ORG_A, [
      { tabel: 'generik', id: 'g-org-1', diubah: 10, isi: { golongan: 'M', uraian: 'Pasir Muria', satuan: 'm3', kode_lama: 'X-01' } },
      { tabel: 'generik', id: baru('M.001') ?? 'x', diubah: 99, isi: { uraian: 'Diubah' } },
      { tabel: 'generik', id: 'M.12345', diubah: 10, isi: { golongan: 'M', uraian: 'Palsu' } },
      { tabel: 'generik', id: 'g-org-2', diubah: 10, isi: { golongan: 'M', uraian: 'Kode lama standar', kode_lama: 'T.001' } },
      { tabel: 'generik', id: 'g-org-3', diubah: 10, isi: { golongan: 'X', uraian: 'Golongan salah' } },
    ])
    expect(h.map((x) => x.ok)).toEqual([true, false, false, false, false])
    expect(h[0].kode).toMatch(/^M\.[1-9]\d{4}$/)
    expect(padanan.some((p) => p.baru === h[0].kode)).toBe(false)
    expect(h[2].pesan).toContain('tidak boleh berbentuk kode')
    expect(h[3].pesan).toContain('milik barang standar')
    expect(h[4].pesan).toContain('Golongan')
  })

  it('id standar yang dikirim ditolak per baris tanpa menggagalkan yang lain', async () => {
    const h = await kirim(db, U1, ORG_A, [
      { tabel: 'generik', id: baru('T.001'), diubah: 99, isi: { uraian: 'Ubah standar' } },
      harga('h-std', { generik_id: baru('T.001'), satuan_jual: 'OH', harga: 120000 }),
    ])
    expect(h.map((x) => x.ok)).toEqual([false, true])
    expect(h[0].pesan).toContain('standar tidak bisa diubah')
  })

  it('kode acak tidak pernah memakai kode yang sudah terpakai', async () => {
    await db.exec(`insert into inti.kode_terpakai(kode) values ('T.10000'), ('T.10001') on conflict do nothing`)
    for (let i = 0; i < 5; i++) expect((await db.query(`select inti.kode_acak('T', 10000, 10002) as k`)).rows[0]).toEqual({ k: 'T.10002' })
    await db.exec(`insert into inti.kode_terpakai(kode) values ('T.10002')`)
    await expect(db.query(`select inti.kode_acak('T', 10000, 10002)`)).rejects.toThrow('sudah habis')
    await expect(sebagai(db, U1, `select inti.kode_acak('T')`)).rejects.toThrow()
  })

  it('produk mendapat kode P berurutan yang terkunci; hanya merujuk barang standar atau milik sendiri', async () => {
    const h = await kirim(db, U1, ORG_A, [
      { tabel: 'produk', id: 'p1', diubah: 10, isi: { generik_id: 'g-org-1', merek: 'Muria', satuan: 'truk', isi_baku: 7 } },
      { tabel: 'produk', id: 'p2', diubah: 10, isi: { generik_id: baru('T.001'), merek: 'Tiga Roda', tipe: 'PCC', satuan: 'zak 40 kg', isi_baku: 40 } },
    ])
    expect(h.map((x) => x.kode)).toEqual(['P-000001', 'P-000002'])
    const lain = await kirim(db, U3, ORG_B, [{ tabel: 'produk', id: 'p-b', diubah: 10, isi: { generik_id: 'g-org-1', merek: 'Curi', satuan: 'zak' } }])
    expect(lain[0].ok).toBe(false)
    expect(lain[0].pesan).toContain('organisasi lain')
    // Ubah produk tidak mengubah kode.
    const u = await kirim(db, U1, ORG_A, [{ tabel: 'produk', id: 'p1', diubah: 11, isi: { generik_id: 'g-org-1', merek: 'Muria Jaya', satuan: 'truk', isi_baku: 7 } }])
    expect(u[0]).toMatchObject({ ok: true, diterapkan: true, kode: 'P-000001' })
  })

  it('aplikasi tidak bisa menulis tabel langsung; kolom kunci tidak bisa diubah', async () => {
    await expect(sebagai(db, U1, `update inti.generik set kode = 'M.11111' where id = 'g-org-1'`)).rejects.toThrow()
    await expect(sebagai(db, U1, `insert into inti.harga(id) values ('x')`)).rejects.toThrow()
    const k = (await db.query(`select kode from inti.generik where id = 'g-org-1'`)).rows[0] as { kode: string }
    await db.exec(`update inti.generik set kode = 'M.11111', kode_lama = 'Z', org_id = '${ORG_B}', dibuat = 5 where id = 'g-org-1'`)
    expect((await db.query(`select kode, kode_lama, org_id, dibuat from inti.generik where id = 'g-org-1'`)).rows[0])
      .toEqual({ kode: k.kode, kode_lama: 'X-01', org_id: ORG_A, dibuat: 10 })
  })

  it('catatan harga: tepat satu barang, kab/kota sah, yang lebih lama diabaikan', async () => {
    const h = await kirim(db, U1, ORG_A, [
      harga('h1', { generik_id: 'g-org-1', harga: 1400000, satuan_jual: 'truk', isi: 7, tanggal: '2026-11-01' }),
      harga('h-dua', { generik_id: 'g-org-1', produk_id: 'p1' }),
      harga('h-nol', {}),
      harga('h-kab', { generik_id: 'g-org-1', kode_kab: 'Kudus' }),
      harga('h-min', { generik_id: 'g-org-1', harga: -5 }),
    ])
    expect(h.map((x) => x.ok)).toEqual([true, false, false, false, false])
    const lama = await kirim(db, U1, ORG_A, [harga('h1', { generik_id: 'g-org-1', harga: 1 }, 9)])
    expect(lama[0]).toMatchObject({ ok: true, diterapkan: false })
    expect((await sebagai(db, U1, `select harga from inti.harga where id = 'h1'`))[0].harga).toBe('1400000.00')
  })

  it('hak hapus: anggota tidak bisa menghapus barang/produk/harga orang lain, bisa menghapus harga sendiri', async () => {
    await kirim(db, U2, ORG_A, [harga('h-u2', { generik_id: 'g-org-1' })])
    const h = await kirim(db, U2, ORG_A, [
      { tabel: 'generik', id: 'g-org-1', diubah: 20, dihapus_pada: 20, isi: { uraian: 'Pasir Muria', satuan: 'm3' } },
      { tabel: 'produk', id: 'p2', diubah: 20, dihapus_pada: 20, isi: { generik_id: baru('T.001'), merek: 'Tiga Roda', satuan: 'zak 40 kg' } },
      harga('h1', { generik_id: 'g-org-1', harga: 1400000, satuan_jual: 'truk', isi: 7, tanggal: '2026-11-01' }, 20, 20),
      harga('h-u2', { generik_id: 'g-org-1' }, 20, 20),
    ])
    expect(h.map((x) => x.ok)).toEqual([false, false, false, true])
    const p = await kirim(db, U1, ORG_A, [harga('h-u2', { generik_id: 'g-org-1' }, 21, null)])
    expect(p[0]).toMatchObject({ ok: true, diterapkan: true }) // pemilik memulihkan
    const log = (await sebagai(db, U1, `select aksi from inti.log_audit where rek_id = 'h-u2' order by id`)).map((r) => r.aksi)
    expect(log).toEqual(['tambah', 'hapus', 'pulihkan'])
  })

  it('RLS: organisasi lain hanya melihat barang standar', async () => {
    expect((await sebagai(db, U3, `select count(*)::int as n from inti.katalog_generik`))[0].n).toBe(2686)
    for (const t of ['inti.katalog_produk', 'inti.catatan_harga', 'inti.log_audit', 'inti.produk', 'inti.harga']) {
      expect((await sebagai(db, U3, `select count(*)::int as n from ${t}`))[0].n).toBe(0)
    }
    expect((await sebagai(db, U3, `select * from inti.harga_terkini(null)`)).length).toBe(0)
    await expect(kirim(db, U3, ORG_A, [])).rejects.toThrow('Bukan anggota')
    await expect(sebagai(db, U3, `select * from inti.tarik_katalog($1)`, [ORG_A])).rejects.toThrow('Bukan anggota')
    expect((await sebagai(db, null, `select count(*)::int as n from inti.katalog_generik`)).length).toBe(1)
  })

  it('kontrak Estim: harga per satuan baku, produk ikut generiknya, kode lama diterima', async () => {
    const semen = baru('M.001')
    await kirim(db, U1, ORG_A, [
      { tabel: 'produk', id: 'p-semen', diubah: 30, isi: { generik_id: semen, merek: 'Tiga Roda', satuan: 'zak 50 kg', isi_baku: 50 } },
      harga('s1', { generik_id: semen, harga: 1500, satuan_jual: 'kg', isi: 1, tanggal: '2026-11-20' }, 30),
      harga('s2', { produk_id: 'p-semen', harga: 70000, satuan_jual: 'zak', isi: 50, tanggal: '2026-12-01' }, 30),
      harga('s3', { generik_id: semen, harga: 2000, satuan_jual: 'kg', isi: 1, tanggal: '2026-12-01' }, 31),
      harga('s4', { generik_id: semen, harga: 900000, satuan_jual: 'borongan', isi: null, tanggal: '2026-12-02' }, 31),
      harga('s5', { generik_id: semen, harga: 1700, satuan_jual: 'kg', isi: 1, tanggal: '2026-12-01', kode_kab: '33.74' }, 32),
    ])
    const c = await sebagai(db, U1, `select id, kode_produk, merek, harga_per_satuan_baku::float as b from inti.catatan_harga where kode_generik = $1 order by id`, [semen])
    expect(c).toEqual([
      { id: 's1', kode_produk: null, merek: null, b: 1500 },
      // P-000003 terpakai oleh kiriman organisasi B yang ditolak: nomor boleh berlubang, tidak pernah dipakai ulang.
      { id: 's2', kode_produk: 'P-000004', merek: 'Tiga Roda', b: 1400 },
      { id: 's3', kode_produk: null, merek: null, b: 2000 },
      { id: 's4', kode_produk: null, merek: null, b: null },
      { id: 's5', kode_produk: null, merek: null, b: 1700 },
    ])
    // Terbaru di Kudus: tanggal sama (01/12) → diubah terbesar (s3); borongan s4 tidak dihitung.
    const t = await sebagai(db, U1, `select kode_generik, kode_generik_lama, harga_per_satuan_baku::float as b, catatan_id, jumlah_12_bulan from inti.harga_terkini('33.19', array['M.001'])`)
    expect(t).toEqual([{ kode_generik: semen, kode_generik_lama: 'M.001', b: 2000, catatan_id: 's3', jumlah_12_bulan: 3 }])
    const s = await sebagai(db, U1, `select jumlah, terendah::float as lo, median::float as med, tertinggi::float as hi, terbaru::float as baru from inti.sebaran_harga(array[$1])`, [semen])
    expect(s).toEqual([{ jumlah: 4, lo: 1400, med: 1600, hi: 2000, baru: 1700 }])
    // Produk terhapus → harganya tidak ikut kontrak.
    await kirim(db, U1, ORG_A, [{ tabel: 'produk', id: 'p-semen', diubah: 40, dihapus_pada: 40, isi: { generik_id: semen, merek: 'Tiga Roda', satuan: 'zak 50 kg', isi_baku: 50 } }])
    expect((await sebagai(db, U1, `select count(*)::int as n from inti.catatan_harga where id = 's2'`))[0].n).toBe(0)
  })

  it('tarik katalog: standar + data organisasi, lalu hanya perubahan baru', async () => {
    const semua = await sebagai(db, U1, `select tabel, id, isi from inti.tarik_katalog($1, null, 5000)`, [ORG_A])
    expect(semua.filter((r) => r.tabel === 'generik').length).toBe(2686 + 1)
    expect(semua.some((r) => r.tabel === 'produk' && r.id === 'p1')).toBe(true)
    const isi = semua.find((r) => r.id === 'h1')!.isi as Record<string, unknown>
    expect(isi).toMatchObject({ kode_kab: '33.19', satuan_jual: 'truk', sumber: 'nota' })
    expect(isi).not.toHaveProperty('server_waktu')
    const akhir = (await sebagai(db, U1, `select max(server_waktu) as w from inti.tarik_katalog($1, null, 5000)`, [ORG_A]))[0].w as Date
    await kirim(db, U1, ORG_A, [harga('h-baru', { generik_id: 'g-org-1' }, 50)])
    const baru2 = await sebagai(db, U1, `select id from inti.tarik_katalog($1, $2)`, [ORG_A, akhir.toISOString()])
    expect(baru2.map((r) => r.id)).toEqual(['h-baru'])
  })

  it('pindah organisasi hanya dari SQL Editor dan memindahkan semua data', async () => {
    await expect(sebagai(db, U1, `select inti.peta_org($1, $2)`, [ORG_A, ORG_B])).rejects.toThrow()
    const ORG_C = 'cccccccc-cccc-cccc-cccc-cccccccccccc'
    const r = (await db.query(`select inti.peta_org($1, $2) as r`, [ORG_A, ORG_C])).rows[0] as { r: Record<string, number> }
    expect(r.r.generik).toBe(1)
    expect(r.r.produk).toBe(3)
    expect((await db.query(`select count(*)::int as n from inti.harga where org_id = $1`, [ORG_A])).rows[0]).toEqual({ n: 0 })
    // Kunci org kembali aktif setelah pemindahan.
    await db.exec(`update inti.generik set org_id = '${ORG_A}' where id = 'g-org-1'`)
    expect((await db.query(`select org_id from inti.generik where id = 'g-org-1'`)).rows[0]).toEqual({ org_id: ORG_C })
  })

  it('realtime memuat tiga tabel katalog', async () => {
    const r = (await db.query(`select tablename from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'inti' order by 1`)).rows
    expect(r.map((x) => (x as { tablename: string }).tablename)).toEqual(['generik', 'harga', 'produk'])
  })
})
