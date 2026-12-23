-- Quyền quản trị cho tài khoản du206: sửa, xóa mọi món và xem doanh thu.
-- Chạy sau tai-khoan.sql. Nếu chạy lại tai-khoan.sql thì phải chạy lại file này.
-- Thêm admin khác:  update public.tai_khoan set la_admin = true where ten = 'ten_dang_nhap';

begin;

alter table public.tai_khoan add column if not exists la_admin boolean not null default false;
update public.tai_khoan set la_admin = true where ten = 'du206';

-- Thời điểm món được đánh dấu "Đã pass", dùng để tính doanh thu theo tháng.
alter table public.mon_do add column if not exists pass_luc timestamptz;

create or replace function public.la_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select la_admin from public.tai_khoan where id = public.id_tai_khoan()), false)
$$;

create or replace function public.tai_khoan_hien_tai() returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object('id', id, 'ten', ten, 'admin', la_admin) from public.tai_khoan where id = public.id_tai_khoan()
$$;

create or replace function public.gan_chu_mon() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    new.tai_khoan_id := public.id_tai_khoan();
    new.pass_luc := case when new.trang_thai = 'Đã pass' then now() end;
    return new;
  end if;
  if old.tai_khoan_id is not null then
    -- Cho phép về null khi tài khoản bị xóa.
    if new.tai_khoan_id is not null then new.tai_khoan_id := old.tai_khoan_id; end if;
  else
    -- Chỉ nhận món do chính phiên này đăng, để admin sửa món mẫu không bị thành chủ món.
    new.tai_khoan_id := case when old.nguoi_dang = auth.uid() then public.id_tai_khoan() end;
  end if;
  new.pass_luc := case
    when new.trang_thai <> 'Đã pass' then null
    when old.trang_thai = 'Đã pass' then old.pass_luc
    else now() end;
  return new;
end $$;

drop policy if exists tk_sua on public.mon_do;
drop policy if exists tk_xoa on public.mon_do;
drop policy if exists tk_chan_sua on public.mon_do;
drop policy if exists tk_chan_xoa on public.mon_do;
create policy tk_sua on public.mon_do for update to authenticated using (tai_khoan_id = (select public.id_tai_khoan()) or (select public.la_admin()));
create policy tk_xoa on public.mon_do for delete to authenticated using (tai_khoan_id = (select public.id_tai_khoan()) or (select public.la_admin()));
create policy tk_chan_sua on public.mon_do as restrictive for update to authenticated using (tai_khoan_id = (select public.id_tai_khoan()) or (select public.la_admin()));
create policy tk_chan_xoa on public.mon_do as restrictive for delete to authenticated using (tai_khoan_id = (select public.id_tai_khoan()) or (select public.la_admin()));

-- Doanh thu = tổng giá các món đã đánh dấu "Đã pass".
create or replace function public.thong_ke() returns json
language plpgsql stable security definer set search_path = '' as $$
declare v_thang timestamp := date_trunc('month', now() at time zone 'Asia/Ho_Chi_Minh');
begin
  if not public.la_admin() then raise exception 'Chỉ admin xem được thống kê' using errcode = '42501'; end if;
  return (select json_build_object(
    'tong', coalesce(sum(gia) filter (where trang_thai = 'Đã pass'), 0),
    'so_pass', count(*) filter (where trang_thai = 'Đã pass'),
    'dang_ban', coalesce(sum(gia) filter (where trang_thai <> 'Đã pass'), 0),
    'so_dang', count(*) filter (where trang_thai <> 'Đã pass'),
    'so_mon', count(*),
    'thang', (select json_agg(json_build_object('t', to_char(g.t, 'MM/YYYY'), 'tien', coalesce(x.tien, 0), 'so', coalesce(x.so, 0)) order by g.t)
      from generate_series(v_thang - interval '5 months', v_thang, interval '1 month') g(t)
      left join (select date_trunc('month', coalesce(pass_luc, tao_luc) at time zone 'Asia/Ho_Chi_Minh') t, sum(gia) tien, count(*) so
        from public.mon_do where trang_thai = 'Đã pass' group by 1) x on x.t = g.t),
    'loai', (select coalesce(json_agg(y order by y.tien desc, y.ten), '[]') from
      (select loai ten, sum(gia) tien, count(*) so from public.mon_do where trang_thai = 'Đã pass' group by loai) y),
    'tai_khoan', (select coalesce(json_agg(json_build_object('id', id, 'ten', ten)), '[]') from public.tai_khoan)
  ) from public.mon_do);
end $$;

revoke execute on function public.la_admin(), public.thong_ke() from public, anon, authenticated;
grant execute on function public.la_admin(), public.thong_ke() to authenticated;
grant select (pass_luc) on public.mon_do to authenticated;

commit;
notify pgrst, 'reload schema';
