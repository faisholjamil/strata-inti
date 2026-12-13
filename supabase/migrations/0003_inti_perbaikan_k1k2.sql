-- Strata Inti 0003: perbaikan hasil pemeriksaan independen Paket Katalog K1 + K2 (strata-vendor 3B.12).
--   1. kirim_katalog: generik produk dan satuan baku generik organisasi dikunci bila sudah dipakai.
--   2. Kontrak Estim versi 2 (siap() = 2): harga_terkini / sebaran_harga hanya harga vendor aktif,
--      acuan HSD di kolom terpisah; penyesuai baru inti.vendor_aktif; catatan_harga + kolom vendor_aktif.
--   3. tarik_katalog: kursor gabungan (server_waktu, tabel, id); pemanggilan lama (hanya p_sejak) tetap jalan.
-- Idempoten: aman dijalankan ulang. Tidak mengubah skema aplikasi lain.
-- Jalankan setelah 0001_inti_katalog.sql dan 0002_inti_standar.sql.

do $$
begin
  if to_regclass('inti.harga') is null or to_regprocedure('inti.kirim_katalog(uuid,jsonb)') is null then
    raise exception 'Skema inti belum ada. Jalankan 0001_inti_katalog.sql dan 0002_inti_standar.sql dulu.';
  end if;
end $$;

