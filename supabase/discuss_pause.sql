-- 暫停「待討論處理」流程（老闆 2026-12-09）：網頁已拿掉開關與區經理清單；區經理改用登記歷程的編號查詢。
-- 本檔只把已被勾選的 needs_discuss 全部清成 false（讓區經理導覽紅點歸零），先備份被清掉的單據 id。
-- 資料庫的欄位與函式（needs_discuss、spot_set_discuss、area_managers、area_discuss_rows、spot_badge 區經理分支）全部保留不動，日後要恢復流程不用重建。
-- 可重複執行：備份表只在第一次建立，之後再跑不會覆蓋。
begin;

create table if not exists public.bak_discuss_20261209 as
  select id, ticket_no, store_code, needs_discuss, now() as backed_up_at
    from public.spot_tickets where needs_discuss;

alter table public.bak_discuss_20261209 enable row level security;   -- 備份表不開放給網頁端讀取（沒有任何 policy＝只有後台能看）

update public.spot_tickets set needs_discuss = false where needs_discuss;

commit;

-- 驗證：只有一張結果表
select '仍為待討論的單（應為 0）' as 項目, 0 as 預期,
       (select count(*) from public.spot_tickets where needs_discuss)::int as 實際,
       case when (select count(*) from public.spot_tickets where needs_discuss) = 0 then '通過' else '未通過' end as 結果
union all
select '備份表存在', 1,
       (select count(*) from information_schema.tables where table_schema = 'public' and table_name = 'bak_discuss_20261209')::int,
       case when exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'bak_discuss_20261209') then '通過' else '未通過' end;
