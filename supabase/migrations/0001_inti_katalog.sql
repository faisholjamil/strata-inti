-- Strata Inti 0001: skema bersama `inti` — katalog barang 3 lapis (generik, produk bermerek, catatan harga).
-- Idempoten: aman dijalankan ulang. Tidak mengubah skema aplikasi lain (vendor, estim, Strata Ledger).
-- Satu-satunya rujukan ke skema lain: fungsi penyesuai organisasi membaca vendor.anggota (bila ada).
-- Jalankan di Supabase → SQL Editor → New query → tempel seluruh isi → Run. Lalu jalankan 0002_inti_standar.sql.

create schema if not exists inti;

-- ════════════ Penyesuai organisasi (sementara: keanggotaan Strata Vendor) ════════════
-- Saat akun & organisasi bersama Strata dibuat, HANYA isi dua fungsi ini yang diganti.

create or replace function inti.peran_di(p_org uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare v text;
begin
  if p_org is null or auth.uid() is null or to_regclass('vendor.anggota') is null then return null; end if;
  execute 'select peran from vendor.anggota where org_id = $1 and user_id = $2' into v using p_org, auth.uid();
  return v;
end $$;

create or replace function inti.boleh_akses(p_org uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select inti.peran_di(p_org) is not null
$$;

-- ════════════ Tabel ════════════

-- Semua kode yang pernah dipakai (tidak pernah dihapus), agar kode tidak pernah dipakai ulang.
create table if not exists inti.kode_terpakai (
  kode text primary key,
  waktu timestamptz not null default now()
);

create table if not exists inti.generik (
  id text primary key check (char_length(id) between 1 and 80),
  kode text not null unique check (kode ~ '^[TME]\.[1-9][0-9]{4}$'),
  kode_lama text check (kode_lama is null or char_length(kode_lama) between 1 and 40),
  golongan text generated always as (
    case left(kode, 1) when 'T' then 'tenaga' when 'M' then 'bahan' else 'alat' end) stored,
  org_id uuid,
  uraian text not null check (char_length(btrim(uraian)) between 1 and 300),
  satuan text not null default '' check (char_length(satuan) <= 30),
  catatan text not null default '' check (char_length(catatan) <= 2000),
  dibuat bigint not null check (dibuat > 0),
  diubah bigint not null check (diubah > 0),
  dihapus_pada bigint,
  server_waktu timestamptz not null default clock_timestamp(),
  diubah_oleh uuid
);
create unique index if not exists generik_kode_lama_standar on inti.generik(kode_lama) where org_id is null and kode_lama is not null;
create unique index if not exists generik_kode_lama_org on inti.generik(org_id, kode_lama) where org_id is not null and kode_lama is not null;
create index if not exists generik_tarik_idx on inti.generik(org_id, server_waktu);

create sequence if not exists inti.urut_produk;

create table if not exists inti.produk (
  id text primary key check (char_length(id) between 1 and 80),
  kode text not null unique check (kode ~ '^P-[0-9]{6,}$'),
  org_id uuid not null,
  generik_id text not null references inti.generik(id),
  merek text not null check (char_length(btrim(merek)) between 1 and 120),
  tipe text not null default '' check (char_length(tipe) <= 120),
  spesifikasi text not null default '' check (char_length(spesifikasi) <= 300),
  satuan text not null check (char_length(btrim(satuan)) between 1 and 30),
  isi_baku numeric(18,6) check (isi_baku is null or isi_baku > 0),
  catatan text not null default '' check (char_length(catatan) <= 2000),
  dibuat bigint not null check (dibuat > 0),
  diubah bigint not null check (diubah > 0),
  dihapus_pada bigint,
  server_waktu timestamptz not null default clock_timestamp(),
  diubah_oleh uuid
);
create index if not exists produk_tarik_idx on inti.produk(org_id, server_waktu);
create index if not exists produk_generik_idx on inti.produk(generik_id);

create table if not exists inti.harga (
  id text primary key check (char_length(id) between 1 and 80),
  org_id uuid not null,
  generik_id text references inti.generik(id),
  produk_id text references inti.produk(id),
  vendor_ref text check (vendor_ref is null or char_length(vendor_ref) between 1 and 80),
  vendor_label text not null default '' check (char_length(vendor_label) <= 200),
  kode_kab text not null check (kode_kab ~ '^[0-9]{2}\.[0-9]{2}$'),
  tanggal date not null,
  harga numeric(18,2) not null check (harga > 0 and harga < 1e15),
  satuan_jual text not null check (char_length(btrim(satuan_jual)) between 1 and 30),
  isi numeric(18,6) check (isi is null or isi > 0),
  sumber text not null check (sumber in ('survei', 'penawaran', 'nota', 'telepon', 'hsd', 'lainnya')),
  termasuk_antar boolean,
  catatan text not null default '' check (char_length(catatan) <= 2000),
  dibuat_oleh uuid,
  dibuat bigint not null check (dibuat > 0),
  diubah bigint not null check (diubah > 0),
  dihapus_pada bigint,
  server_waktu timestamptz not null default clock_timestamp(),
  diubah_oleh uuid,
  constraint harga_satu_barang check ((generik_id is null) <> (produk_id is null))
);
create index if not exists harga_tarik_idx on inti.harga(org_id, server_waktu);
create index if not exists harga_generik_idx on inti.harga(generik_id, kode_kab, tanggal desc);
create index if not exists harga_produk_idx on inti.harga(produk_id, tanggal desc);

create table if not exists inti.log_audit (
  id bigserial primary key,
  org_id uuid not null,
  tabel text not null,
  rek_id text not null,
  aksi text not null,
  sebelum jsonb,
  sesudah jsonb,
  oleh uuid,
  waktu timestamptz not null default now()
);
create index if not exists inti_log_org_idx on inti.log_audit(org_id, waktu desc);

-- ════════════ Kode ════════════

-- Kode acak: huruf golongan + 5 angka (10000–99999), dicek terhadap semua kode yang pernah dipakai.
-- p_min/p_maks hanya untuk tes.
create or replace function inti.kode_acak(p_golongan text, p_min int default 10000, p_maks int default 99999) returns text
language plpgsql volatile security definer set search_path = '' as $$
declare v text; n int := 0;
begin
  if p_golongan is null or p_golongan not in ('T', 'M', 'E') then
    raise exception 'Golongan barang wajib T (tenaga), M (bahan), atau E (alat)';
  end if;
  loop
    n := n + 1;
    v := p_golongan || '.' || (p_min + floor(random() * (p_maks - p_min + 1)))::int::text;
    if not exists (select 1 from inti.kode_terpakai where kode = v) then return v; end if;
    if n > 2000 then
      -- Ruang hampir penuh: cari yang masih kosong secara berurutan dari titik acak.
      select g.k into v from (
        select p_golongan || '.' || x::text as k from generate_series(p_min, p_maks) x
      ) g where not exists (select 1 from inti.kode_terpakai t where t.kode = g.k) limit 1;
      if v is null then raise exception 'Kode golongan % sudah habis', p_golongan; end if;
      return v;
    end if;
  end loop;
end $$;

-- ════════════ Pemicu ════════════

create or replace function inti.cap_server() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.server_waktu := clock_timestamp();
  new.diubah_oleh := auth.uid();
  return new;
end $$;

-- Kode, kode lama, organisasi, dan pembuat dikunci setelah baris masuk.
-- Pemindahan organisasi hanya lewat inti.peta_org (menyalakan inti.boleh_pindah_org).
create or replace function inti.kunci_kolom() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.dibuat := old.dibuat;
  if coalesce(current_setting('inti.boleh_pindah_org', true), '') <> 'ya' then new.org_id := old.org_id; end if;
  if tg_table_name in ('generik', 'produk') then new.kode := old.kode; end if;
  if tg_table_name = 'generik' then new.kode_lama := old.kode_lama; end if;
  if tg_table_name = 'harga' then new.dibuat_oleh := old.dibuat_oleh; end if;
  return new;
end $$;

create or replace function inti.catat_kode() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into inti.kode_terpakai(kode) values (new.kode) on conflict do nothing;
  return new;
end $$;

create or replace function inti.kode_produk() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.kode is null or new.kode = '' then
    new.kode := 'P-' || lpad(nextval('inti.urut_produk')::text, 6, '0');
  end if;
  return new;
end $$;

-- Barang/produk yang dirujuk harus standar atau milik organisasi yang sama.
create or replace function inti.cek_org() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_org uuid; v_ada boolean; v_generik text; v_produk text;
begin
  -- Kolom dibaca lewat jsonb: plpgsql tidak menjamin urutan evaluasi kondisi, dan produk tidak punya produk_id.
  v_generik := to_jsonb(new)->>'generik_id';
  v_produk := to_jsonb(new)->>'produk_id';
  if v_generik is not null then
    select true, org_id into v_ada, v_org from inti.generik where id = v_generik;
    if v_ada is null then raise exception 'Barang generik % tidak ditemukan', v_generik; end if;
    if v_org is not null and v_org <> new.org_id then raise exception 'Barang generik milik organisasi lain'; end if;
  end if;
  if v_produk is not null then
    select true, org_id into v_ada, v_org from inti.produk where id = v_produk;
    if v_ada is null then raise exception 'Produk % tidak ditemukan', v_produk; end if;
    if v_org <> new.org_id then raise exception 'Produk milik organisasi lain'; end if;
  end if;
  return new;
end $$;

create or replace function inti.catat_audit() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- Barang standar hanya berubah lewat migrasi (riwayatnya di git), tidak dicatat di sini.
  if new.org_id is null then return new; end if;
  insert into inti.log_audit(org_id, tabel, rek_id, aksi, sebelum, sesudah, oleh)
  values (new.org_id, tg_table_name, new.id,
    case when tg_op = 'INSERT' then 'tambah'
         when new.dihapus_pada is not null and old.dihapus_pada is null then 'hapus'
         when new.dihapus_pada is null and old.dihapus_pada is not null then 'pulihkan'
         else 'ubah' end,
    case when tg_op = 'UPDATE' then to_jsonb(old) - 'server_waktu' - 'diubah_oleh' else null end,
    to_jsonb(new) - 'server_waktu' - 'diubah_oleh', auth.uid());
  return new;
end $$;

do $$
declare t text;
begin
  foreach t in array array['generik', 'produk', 'harga'] loop
    execute format('drop trigger if exists %1$s_cap on inti.%1$s', t);
    execute format('create trigger %1$s_cap before insert or update on inti.%1$s for each row execute function inti.cap_server()', t);
    execute format('drop trigger if exists %1$s_kunci on inti.%1$s', t);
    execute format('create trigger %1$s_kunci before update on inti.%1$s for each row execute function inti.kunci_kolom()', t);
    execute format('drop trigger if exists %1$s_audit on inti.%1$s', t);
    execute format('create trigger %1$s_audit after insert or update on inti.%1$s for each row execute function inti.catat_audit()', t);
  end loop;
end $$;

drop trigger if exists generik_kode on inti.generik;
create trigger generik_kode after insert on inti.generik for each row execute function inti.catat_kode();
drop trigger if exists produk_kode on inti.produk;
create trigger produk_kode before insert on inti.produk for each row execute function inti.kode_produk();
drop trigger if exists produk_org on inti.produk;
create trigger produk_org before insert or update on inti.produk for each row execute function inti.cek_org();
drop trigger if exists harga_org on inti.harga;
create trigger harga_org before insert or update on inti.harga for each row execute function inti.cek_org();

-- ════════════ Kirim (satu-satunya jalan menulis dari aplikasi) ════════════
-- p_baris: [{tabel: 'generik'|'produk'|'harga', id, isi: {...}, diubah, dihapus_pada}]
-- Setiap baris diproses sendiri; satu gagal tidak menggagalkan yang lain.
-- Baris yang lebih lama (diubah ≤ yang di server) diabaikan tanpa galat.
-- Hasil per baris: {tabel, id, ok, diterapkan, kode?, pesan?}.
create or replace function inti.kirim_katalog(p_org uuid, p_baris jsonb) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  r jsonb; i jsonb; t text; v_id text; v_diubah bigint; v_hapus bigint;
  v_peran text; v_admin boolean; hasil jsonb := '[]'::jsonb; v_kode text; v_terap boolean;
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
            update inti.generik set uraian = btrim(i->>'uraian'), satuan = btrim(coalesce(i->>'satuan', '')),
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
            update inti.produk set generik_id = i->>'generik_id', merek = btrim(i->>'merek'), tipe = coalesce(i->>'tipe', ''),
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

-- ════════════ Tarik (untuk sinkron aplikasi) ════════════
-- Mengembalikan perubahan sejak p_sejak: barang standar + data milik organisasi, urut server_waktu.
-- Bentuk 5 parameter dari 0003 dibuang dulu agar 0001 tetap bisa diulang (jalankan ulang 0003 sesudahnya).
drop function if exists inti.tarik_katalog(uuid, timestamptz, int, text, text);
create or replace function inti.tarik_katalog(p_org uuid, p_sejak timestamptz default null, p_batas int default 1000)
returns table (tabel text, id text, isi jsonb, diubah bigint, dihapus_pada bigint, server_waktu timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not inti.boleh_akses(p_org) then raise exception 'Bukan anggota organisasi ini'; end if;
  return query
  select x.tabel, x.id, x.isi, x.diubah, x.dihapus_pada, x.server_waktu from (
    select 'generik'::text as tabel, g.id, to_jsonb(g) - 'server_waktu' - 'diubah_oleh' as isi, g.diubah, g.dihapus_pada, g.server_waktu
      from inti.generik g where (g.org_id is null or g.org_id = p_org) and (p_sejak is null or g.server_waktu > p_sejak)
    union all
    select 'produk', p.id, to_jsonb(p) - 'server_waktu' - 'diubah_oleh', p.diubah, p.dihapus_pada, p.server_waktu
      from inti.produk p where p.org_id = p_org and (p_sejak is null or p.server_waktu > p_sejak)
    union all
    select 'harga', h.id, to_jsonb(h) - 'server_waktu' - 'diubah_oleh', h.diubah, h.dihapus_pada, h.server_waktu
      from inti.harga h where h.org_id = p_org and (p_sejak is null or h.server_waktu > p_sejak)
  ) x
  order by x.server_waktu, x.tabel, x.id
  limit greatest(1, least(coalesce(p_batas, 1000), 5000));
end $$;

-- ════════════ Pindah organisasi (untuk akun & organisasi bersama kelak) ════════════
-- Hanya bisa dijalankan dari SQL Editor (bukan dari aplikasi).
create or replace function inti.peta_org(p_lama uuid, p_baru uuid) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare a int; b int; c int; d int;
begin
  if p_lama is null or p_baru is null or p_lama = p_baru then raise exception 'Organisasi lama dan baru wajib diisi dan berbeda'; end if;
  perform set_config('inti.boleh_pindah_org', 'ya', true);
  update inti.generik set org_id = p_baru where org_id = p_lama; get diagnostics a = row_count;
  update inti.produk set org_id = p_baru where org_id = p_lama; get diagnostics b = row_count;
  update inti.harga set org_id = p_baru where org_id = p_lama; get diagnostics c = row_count;
  update inti.log_audit set org_id = p_baru where org_id = p_lama; get diagnostics d = row_count;
  perform set_config('inti.boleh_pindah_org', '', true);
  return jsonb_build_object('generik', a, 'produk', b, 'harga', c, 'log', d);
end $$;

-- ════════════ Kontrak baca untuk aplikasi lain (versi 1) ════════════
-- Perubahan yang merusak = nama baru; nama lama dipertahankan sampai semua aplikasi pindah.

create or replace function inti.siap() returns int language sql immutable as $$ select 1 $$;

create or replace view inti.katalog_generik with (security_invoker = true) as
  select g.kode, g.kode_lama, g.golongan, g.uraian, g.satuan, (g.org_id is null) as standar, g.org_id
  from inti.generik g where g.dihapus_pada is null;

create or replace view inti.katalog_produk with (security_invoker = true) as
  select p.kode as kode_produk, g.kode as kode_generik, g.kode_lama as kode_generik_lama, p.merek, p.tipe,
    p.spesifikasi, p.satuan, p.isi_baku, p.org_id
  from inti.produk p join inti.generik g on g.id = p.generik_id
  where p.dihapus_pada is null and g.dihapus_pada is null;

-- View dan fungsi kontrak versi 2 (0003) dibuang dulu agar 0001 tetap bisa diulang (jalankan ulang 0003 sesudahnya).
drop view if exists inti.catatan_harga;
drop function if exists inti.harga_terkini(text, text[]);
create or replace view inti.catatan_harga with (security_invoker = true) as
  select h.id, g.kode as kode_generik, g.kode_lama as kode_generik_lama, p.kode as kode_produk, p.merek,
    h.kode_kab, h.tanggal, h.harga, h.satuan_jual, h.isi,
    case when h.isi is null then null else h.harga / h.isi end as harga_per_satuan_baku,
    g.satuan as satuan_baku, h.sumber, h.vendor_ref, h.vendor_label, h.termasuk_antar,
    ((now() at time zone 'Asia/Jakarta')::date - h.tanggal) as umur_hari,
    h.org_id, h.diubah
  from inti.harga h
  left join inti.produk p on p.id = h.produk_id
  join inti.generik g on g.id = coalesce(h.generik_id, p.generik_id)
  where h.dihapus_pada is null and g.dihapus_pada is null and (p.id is null or p.dihapus_pada is null);

-- Harga per satuan baku terbaru per barang generik (harga produk ikut dihitung ke generiknya).
-- p_kode_kab kosong = semua wilayah. p_kode berisi kode baru atau kode lama; kosong = semua barang.
create or replace function inti.harga_terkini(p_kode_kab text, p_kode text[] default null)
returns table (kode_generik text, kode_generik_lama text, harga_per_satuan_baku numeric, satuan_baku text,
  tanggal date, sumber text, kode_kab text, catatan_id text, vendor_label text, jumlah_12_bulan int)
language sql stable security invoker set search_path = '' as $$
  with c as (
    select * from inti.catatan_harga
    where harga_per_satuan_baku is not null
      and (p_kode_kab is null or kode_kab = p_kode_kab)
      and (p_kode is null or kode_generik = any(p_kode) or kode_generik_lama = any(p_kode))
  )
  select distinct on (c.kode_generik) c.kode_generik, c.kode_generik_lama, c.harga_per_satuan_baku, c.satuan_baku,
    c.tanggal, c.sumber, c.kode_kab, c.id, c.vendor_label,
    (select count(*)::int from c c2 where c2.kode_generik = c.kode_generik and c2.umur_hari <= 365)
  from c
  order by c.kode_generik, c.tanggal desc, c.diubah desc, c.id
$$;

-- Sebaran harga per satuan baku per barang generik dalam p_hari terakhir (pemeriksaan kewajaran).
create or replace function inti.sebaran_harga(p_kode text[], p_kode_kab text default null, p_hari int default 365)
returns table (kode_generik text, kode_generik_lama text, jumlah int, terendah numeric, median numeric,
  tertinggi numeric, terbaru numeric)
language sql stable security invoker set search_path = '' as $$
  with c as (
    select * from inti.catatan_harga
    where harga_per_satuan_baku is not null and umur_hari <= coalesce(p_hari, 365)
      and (p_kode_kab is null or kode_kab = p_kode_kab)
      and (p_kode is null or kode_generik = any(p_kode) or kode_generik_lama = any(p_kode))
  )
  select c.kode_generik, min(c.kode_generik_lama), count(*)::int, min(c.harga_per_satuan_baku),
    (percentile_cont(0.5) within group (order by c.harga_per_satuan_baku))::numeric,
    max(c.harga_per_satuan_baku),
    (array_agg(c.harga_per_satuan_baku order by c.tanggal desc, c.diubah desc, c.id))[1]
  from c group by c.kode_generik
$$;

-- ════════════ Hak akses & RLS ════════════
alter table inti.generik enable row level security;
alter table inti.produk enable row level security;
alter table inti.harga enable row level security;
alter table inti.log_audit enable row level security;
alter table inti.kode_terpakai enable row level security;

drop policy if exists generik_baca on inti.generik;
create policy generik_baca on inti.generik for select to authenticated using (org_id is null or inti.boleh_akses(org_id));
drop policy if exists produk_baca on inti.produk;
create policy produk_baca on inti.produk for select to authenticated using (inti.boleh_akses(org_id));
drop policy if exists harga_baca on inti.harga;
create policy harga_baca on inti.harga for select to authenticated using (inti.boleh_akses(org_id));
drop policy if exists log_baca on inti.log_audit;
create policy log_baca on inti.log_audit for select to authenticated using (inti.boleh_akses(org_id));

-- Tidak ada hak tulis langsung: semua tulis lewat inti.kirim_katalog.
grant usage on schema inti to authenticated;
revoke insert, update, delete on inti.generik, inti.produk, inti.harga, inti.log_audit, inti.kode_terpakai from authenticated, anon;
grant select on inti.generik, inti.produk, inti.harga, inti.log_audit to authenticated;
grant select on inti.katalog_generik, inti.katalog_produk, inti.catatan_harga to authenticated;

revoke all on function inti.kirim_katalog(uuid, jsonb), inti.tarik_katalog(uuid, timestamptz, int),
  inti.peta_org(uuid, uuid), inti.kode_acak(text, int, int), inti.peran_di(uuid), inti.boleh_akses(uuid),
  inti.harga_terkini(text, text[]), inti.sebaran_harga(text[], text, int) from public;
grant execute on function inti.kirim_katalog(uuid, jsonb), inti.tarik_katalog(uuid, timestamptz, int),
  inti.peran_di(uuid), inti.boleh_akses(uuid), inti.siap(),
  inti.harga_terkini(text, text[]), inti.sebaran_harga(text[], text, int) to authenticated;

-- ════════════ Realtime ════════════
do $$
declare t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['generik', 'produk', 'harga'] loop
      if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'inti' and tablename = t) then
        execute format('alter publication supabase_realtime add table inti.%I', t);
      end if;
    end loop;
  end if;
end $$;
