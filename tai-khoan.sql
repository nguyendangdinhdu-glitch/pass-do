-- Đăng nhập bằng tên đăng nhập + mật khẩu, không dùng email.
-- Cách chạy: Supabase > SQL Editor > dán toàn bộ file này > Run. Chạy lại nhiều lần không mất dữ liệu.
-- Cần có sẵn bảng mon_do và Anonymous sign-ins đang bật.
--
-- Quên mật khẩu? Chủ web đặt lại bằng lệnh sau trong SQL Editor:
--   update public.tai_khoan set mat_khau = extensions.crypt('mat-khau-moi', extensions.gen_salt('bf', 10)), sai_lan = 0, khoa_den = null where ten = 'ten_dang_nhap';

begin;

create extension if not exists pgcrypto with schema extensions;

-- 1. Bảng tài khoản và phiên đăng nhập. Trình duyệt không đọc trực tiếp được.
create table if not exists public.tai_khoan (
  id uuid primary key default gen_random_uuid(),
  ten text not null unique check (ten ~ '^[a-z0-9_]{3,20}$'),
  mat_khau text not null,
  sai_lan int not null default 0,
  khoa_den timestamptz,
  tao_luc timestamptz not null default now()
);
create table if not exists public.phien_dang_nhap (
  uid uuid primary key references auth.users(id) on delete cascade,
  tai_khoan_id uuid not null references public.tai_khoan(id) on delete cascade
);
alter table public.tai_khoan enable row level security;
alter table public.phien_dang_nhap enable row level security;
revoke all on public.tai_khoan, public.phien_dang_nhap from public, anon, authenticated;

-- 2. Mỗi món thuộc về một tài khoản.
alter table public.mon_do add column if not exists tai_khoan_id uuid references public.tai_khoan(id) on delete set null;
grant select (tai_khoan_id) on public.mon_do to authenticated;

create or replace function public.id_tai_khoan() returns uuid
language sql stable security definer set search_path = '' as $$
  select tai_khoan_id from public.phien_dang_nhap where uid = auth.uid()
$$;

-- Chủ món do database gán, trình duyệt không tự khai được.
create or replace function public.gan_chu_mon() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and old.tai_khoan_id is not null then
    -- Cho phép về null khi tài khoản bị xóa.
    if new.tai_khoan_id is not null then new.tai_khoan_id := old.tai_khoan_id; end if;
  else
    new.tai_khoan_id := public.id_tai_khoan();
  end if;
  return new;
end $$;
drop trigger if exists gan_chu_mon on public.mon_do;
create trigger gan_chu_mon before insert or update on public.mon_do
  for each row execute function public.gan_chu_mon();

