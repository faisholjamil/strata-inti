-- Pembatalan 0004: catatan harga kembali ke organisasi Strata Vendor dan akses dibaca lagi dari `vendor.anggota`.
-- Jalankan paling dulu, sebelum pembatalan strata-estim 0014 dan strata-vendor 0010.
do $do$
declare o record;
begin
  for o in
    select e.org_id as baru, (array_agg(distinct a.org_id))[1] as lama
    from vendor.anggota a join estim.anggota e on e.user_id = a.user_id and e.peran = 'pemilik'
    where a.peran = 'pemilik' group by e.org_id having count(distinct a.org_id) = 1
  loop
    perform inti.peta_org(o.baru, o.lama);
  end loop;
end $do$;

create or replace function inti.peran_di(p_org uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare v text;
begin
  if p_org is null or auth.uid() is null or to_regclass('vendor.anggota') is null then return null; end if;
  execute 'select peran from vendor.anggota where org_id = $1 and user_id = $2' into v using p_org, auth.uid();
  return v;
end $$;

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

select 'BERES: akses harga kembali mengikuti Strata Vendor' as hasil;
