-- Strata Inti 0004: Strata Vendor dilebur ke Strata Estim (paket 1, disetujui 24/12/2026).
-- 1) Catatan harga, produk, dan barang organisasi pindah pemilik ke organisasi Strata Estim (isi dan id tetap).
-- 2) Keanggotaan dibaca dari `estim.anggota`, bukan lagi `vendor.anggota`, dan diperketat: hanya pemilik, admin, atau staf yang
--    di salah satu proyek berperan manajer, estimator, pengadaan, atau keuangan. Pengawas, pelaksana, klien, dan konsultan
--    tidak bisa membaca harga vendor.
-- 3) Status vendor dibaca dari direktori vendor Estim (`estim.rekaman`, tabel `pemasok`).
-- Urutan: strata-vendor 0010 → strata-estim 0014 → 0004 ini. Bila keduanya belum selesai, TIDAK ada yang diubah.
-- Bila 0001 atau 0003 diulang, berkas ini wajib diulang sesudahnya. Idempoten. Hasil yang benar: `BERES …`.
-- Pembatalan: supabase/pembatalan/0004_batal_akses_dari_estim.sql.
do $do$
declare
  o record;
  v_tujuan uuid[];
  v_pasangan jsonb := '[]'::jsonb;
  v_kurang int;
  v_harga int := 0;
  h jsonb;
begin
  if to_regclass('estim.anggota') is null or to_regclass('estim.rekaman') is null
     or to_regprocedure('estim.staf_harga(uuid)') is null then
    perform set_config('inti.hasil_0004', 'BELUM: skema estim belum lengkap, tidak ada yang diubah', false);
    return;
  end if;

  -- Pasangan organisasi: pemiliknya sama, tepat satu. Hanya data yang belum menunjuk organisasi Estim.
  for o in
    select x.org_id from (
      select org_id from inti.harga union select org_id from inti.produk union select org_id from inti.generik
    ) x where x.org_id is not null and not exists (select 1 from estim.organisasi e where e.id = x.org_id)
  loop
    if to_regclass('vendor.anggota') is not null then
      select array_agg(distinct e.org_id) into v_tujuan
      from vendor.anggota a join estim.anggota e on e.user_id = a.user_id and e.peran = 'pemilik'
      where a.org_id = o.org_id and a.peran = 'pemilik';
    end if;
    if coalesce(array_length(v_tujuan, 1), 0) <> 1 then
      perform set_config('inti.hasil_0004', 'BELUM: organisasi ' || left(o.org_id::text, 8) || ' tidak punya pasangan di Estim, tidak ada yang diubah', false);
      return;
    end if;
    select count(*) into v_kurang from vendor.rekaman v
    where v.org_id = o.org_id and v.tabel = 'vendor' and not exists (
      select 1 from estim.rekaman r where r.org_id = v_tujuan[1] and r.tabel = 'pemasok' and r.id = v.id);
    if v_kurang > 0 then
      perform set_config('inti.hasil_0004', 'BELUM: ' || v_kurang || ' vendor belum ada di Estim. Jalankan dulu strata-estim 0014, lalu ulangi berkas ini', false);
      return;
    end if;
    v_pasangan := v_pasangan || jsonb_build_object('lama', o.org_id, 'baru', v_tujuan[1]);
  end loop;

  for h in select * from jsonb_array_elements(v_pasangan) loop
    v_harga := v_harga + (inti.peta_org((h->>'lama')::uuid, (h->>'baru')::uuid)->>'harga')::int;
  end loop;

  execute $f$
    create or replace function inti.peran_di(p_org uuid) returns text
    language plpgsql stable security definer set search_path = '' as $$
    declare v text; b boolean;
    begin
      if p_org is null or auth.uid() is null then return null; end if;
      execute 'select peran from estim.anggota where org_id = $1 and user_id = $2' into v using p_org, auth.uid();
      if v in ('pemilik', 'admin') then return v; end if;
      if v is distinct from 'anggota' then return null; end if;
      execute 'select estim.staf_harga($1)' into b using p_org;
      return case when b then v end;
    end $$
  $f$;
  execute $f$
    create or replace function inti.vendor_aktif(p_org uuid, p_vendor_ref text) returns boolean
    language plpgsql stable security definer set search_path = '' as $$
    declare v_hapus boolean;
    begin
      if p_org is null or p_vendor_ref is null or p_vendor_ref = '' then return null; end if;
      if not inti.boleh_akses(p_org) then return null; end if;
      execute 'select dihapus_pada is not null from estim.rekaman where org_id = $1 and tabel = ''pemasok'' and id = $2'
        into v_hapus using p_org, p_vendor_ref;
      return not coalesce(v_hapus, false);
    end $$
  $f$;
  perform set_config('inti.hasil_0004', 'BERES: ' || v_harga || ' catatan harga dipindah, akses harga mengikuti anggota Strata Estim', false);
end $do$;

select current_setting('inti.hasil_0004') as hasil;
