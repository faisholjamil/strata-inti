// Membuat berkas padanan kode lama → kode baru untuk barang standar Strata.
// HANYA DIJALANKAN SATU KALI. Berkas hasilnya di-commit dan tidak boleh dibuat ulang:
// semua aplikasi Strata memetakan kode lama memakai berkas ini.
// Kode baru: huruf golongan + titik + 5 angka acak (10000–99999), tidak berurutan, unik.
import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import { randomInt } from 'node:crypto'

const TUJUAN = 'data/padanan-kode.json'
if (existsSync(TUJUAN)) {
  console.error(`${TUJUAN} sudah ada. Berkas padanan tidak boleh dibuat ulang (semua rujukan kode akan putus).`)
  process.exit(1)
}

const { sumberDaya } = JSON.parse(readFileSync('data/sumber-daya-strata.json', 'utf8'))
const terpakai = new Set()
const padanan = []
for (const s of sumberDaya) {
  if (!/^[TME]\.\d{3,4}$/.test(s.kode)) throw new Error('Kode lama tidak sah: ' + s.kode)
  let baru
  do baru = `${s.kode[0]}.${randomInt(10000, 100000)}`
  while (terpakai.has(baru))
  terpakai.add(baru)
  padanan.push({ lama: s.kode, baru })
}

const isi = {
  meta: {
    keterangan: 'Padanan tetap kode HSD lama → kode Strata baru. Dibuat satu kali, jangan diubah atau dibuat ulang.',
    dibuat: new Date().toISOString().slice(0, 10),
    jumlah: padanan.length,
  },
  padanan,
}
writeFileSync(TUJUAN, JSON.stringify(isi, null, 1) + '\n')
console.log(`${padanan.length} padanan ditulis ke ${TUJUAN}`)
