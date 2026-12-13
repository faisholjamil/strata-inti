/** Bantuan uji PGlite bersama: tiruan Supabase & Strata Vendor, pemanggil sebagai pengguna, pembuat baris kiriman. */
import { PGlite } from '@electric-sql/pglite'
import { readFileSync, readdirSync } from 'node:fs'

export const TIRUAN_SUPABASE = `
create role anon nologin; create role authenticated nologin;
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
grant usage on schema auth to authenticated; grant execute on function auth.uid() to authenticated;
create publication supabase_realtime;
`
export const TIRUAN_VENDOR = `
create schema vendor;
create table vendor.anggota (org_id uuid, user_id uuid, peran text, primary key (org_id, user_id));
create table vendor.rekaman (tabel text, id text, org_id uuid, isi jsonb not null default '{}', diubah bigint not null default 1,
  dihapus_pada bigint, primary key (org_id, tabel, id));
`
export const U1 = '11111111-1111-1111-1111-111111111111' // pemilik org A
export const U2 = '22222222-2222-2222-2222-222222222222' // anggota org A
export const U3 = '33333333-3333-3333-3333-333333333333' // pemilik org B
export const ORG_A = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
export const ORG_B = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'

export const MIGRASI = readdirSync('supabase/migrations').filter((f) => f.endsWith('.sql')).sort()
export const sql = (f: string) => readFileSync('supabase/migrations/' + f, 'utf8')
export const padanan = JSON.parse(readFileSync('data/padanan-kode.json', 'utf8')).padanan as { lama: string; baru: string }[]
export const standar = JSON.parse(readFileSync('data/sumber-daya-strata.json', 'utf8')).sumberDaya as { kode: string }[]

export type Baris = Record<string, unknown>
export async function sebagai(db: PGlite, user: string | null, q: string, param: unknown[] = []): Promise<Baris[]> {
  await db.exec(`reset role; select set_config('request.jwt.claim.sub', '${user ?? ''}', false);`)
  if (user) await db.exec('set role authenticated')
  try { return (await db.query(q, param)).rows as Baris[] } finally { await db.exec('reset role') }
}
export async function kirim(db: PGlite, user: string, org: string, baris: unknown[]) {
  const r = await sebagai(db, user, `select inti.kirim_katalog($1, $2::jsonb) as h`, [org, JSON.stringify(baris)])
  return r[0].h as { tabel: string; id: string; ok: boolean; diterapkan?: boolean; kode?: string; pesan?: string }[]
}
export const harga = (id: string, isi: Record<string, unknown>, diubah = 10, dihapus_pada: number | null = null) => ({
  tabel: 'harga', id, diubah, dihapus_pada,
  isi: { kode_kab: '33.19', tanggal: '2026-12-01', harga: 70000, satuan_jual: 'zak', isi: 1, sumber: 'nota', vendor_ref: 'v-maju', vendor_label: 'TB Maju', ...isi },
})
export const baru = (lama: string) => padanan.find((p) => p.lama === lama)!.baru
