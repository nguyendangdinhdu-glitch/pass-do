-- Dọn ảnh: xóa món hoặc thay ảnh thì xóa luôn file trong kho anh-mon. Chạy sau duyet-bai.sql.
-- Đồng thời chỉ người đã đăng nhập tài khoản mới tải ảnh lên được.

begin;

-- Ảnh mới nằm trong thư mục theo mã tài khoản. Vẫn nhận thư mục theo phiên cho trang đang mở bản cũ.
drop policy if exists "tai anh mon" on storage.objects;
create policy "tai anh mon" on storage.objects for insert to authenticated
  with check (bucket_id = 'anh-mon' and (select public.id_tai_khoan()) is not null
    and (storage.foldername(name))[1] in ((select public.id_tai_khoan())::text, (select auth.uid())::text));

-- Supabase cần cả quyền đọc và quyền xóa thì lệnh xóa file mới chạy.
drop policy if exists "doc anh cua minh" on storage.objects;
create policy "doc anh cua minh" on storage.objects for select to authenticated
  using (bucket_id = 'anh-mon' and ((select public.la_admin())
    or (storage.foldername(name))[1] in ((select public.id_tai_khoan())::text, (select auth.uid())::text)));

drop policy if exists "xoa anh cua minh" on storage.objects;
create policy "xoa anh cua minh" on storage.objects for delete to authenticated
  using (bucket_id = 'anh-mon' and ((select public.la_admin())
    or (storage.foldername(name))[1] in ((select public.id_tai_khoan())::text, (select auth.uid())::text)));

commit;
