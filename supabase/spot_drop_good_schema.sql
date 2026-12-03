-- 【第 2 步／共 3 步】拿掉優良回覆機制：移除「本月優良回覆」函式 spot_good_month()
-- 前提：新版網頁（已不再呼叫這個函式）已經上線；老闆已看過第 1 步診斷的數字。
-- 只移除函式，不動任何資料。重複執行不會出錯。貼進 Supabase SQL Editor 執行一次。
-- 還原方法：重新執行 supabase/spot_good_month_schema.sql（歷史檔，函式內容在裡面）。
begin;

drop function if exists public.spot_good_month();

commit;

-- 結果確認：第一欄應為 0（函式已不存在）
select count(*) as 函式還在嗎_應為0
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname = 'spot_good_month';
