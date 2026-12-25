-- Mã môn, tin Cần mua, combo phòng, đẩy tin. Chạy sau duyet-bai.sql.
-- Nếu chạy lại duyet-bai.sql thì phải chạy lại file này.

begin;

alter table public.mon_do add column if not exists ma_mon text not null default '' check (ma_mon ~ '^[A-Z0-9]{0,15}$');
alter table public.mon_do add column if not exists kieu text not null default 'ban' check (kieu in ('ban', 'combo', 'can_mua'));
alter table public.mon_do add column if not exists xin_day boolean not null default false; -- người đăng xin đẩy tin
alter table public.mon_do add column if not exists day_den timestamptz;                    -- tin được đẩy tới lúc nào
grant select (ma_mon, kieu, xin_day, day_den), insert (ma_mon, kieu, xin_day, day_den), update (ma_mon, kieu, xin_day, day_den) on public.mon_do to authenticated;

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
    new.tao_luc := least(new.tao_luc, now()); -- không cho ghi ngày tương lai để leo lên đầu
    if not v_admin then new.day_den := null; new.xin_day := false; end if;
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
    if (new.ten, new.mo_ta, new.anh_url, new.nguoi_ban, new.zalo, new.loai, new.ma_mon, new.kieu)
       is distinct from (old.ten, old.mo_ta, old.anh_url, old.nguoi_ban, old.zalo, old.loai, old.ma_mon, old.kieu) then
      new.duyet := 'cho'; new.ly_do := '';
    else
      new.duyet := old.duyet; new.ly_do := old.ly_do;
    end if;
    -- Chỉ admin đẩy tin được. Người đăng chỉ gửi yêu cầu, và chỉ với bài đã duyệt.
    new.tao_luc := old.tao_luc;
    new.day_den := old.day_den;
    if new.xin_day and not old.xin_day and (new.duyet <> 'duyet' or new.trang_thai = 'Đã pass') then new.xin_day := false; end if;
  end if;
  return new;
end $$;

commit;
notify pgrst, 'reload schema';
