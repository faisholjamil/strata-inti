/** Migrasi 0004: pemilik harga pindah ke organisasi Estim, akses mengikuti anggota Estim, dan pembatalannya. */
import { beforeAll, describe, expect, it } from 'vitest'
import { PGlite } from '@electric-sql/pglite'
import { readFileSync } from 'node:fs'
import { harga, kirim, MIGRASI, ORG_A, sebagai, sql, TIRUAN_SUPABASE, TIRUAN_VENDOR, U1, U2, U3, baru } from './bantu'

const ORG_E = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'
const U4 = '44444444-4444-4444-4444-444444444444' // tamu (klien)
const TIRUAN_ESTIM = `
create schema estim;
create table estim.organisasi (id uuid primary key);
create table estim.anggota (org_id uuid, user_id uuid, peran text, primary key (org_id, user_id));
create table estim.anggota_proyek (org_id uuid, proyek_id text, user_id uuid, peran text);
create table estim.rekaman (tabel text, id text, org_id uuid, isi jsonb not null default '{}', diubah bigint not null default 1,
  dihapus_pada bigint, primary key (org_id, tabel, id));
create function estim.staf_harga(p_org uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from estim.anggota_proyek a where a.org_id = p_org and a.user_id = auth.uid()
    and a.peran in ('manajer', 'estimator', 'pengadaan', 'keuangan')) $$;
insert into estim.organisasi values ('${ORG_E}');
insert into estim.anggota values ('${ORG_E}', '${U1}', 'pemilik'), ('${ORG_E}', '${U2}', 'anggota'), ('${ORG_E}', '${U3}', 'anggota'), ('${ORG_E}', '${U4}', 'tamu');
insert into estim.anggota_proyek values ('${ORG_E}', 'p1', '${U2}', 'pengadaan'), ('${ORG_E}', 'p1', '${U3}', 'pengawas'), ('${ORG_E}', 'p1', '${U4}', 'klien');
`
const F = '0004_akses_dari_estim.sql'
const lihat = (db: PGlite, u: string) => sebagai(db, u, `select id, vendor_aktif from inti.catatan_harga order by id`)

describe('migrasi 0004', () => {
  let db: PGlite
  const jalan = async (isi = sql(F)) => {
    const h = await db.exec(isi)
    return (h[h.length - 1].rows[0] as { hasil: string }).hasil
  }
  beforeAll(async () => {
    db = new PGlite()
    await db.exec(TIRUAN_SUPABASE + TIRUAN_VENDOR)
    for (const m of MIGRASI) await db.exec(sql(m))
    await db.exec(`insert into vendor.anggota values ('${ORG_A}', '${U1}', 'pemilik'), ('${ORG_A}', '${U2}', 'anggota');
      insert into vendor.rekaman (tabel, id, org_id) values ('vendor', 'v-maju', '${ORG_A}'), ('vendor', 'v-lama', '${ORG_A}');`)
    const r = await kirim(db, U1, ORG_A, [harga('h1', { generik_id: baru('M.001') }), harga('h2', { generik_id: baru('M.002'), vendor_ref: 'v-lama' })])
    expect(r.every((x) => x.ok)).toBe(true)
  }, 120_000)

  it('tanpa skema estim atau sebelum vendor disalin: tidak ada yang berubah', async () => {
    expect(await jalan()).toMatch(/^BELUM: skema estim/)
    await db.exec(TIRUAN_ESTIM)
    expect(await jalan()).toMatch(/^BELUM: 2 vendor belum ada di Estim/)
    expect(await lihat(db, U1)).toHaveLength(2)
    expect((await db.query(`select distinct org_id from inti.harga`)).rows).toEqual([{ org_id: ORG_A }])
  })

  it('memindah harga dan membatasi pembaca pada staf berperan harga; aman diulang', async () => {
    await db.exec(`insert into estim.rekaman (tabel, id, org_id, dihapus_pada) values ('pemasok', 'v-maju', '${ORG_E}', null), ('pemasok', 'v-lama', '${ORG_E}', 5);`)
    expect(await jalan()).toMatch(/^BERES: 2 catatan harga/)
    expect(await jalan()).toMatch(/^BERES: 0 catatan harga/)
    const h = [{ id: 'h1', vendor_aktif: true }, { id: 'h2', vendor_aktif: false }]
    expect(await lihat(db, U1)).toEqual(h)
    expect(await lihat(db, U2)).toEqual(h)
    expect(await lihat(db, U3)).toEqual([])
    expect(await lihat(db, U4)).toEqual([])
    await expect(kirim(db, U3, ORG_E, [harga('h3', { generik_id: baru('M.001') })])).rejects.toThrow()
    expect((await kirim(db, U2, ORG_E, [harga('h3', { generik_id: baru('M.001') })]))[0].ok).toBe(true)
  })

  it('pembatalan mengembalikan harga dan akses ke organisasi Vendor', async () => {
    expect(await jalan(readFileSync('supabase/pembatalan/0004_batal_akses_dari_estim.sql', 'utf8'))).toMatch(/^BERES/)
    expect((await db.query(`select distinct org_id from inti.harga`)).rows).toEqual([{ org_id: ORG_A }])
    expect((await lihat(db, U2)).length).toBe(3)
    expect(await lihat(db, U3)).toEqual([])
    expect(await jalan()).toMatch(/^BERES: 3/)
  })
})
