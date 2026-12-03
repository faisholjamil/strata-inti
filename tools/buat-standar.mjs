// Membuat supabase/migrations/0002_inti_standar.sql dari daftar standar + berkas padanan.
// `--cek`: hanya memeriksa bahwa berkas migrasi sama dengan hasil pembuatan ulang (dipakai `npm run periksa`).
import { readFileSync, writeFileSync } from 'node:fs'

const TUJUAN = 'supabase/migrations/0002_inti_standar.sql'
const { sumberDaya } = JSON.parse(readFileSync('data/sumber-daya-strata.json', 'utf8'))
const { padanan } = JSON.parse(readFileSync('data/padanan-kode.json', 'utf8'))
const peta = new Map(padanan.map((p) => [p.lama, p.baru]))

/** Satuan dirapikan: "nan" (kosong di Master) → '', "Jam" → "jam". Selain itu apa adanya. */
export function rapikanSatuan(s) {
  const t = String(s ?? '').trim()
  if (t === 'nan') return ''
  if (t === 'Jam') return 'jam'
  return t
}

const q = (s) => "'" + String(s).replace(/'/g, "''") + "'"
const baris = sumberDaya.map((s) => {
  const baru = peta.get(s.kode)
  if (!baru) throw new Error('Kode tanpa padanan: ' + s.kode)
  return `(${q(baru)}, ${q(baru)}, ${q(s.kode)}, ${q(s.uraian.trim())}, ${q(rapikanSatuan(s.satuan))})`
})
if (peta.size !== sumberDaya.length) throw new Error('Jumlah padanan tidak sama dengan daftar standar')

const sql = `-- Strata Inti 0002: isi ${sumberDaya.length} barang generik standar Strata (kode baru acak + kode HSD lama).
-- DIBUAT OTOMATIS oleh tools/buat-standar.mjs dari data/sumber-daya-strata.json + data/padanan-kode.json. Jangan disunting tangan.
-- Idempoten: barang yang sudah ada tidak diubah. Jalankan setelah 0001_inti_katalog.sql.

do $$
begin
  if to_regclass('inti.generik') is null then
    raise exception 'Skema inti belum ada. Jalankan 0001_inti_katalog.sql dulu.';
  end if;
end $$;

insert into inti.generik (id, kode, kode_lama, uraian, satuan, org_id, catatan, dibuat, diubah)
select v.id, v.kode, v.kode_lama, v.uraian, v.satuan, null, '', 1, 1
from (values
${baris.join(',\n')}
) as v(id, kode, kode_lama, uraian, satuan)
on conflict (id) do nothing;
`

if (process.argv.includes('--cek')) {
  const ada = readFileSync(TUJUAN, 'utf8')
  if (ada !== sql) { console.error(`${TUJUAN} berbeda dengan hasil pembuatan ulang. Jalankan npm run buat-standar.`); process.exit(1) }
  console.log(`${TUJUAN} sesuai (${sumberDaya.length} barang).`)
} else {
  writeFileSync(TUJUAN, sql)
  console.log(`${TUJUAN} ditulis (${sumberDaya.length} barang).`)
}
