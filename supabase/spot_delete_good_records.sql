-- 【第 3 步／共 3 步】拿掉優良回覆機制：刪除既有的優良回覆紀錄（判定＝適當）
-- ⚠ 會刪資料。先決條件：1) 新版網頁已上線  2) 第 1 步診斷的筆數老闆已確認  3) 第 2 步已執行。
-- 做法：先把這些紀錄完整備份到 bak_spot_good_20261203，再刪；若有任何單據（黃單／紅單）引用它們，整段停下、一筆都不刪。
-- 截圖檔案不刪（留在儲存空間，沒人引用，不影響使用）。
-- 貼進 Supabase SQL Editor 執行一次；重複執行第二次會因備份表已存在而停下（避免蓋掉備份）。
-- 還原方法：insert into public.spot_inspections select * from public.bak_spot_good_20261203;
begin;

create table public.bak_spot_good_20261203 as
  select * from public.spot_inspections where verdict = '適當';

do $$
declare
  v_n int;
  v_ref int;
begin
  select count(*) into v_n from public.bak_spot_good_20261203;
  select count(*) into v_ref from public.spot_tickets
   where inspection_id in (select id from public.bak_spot_good_20261203);
  if v_ref > 0 then
    raise exception '有 % 張單據引用優良回覆紀錄，已停止，沒有刪除任何資料。請先回報。', v_ref;
  end if;
  delete from public.spot_inspections where id in (select id from public.bak_spot_good_20261203);
  if exists (select 1 from public.spot_inspections where verdict = '適當') then
    raise exception '刪除後仍有優良回覆紀錄，已停止並復原。';
  end if;
  raise notice '已刪除 % 筆優良回覆紀錄（備份在 bak_spot_good_20261203）', v_n;
end $$;

commit;

-- 結果確認
select (select count(*) from public.bak_spot_good_20261203) as 備份筆數,
       (select count(*) from public.spot_inspections where verdict = '適當') as 剩餘優良回覆_應為0,
       (select count(*) from public.spot_inspections where verdict = '不適當') as 待加強回覆_保留;
