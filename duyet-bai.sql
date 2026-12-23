-- Duyệt bài: bài mới bị ẩn cho tới khi admin duyệt. Chạy sau thuong-luong.sql.
-- Nếu chạy lại admin.sql hoặc thuong-luong.sql thì phải chạy lại file này.
-- duyet: 'cho' = chờ duyệt, 'duyet' = đã duyệt, 'tu_choi' = bị từ chối.

begin;

-- Bài có từ trước được coi là đã duyệt, bài mới mặc định chờ duyệt.
alter table public.mon_do add column if not exists duyet text not null default 'duyet';
alter table public.mon_do alter column duyet set default 'cho';
alter table public.mon_do add column if not exists ly_do text not null default '';
alter table public.mon_do drop constraint if exists mon_do_duyet_check;
alter table public.mon_do add constraint mon_do_duyet_check check (duyet in ('cho', 'duyet', 'tu_choi') and char_length(ly_do) <= 200);
grant select (duyet, ly_do), update (duyet, ly_do) on public.mon_do to authenticated;

create or replace function public.gan_chu_mon() returns trigger
language plpgsql set search_path = '' as $$
declare v_admin boolean := auth.uid() is null or public.la_admin(); -- uid null = chạy từ SQL Editor
begin
  -- Chỉ món đã pass mới có giá chốt.
  if new.trang_thai <> 'Đã pass' then new.gia_chot := null; end if;
  if tg_op = 'INSERT' then
    new.tai_khoan_id := public.id_tai_khoan();
    new.pass_luc := case when new.trang_thai = 'Đã pass' then now() end;
    new.duyet := case when v_admin then 'duyet' else 'cho' end;
    new.ly_do := '';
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
  if not v_admin then
    -- Người dùng không tự duyệt được. Sửa nội dung thì phải duyệt lại.
    if (new.ten, new.mo_ta, new.anh_url, new.nguoi_ban, new.zalo, new.loai)
       is distinct from (old.ten, old.mo_ta, old.anh_url, old.nguoi_ban, old.zalo, old.loai) then
      new.duyet := 'cho'; new.ly_do := '';
    else
      new.duyet := old.duyet; new.ly_do := old.ly_do;
    end if;
  end if;
  return new;
end $$;

-- Bài chưa duyệt chỉ người đăng và admin đọc được, kể cả khi gọi thẳng API.
drop policy if exists tk_chan_xem on public.mon_do;
create policy tk_chan_xem on public.mon_do as restrictive for select to authenticated
  using (duyet = 'duyet' or tai_khoan_id = (select public.id_tai_khoan()) or (select public.la_admin()));

commit;
notify pgrst, 'reload schema';