-- 3. Đăng ký, đăng nhập, đăng xuất.
-- Gắn phiên hiện tại vào tài khoản và nhận các món phiên này đăng từ trước.
create or replace function public.mo_phien(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.phien_dang_nhap (uid, tai_khoan_id) values (auth.uid(), p_id)
    on conflict (uid) do update set tai_khoan_id = excluded.tai_khoan_id;
  update public.mon_do set tai_khoan_id = p_id where nguoi_dang = auth.uid() and tai_khoan_id is null;
end $$;

create or replace function public.dang_ky(p_ten text, p_mat_khau text) returns json
language plpgsql security definer set search_path = '' as $$
declare v_ten text := lower(trim(p_ten)); v_id uuid;
begin
  if auth.uid() is null then return json_build_object('loi', 'Chưa kết nối. Tải lại trang rồi thử lại.'); end if;
  if public.id_tai_khoan() is not null then return json_build_object('loi', 'Bạn đang đăng nhập rồi. Hãy đăng xuất trước.'); end if;
  if v_ten is null or v_ten !~ '^[a-z0-9_]{3,20}$' then
    return json_build_object('loi', 'Tên đăng nhập gồm 3 đến 20 ký tự: chữ không dấu, số hoặc dấu gạch dưới.');
  end if;
  if p_mat_khau is null or char_length(p_mat_khau) < 8 or octet_length(p_mat_khau) > 72 then
    return json_build_object('loi', 'Mật khẩu cần từ 8 ký tự và không quá 72 byte.');
  end if;
  insert into public.tai_khoan (ten, mat_khau)
    values (v_ten, extensions.crypt(p_mat_khau, extensions.gen_salt('bf', 10)))
    on conflict (ten) do nothing returning id into v_id;
  if v_id is null then return json_build_object('loi', 'Tên đăng nhập này đã có người dùng.'); end if;
  perform public.mo_phien(v_id);
  return json_build_object('id', v_id, 'ten', v_ten);
end $$;

create or replace function public.dang_nhap(p_ten text, p_mat_khau text) returns json
language plpgsql security definer set search_path = '' as $$
declare v public.tai_khoan;
begin
  if auth.uid() is null then return json_build_object('loi', 'Chưa kết nối. Tải lại trang rồi thử lại.'); end if;
  if public.id_tai_khoan() is not null then return json_build_object('loi', 'Bạn đang đăng nhập rồi. Hãy đăng xuất trước.'); end if;
  select * into v from public.tai_khoan where ten = lower(trim(p_ten)) for update;
  if v.id is null then return json_build_object('loi', 'Sai tên đăng nhập hoặc mật khẩu.'); end if;
  if v.khoa_den > now() then return json_build_object('loi', 'Nhập sai quá nhiều lần. Đợi 1 phút rồi thử lại.'); end if;
  if p_mat_khau is null or octet_length(p_mat_khau) > 72 or extensions.crypt(p_mat_khau, v.mat_khau) <> v.mat_khau then
    -- Sai 5 lần liên tiếp thì khóa 1 phút.
    update public.tai_khoan set
      sai_lan = case when v.sai_lan >= 4 then 0 else v.sai_lan + 1 end,
      khoa_den = case when v.sai_lan >= 4 then now() + interval '1 minute' end
      where id = v.id;
    return json_build_object('loi', 'Sai tên đăng nhập hoặc mật khẩu.');
  end if;
  update public.tai_khoan set sai_lan = 0, khoa_den = null where id = v.id;
  perform public.mo_phien(v.id);
  return json_build_object('id', v.id, 'ten', v.ten);
end $$;

create or replace function public.dang_xuat() returns void
language sql security definer set search_path = '' as $$
  delete from public.phien_dang_nhap where uid = auth.uid()
$$;

create or replace function public.tai_khoan_hien_tai() returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object('id', id, 'ten', ten) from public.tai_khoan where id = public.id_tai_khoan()
$$;

revoke execute on function public.mo_phien(uuid), public.dang_ky(text, text), public.dang_nhap(text, text),
  public.dang_xuat(), public.tai_khoan_hien_tai(), public.id_tai_khoan() from public, anon, authenticated;
grant execute on function public.dang_ky(text, text), public.dang_nhap(text, text),
  public.dang_xuat(), public.tai_khoan_hien_tai(), public.id_tai_khoan() to authenticated;

-- 4. Quyền trên mon_do: ai cũng xem được, phải đăng nhập mới đăng, chỉ chủ món mới sửa và xóa.
alter table public.mon_do enable row level security;
drop policy if exists tk_xem on public.mon_do;
drop policy if exists tk_dang on public.mon_do;
drop policy if exists tk_sua on public.mon_do;
drop policy if exists tk_xoa on public.mon_do;
drop policy if exists tk_chan_dang on public.mon_do;
drop policy if exists tk_chan_sua on public.mon_do;
drop policy if exists tk_chan_xoa on public.mon_do;
create policy tk_xem on public.mon_do for select to authenticated using (true);
create policy tk_dang on public.mon_do for insert to authenticated with check (nguoi_dang = (select auth.uid()));
create policy tk_sua on public.mon_do for update to authenticated using (tai_khoan_id = (select public.id_tai_khoan()));
create policy tk_xoa on public.mon_do for delete to authenticated using (tai_khoan_id = (select public.id_tai_khoan()));
-- "restrictive" luôn có hiệu lực, kể cả khi bảng còn quy tắc cũ dễ hơn.
create policy tk_chan_dang on public.mon_do as restrictive for insert to authenticated with check ((select public.id_tai_khoan()) is not null);
create policy tk_chan_sua on public.mon_do as restrictive for update to authenticated using (tai_khoan_id = (select public.id_tai_khoan()));
create policy tk_chan_xoa on public.mon_do as restrictive for delete to authenticated using (tai_khoan_id = (select public.id_tai_khoan()));

commit;
notify pgrst, 'reload schema';
