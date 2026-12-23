-- Khoảng giá thương lượng và giá chốt. Chạy sau admin.sql.
-- Nếu chạy lại admin.sql thì phải chạy lại file này.
-- gia = giá (hoặc giá thấp nhất), gia_max = giá cao nhất nếu cho thương lượng, gia_chot = giá bán thật.

begin;

alter table public.mon_do add column if not exists gia_max integer;
alter table public.mon_do add column if not exists gia_chot integer;
alter table public.mon_do drop constraint if exists mon_do_gia_max_check;
alter table public.mon_do add constraint mon_do_gia_max_check check (gia_max is null or (gia > 0 and gia_max > gia));
alter table public.mon_do drop constraint if exists mon_do_gia_chot_check;
alter table public.mon_do add constraint mon_do_gia_chot_check check (gia_chot is null or gia_chot >= 0);
grant select (gia_max, gia_chot), insert (gia_max, gia_chot), update (gia_max, gia_chot) on public.mon_do to authenticated;

create or replace function public.gan_chu_mon() returns trigger
language plpgsql set search_path = '' as $$
begin
  -- Chỉ món đã pass mới có giá chốt.
  if new.trang_thai <> 'Đã pass' then new.gia_chot := null; end if;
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

-- Doanh thu tính theo giá chốt, không có giá chốt thì theo giá đăng.
create or replace function public.thong_ke() returns json
language plpgsql stable security definer set search_path = '' as $$
declare v_thang timestamp := date_trunc('month', now() at time zone 'Asia/Ho_Chi_Minh');
begin
  if not public.la_admin() then raise exception 'Chỉ admin xem được thống kê' using errcode = '42501'; end if;
  return (select json_build_object(
    'tong', coalesce(sum(coalesce(gia_chot, gia)) filter (where trang_thai = 'Đã pass'), 0),
    'so_pass', count(*) filter (where trang_thai = 'Đã pass'),
    'dang_ban', coalesce(sum(gia) filter (where trang_thai <> 'Đã pass'), 0),
    'so_dang', count(*) filter (where trang_thai <> 'Đã pass'),
    'so_mon', count(*),
    'thang', (select json_agg(json_build_object('t', to_char(g.t, 'MM/YYYY'), 'tien', coalesce(x.tien, 0), 'so', coalesce(x.so, 0)) order by g.t)
      from generate_series(v_thang - interval '5 months', v_thang, interval '1 month') g(t)
      left join (select date_trunc('month', coalesce(pass_luc, tao_luc) at time zone 'Asia/Ho_Chi_Minh') t, sum(coalesce(gia_chot, gia)) tien, count(*) so
        from public.mon_do where trang_thai = 'Đã pass' group by 1) x on x.t = g.t),
    'loai', (select coalesce(json_agg(y order by y.tien desc, y.ten), '[]') from
      (select loai ten, sum(coalesce(gia_chot, gia)) tien, count(*) so from public.mon_do where trang_thai = 'Đã pass' group by loai) y),
    'tai_khoan', (select coalesce(json_agg(json_build_object('id', id, 'ten', ten)), '[]') from public.tai_khoan)
  ) from public.mon_do);
end $$;

commit;
notify pgrst, 'reload schema';