-- ════════════ Penyesuai status vendor (sementara: rekaman Strata Vendor) ════════════
-- Satu-satunya tempat `inti` membaca status vendor, seperti inti.peran_di untuk keanggotaan.
-- Sama dengan aplikasi Vendor: vendor dianggap aktif kecuali rekamannya ada dan terhapus.
-- Hasil: null = tanpa vendor (vendor_ref kosong) atau akun tidak berhak melihat organisasi itu.
create or replace function inti.vendor_aktif(p_org uuid, p_vendor_ref text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare v_hapus boolean;
begin
  if p_org is null or p_vendor_ref is null or p_vendor_ref = '' then return null; end if;
  if not inti.boleh_akses(p_org) then return null; end if;
  if to_regclass('vendor.rekaman') is null then return true; end if;
  execute 'select dihapus_pada is not null from vendor.rekaman where org_id = $1 and tabel = ''vendor'' and id = $2'
    into v_hapus using p_org, p_vendor_ref;
  return not coalesce(v_hapus, false);
end $$;

revoke all on function inti.vendor_aktif(uuid, text) from public;
grant execute on function inti.vendor_aktif(uuid, text) to authenticated;

-- ════════════ 1. Kirim: kunci generik produk & satuan baku ════════════
create or replace function inti.kirim_katalog(p_org uuid, p_baris jsonb) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  r jsonb; i jsonb; t text; v_id text; v_diubah bigint; v_hapus bigint;
  v_peran text; v_admin boolean; hasil jsonb := '[]'::jsonb; v_kode text; v_terap boolean;
  v_satuan text; v_gen_baru text; v_sat_lama text; v_sat_baru text;
  g inti.generik; p inti.produk; h inti.harga;
begin
  if auth.uid() is null then raise exception 'Belum masuk akun'; end if;
  v_peran := inti.peran_di(p_org);
  if v_peran is null then raise exception 'Bukan anggota organisasi ini'; end if;
  v_admin := v_peran in ('pemilik', 'admin');
  if jsonb_typeof(p_baris) <> 'array' then raise exception 'Format kiriman salah'; end if;
  if jsonb_array_length(p_baris) > 500 then raise exception 'Kiriman terlalu besar (maks. 500 baris)'; end if;

  for r in select * from jsonb_array_elements(p_baris) loop
    t := r->>'tabel'; v_id := r->>'id'; i := r->'isi'; v_kode := null; v_terap := false;
    begin
      if jsonb_typeof(i) is distinct from 'object' then raise exception 'Isi baris kosong'; end if;
      if coalesce(v_id, '') = '' then raise exception 'Id kosong'; end if;
      v_diubah := (r->>'diubah')::bigint;
      if v_diubah is null or v_diubah <= 0 then raise exception 'Waktu ubah tidak sah'; end if;
      v_hapus := nullif(r->>'dihapus_pada', '')::bigint;

      if t = 'generik' then
        select * into g from inti.generik where id = v_id;
        if found then
          if g.org_id is null then raise exception 'Barang standar tidak bisa diubah dari aplikasi'; end if;
          if g.org_id <> p_org then raise exception 'Barang milik organisasi lain'; end if;
          v_kode := g.kode;
          if g.diubah < v_diubah then
            if v_hapus is not null and g.dihapus_pada is null and not v_admin then
              raise exception 'Hanya pemilik atau admin yang bisa menghapus barang';
            end if;
            v_satuan := btrim(coalesce(i->>'satuan', ''));
            -- Isi harga dan produk dicatat dalam satuan baku barang ini (termasuk yang terhapus, bisa dipulihkan).
            if lower(v_satuan) <> lower(g.satuan)
               and (exists (select 1 from inti.harga x where x.generik_id = v_id)
                    or exists (select 1 from inti.produk x where x.generik_id = v_id)) then
              raise exception 'Satuan baku barang tidak bisa diubah (% → %) karena sudah dipakai catatan harga atau produk. Buat barang baru untuk satuan lain.',
                coalesce(nullif(g.satuan, ''), 'kosong'), coalesce(nullif(v_satuan, ''), 'kosong');
            end if;
            update inti.generik set uraian = btrim(i->>'uraian'), satuan = v_satuan,
              catatan = coalesce(i->>'catatan', ''), diubah = v_diubah, dihapus_pada = v_hapus
            where id = v_id;
            v_terap := true;
          end if;
        else
          if v_id ~ '^[TME]\.[0-9]+$' then raise exception 'Id barang baru tidak boleh berbentuk kode'; end if;
          if nullif(i->>'kode_lama', '') is not null
             and exists (select 1 from inti.generik where org_id is null and kode_lama = i->>'kode_lama') then
            raise exception 'Kode lama % milik barang standar', i->>'kode_lama';
          end if;
          v_kode := inti.kode_acak(i->>'golongan');
          insert into inti.generik(id, kode, kode_lama, org_id, uraian, satuan, catatan, dibuat, diubah, dihapus_pada)
          values (v_id, v_kode, nullif(i->>'kode_lama', ''), p_org, btrim(i->>'uraian'), btrim(coalesce(i->>'satuan', '')),
            coalesce(i->>'catatan', ''), coalesce((i->>'dibuat')::bigint, v_diubah), v_diubah, v_hapus);
          v_terap := true;
        end if;

      elsif t = 'produk' then
        select * into p from inti.produk where id = v_id;
        if found then
          if p.org_id <> p_org then raise exception 'Produk milik organisasi lain'; end if;
          v_kode := p.kode;
          if p.diubah < v_diubah then
            if v_hapus is not null and p.dihapus_pada is null and not v_admin then
              raise exception 'Hanya pemilik atau admin yang bisa menghapus produk';
            end if;
            v_gen_baru := i->>'generik_id';
            -- Isi harga produk dicatat dalam satuan baku generiknya: pindah generik hanya bila satuannya sama.
            if v_gen_baru is distinct from p.generik_id
               and exists (select 1 from inti.harga x where x.produk_id = v_id) then
              select satuan into v_sat_lama from inti.generik where id = p.generik_id;
              select satuan into v_sat_baru from inti.generik where id = v_gen_baru;
              if v_sat_baru is not null
                 and (coalesce(v_sat_lama, '') = '' or lower(btrim(v_sat_lama)) <> lower(btrim(v_sat_baru))) then
                raise exception 'Barang generik produk tidak bisa diganti karena produk sudah punya catatan harga dan satuan bakunya berbeda (% → %).',
                  coalesce(nullif(v_sat_lama, ''), 'kosong'), coalesce(nullif(v_sat_baru, ''), 'kosong');
              end if;
            end if;
            update inti.produk set generik_id = v_gen_baru, merek = btrim(i->>'merek'), tipe = coalesce(i->>'tipe', ''),
              spesifikasi = coalesce(i->>'spesifikasi', ''), satuan = btrim(i->>'satuan'),
              isi_baku = nullif(i->>'isi_baku', '')::numeric, catatan = coalesce(i->>'catatan', ''),
              diubah = v_diubah, dihapus_pada = v_hapus
            where id = v_id returning kode into v_kode;
            v_terap := true;
          end if;
        else
          insert into inti.produk(id, org_id, generik_id, merek, tipe, spesifikasi, satuan, isi_baku, catatan, dibuat, diubah, dihapus_pada)
          values (v_id, p_org, i->>'generik_id', btrim(i->>'merek'), coalesce(i->>'tipe', ''), coalesce(i->>'spesifikasi', ''),
            btrim(i->>'satuan'), nullif(i->>'isi_baku', '')::numeric, coalesce(i->>'catatan', ''),
            coalesce((i->>'dibuat')::bigint, v_diubah), v_diubah, v_hapus)
          returning kode into v_kode;
          v_terap := true;
        end if;

      elsif t = 'harga' then
        select * into h from inti.harga where id = v_id;
        if found then
          if h.org_id <> p_org then raise exception 'Catatan harga milik organisasi lain'; end if;
          if h.diubah < v_diubah then
            if v_hapus is not null and h.dihapus_pada is null and not v_admin
               and h.dibuat_oleh is distinct from auth.uid() then
              raise exception 'Catatan harga orang lain hanya bisa dihapus pemilik atau admin';
            end if;
            update inti.harga set generik_id = nullif(i->>'generik_id', ''), produk_id = nullif(i->>'produk_id', ''),
              vendor_ref = nullif(i->>'vendor_ref', ''), vendor_label = coalesce(i->>'vendor_label', ''),
              kode_kab = i->>'kode_kab', tanggal = (i->>'tanggal')::date, harga = (i->>'harga')::numeric,
              satuan_jual = btrim(i->>'satuan_jual'), isi = nullif(i->>'isi', '')::numeric,
              sumber = i->>'sumber', termasuk_antar = (i->>'termasuk_antar')::boolean, catatan = coalesce(i->>'catatan', ''),
              diubah = v_diubah, dihapus_pada = v_hapus
            where id = v_id;
            v_terap := true;
          end if;
        else
          insert into inti.harga(id, org_id, generik_id, produk_id, vendor_ref, vendor_label, kode_kab, tanggal, harga,
            satuan_jual, isi, sumber, termasuk_antar, catatan, dibuat_oleh, dibuat, diubah, dihapus_pada)
          values (v_id, p_org, nullif(i->>'generik_id', ''), nullif(i->>'produk_id', ''), nullif(i->>'vendor_ref', ''),
            coalesce(i->>'vendor_label', ''), i->>'kode_kab', (i->>'tanggal')::date, (i->>'harga')::numeric,
            btrim(i->>'satuan_jual'), nullif(i->>'isi', '')::numeric, i->>'sumber', (i->>'termasuk_antar')::boolean,
            coalesce(i->>'catatan', ''), auth.uid(), coalesce((i->>'dibuat')::bigint, v_diubah), v_diubah, v_hapus);
          v_terap := true;
        end if;

      else
        raise exception 'Jenis data tidak dikenal: %', coalesce(t, '(kosong)');
      end if;

      hasil := hasil || jsonb_strip_nulls(jsonb_build_object('tabel', t, 'id', v_id, 'ok', true, 'diterapkan', v_terap, 'kode', v_kode));
    exception when others then
      hasil := hasil || jsonb_build_object('tabel', t, 'id', v_id, 'ok', false, 'pesan', sqlerrm);
    end;
  end loop;
  return hasil;
end $$;

-- ════════════ 2. Kontrak baca versi 2 ════════════
create or replace function inti.siap() returns int language sql immutable as $$ select 2 $$;

-- Kolom baru hanya ditambah di akhir (create or replace view tidak boleh mengubah urutan kolom lama).
create or replace view inti.catatan_harga with (security_invoker = true) as
  select h.id, g.kode as kode_generik, g.kode_lama as kode_generik_lama, p.kode as kode_produk, p.merek,
    h.kode_kab, h.tanggal, h.harga, h.satuan_jual, h.isi,
    case when h.isi is null then null else h.harga / h.isi end as harga_per_satuan_baku,
    g.satuan as satuan_baku, h.sumber, h.vendor_ref, h.vendor_label, h.termasuk_antar,
    ((now() at time zone 'Asia/Jakarta')::date - h.tanggal) as umur_hari,
    h.org_id, h.diubah,
    inti.vendor_aktif(h.org_id, h.vendor_ref) as vendor_aktif
  from inti.harga h
  left join inti.produk p on p.id = h.produk_id
  join inti.generik g on g.id = coalesce(h.generik_id, p.generik_id)
  where h.dihapus_pada is null and g.dihapus_pada is null and (p.id is null or p.dihapus_pada is null);

-- Bentuk hasil berubah (kolom vendor_ref, acuan_hsd, acuan_tanggal), jadi fungsi lama dibuang dulu.
drop function if exists inti.harga_terkini(text, text[]);

-- Per kode generik: harga vendor terbaru per satuan baku (harga produk ikut generiknya; hanya sumber selain hsd,
-- dengan vendor yang masih aktif) + acuan HSD terbaru di kolom terpisah. Barang yang hanya punya acuan HSD
-- tetap muncul dengan kolom harga vendor kosong. p_kode_kab kosong = semua wilayah; p_kode kode baru atau lama.
create function inti.harga_terkini(p_kode_kab text, p_kode text[] default null)
returns table (kode_generik text, kode_generik_lama text, harga_per_satuan_baku numeric, satuan_baku text,
  tanggal date, sumber text, kode_kab text, catatan_id text, vendor_ref text, vendor_label text, jumlah_12_bulan int,
  acuan_hsd numeric, acuan_tanggal date)
language sql stable security invoker set search_path = '' as $$
  with c as (
    select * from inti.catatan_harga
    where harga_per_satuan_baku is not null
      and (p_kode_kab is null or kode_kab = p_kode_kab)
      and (p_kode is null or kode_generik = any(p_kode) or kode_generik_lama = any(p_kode))
  ),
  v as (select * from c where sumber <> 'hsd' and vendor_ref is not null and vendor_aktif),
  t as (
    select distinct on (v.kode_generik) v.* from v
    order by v.kode_generik, v.tanggal desc, v.diubah desc, v.id
  ),
  n as (select v.kode_generik, count(*) filter (where v.umur_hari <= 365)::int as jumlah from v group by v.kode_generik),
  a as (
    select distinct on (c.kode_generik) c.kode_generik, c.kode_generik_lama, c.satuan_baku, c.harga_per_satuan_baku, c.tanggal
    from c where c.sumber = 'hsd'
    order by c.kode_generik, c.tanggal desc, c.diubah desc, c.id
  )
  select coalesce(t.kode_generik, a.kode_generik), coalesce(t.kode_generik_lama, a.kode_generik_lama),
    t.harga_per_satuan_baku, coalesce(t.satuan_baku, a.satuan_baku), t.tanggal, t.sumber, t.kode_kab, t.id,
    t.vendor_ref, t.vendor_label, coalesce(n.jumlah, 0), a.harga_per_satuan_baku, a.tanggal
  from t
  full join a on a.kode_generik = t.kode_generik
  left join n on n.kode_generik = coalesce(t.kode_generik, a.kode_generik)
  order by 1
$$;

-- Sebaran harga vendor per satuan baku dalam p_hari terakhir (tanpa HSD dan tanpa vendor terhapus).
create or replace function inti.sebaran_harga(p_kode text[], p_kode_kab text default null, p_hari int default 365)
returns table (kode_generik text, kode_generik_lama text, jumlah int, terendah numeric, median numeric,
  tertinggi numeric, terbaru numeric)
language sql stable security invoker set search_path = '' as $$
  with c as (
    select * from inti.catatan_harga
    where harga_per_satuan_baku is not null and umur_hari <= coalesce(p_hari, 365)
      and sumber <> 'hsd' and vendor_ref is not null and vendor_aktif
      and (p_kode_kab is null or kode_kab = p_kode_kab)
      and (p_kode is null or kode_generik = any(p_kode) or kode_generik_lama = any(p_kode))
  )
  select c.kode_generik, min(c.kode_generik_lama), count(*)::int, min(c.harga_per_satuan_baku),
    (percentile_cont(0.5) within group (order by c.harga_per_satuan_baku))::numeric,
    max(c.harga_per_satuan_baku),
    (array_agg(c.harga_per_satuan_baku order by c.tanggal desc, c.diubah desc, c.id))[1]
  from c group by c.kode_generik
$$;

revoke all on function inti.harga_terkini(text, text[]), inti.sebaran_harga(text[], text, int) from public;
grant execute on function inti.harga_terkini(text, text[]), inti.sebaran_harga(text[], text, int), inti.siap() to authenticated;
grant select on inti.catatan_harga to authenticated;

-- ════════════ 3. Tarik dengan kursor gabungan ════════════
-- Fungsi 3 parameter lama dibuang agar tidak ada dua fungsi bernama sama (pemanggilan jadi ambigu).
-- Pemanggilan lama (p_org, p_sejak, p_batas) tetap jalan lewat nilai bawaan dan tetap memakai server_waktu > p_sejak.
-- Kursor gabungan: kirim server_waktu, tabel, dan id baris terakhir halaman sebelumnya; yang dikembalikan
-- hanya baris sesudahnya menurut urutan (server_waktu, tabel, id), jadi baris berwaktu sama tidak terlewat.
drop function if exists inti.tarik_katalog(uuid, timestamptz, int);

create or replace function inti.tarik_katalog(p_org uuid, p_sejak timestamptz default null, p_batas int default 1000,
  p_sejak_tabel text default null, p_sejak_id text default null)
returns table (tabel text, id text, isi jsonb, diubah bigint, dihapus_pada bigint, server_waktu timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare v_gabung boolean;
begin
  if not inti.boleh_akses(p_org) then raise exception 'Bukan anggota organisasi ini'; end if;
  if (p_sejak_tabel is null) <> (p_sejak_id is null) or (p_sejak_tabel is not null and p_sejak is null) then
    raise exception 'Kursor tarik tidak lengkap: kirim waktu, tabel, dan id baris terakhir bersama-sama';
  end if;
  v_gabung := p_sejak_id is not null;
  return query
  select x.tabel, x.id, x.isi, x.diubah, x.dihapus_pada, x.server_waktu from (
    select 'generik'::text as tabel, g.id, to_jsonb(g) - 'server_waktu' - 'diubah_oleh' as isi, g.diubah, g.dihapus_pada, g.server_waktu
      from inti.generik g where (g.org_id is null or g.org_id = p_org) and (p_sejak is null or g.server_waktu >= p_sejak)
    union all
    select 'produk', p.id, to_jsonb(p) - 'server_waktu' - 'diubah_oleh', p.diubah, p.dihapus_pada, p.server_waktu
      from inti.produk p where p.org_id = p_org and (p_sejak is null or p.server_waktu >= p_sejak)
    union all
    select 'harga', h.id, to_jsonb(h) - 'server_waktu' - 'diubah_oleh', h.diubah, h.dihapus_pada, h.server_waktu
      from inti.harga h where h.org_id = p_org and (p_sejak is null or h.server_waktu >= p_sejak)
  ) x
  where p_sejak is null
     or x.server_waktu > p_sejak
     or (v_gabung and x.server_waktu = p_sejak
         and (x.tabel collate "C", x.id collate "C") > (p_sejak_tabel collate "C", p_sejak_id collate "C"))
  order by x.server_waktu, x.tabel collate "C", x.id collate "C"
  limit greatest(1, least(coalesce(p_batas, 1000), 5000));
end $$;

revoke all on function inti.tarik_katalog(uuid, timestamptz, int, text, text) from public;
grant execute on function inti.tarik_katalog(uuid, timestamptz, int, text, text) to authenticated;

-- Muat ulang daftar fungsi Data API (PostgREST) agar bentuk fungsi baru langsung terpakai.
notify pgrst, 'reload schema';
