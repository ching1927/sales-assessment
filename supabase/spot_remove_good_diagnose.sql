-- 【第 1 步／共 3 步】拿掉優良回覆機制：只讀診斷（不改任何資料，可重複執行）
-- 用途：先看「優良回覆（資料庫判定值＝適當）」目前有幾筆、牽連到哪裡，老闆確認數字後才做第 2、3 步。
-- 貼進 Supabase SQL Editor 執行；結果是一張表（項目／筆數／說明）。
select 項目, 筆數, 說明 from (
  select 1 as ord, '登記總筆數（全部）' as 項目, count(*)::bigint as 筆數, '所有抽查登記' as 說明
    from public.spot_inspections
  union all
  select 2, '待加強回覆（判定＝不適當）', count(*), '保留，不動'
    from public.spot_inspections where verdict = '不適當'
  union all
  select 3, '優良回覆（判定＝適當）', count(*), '第 3 步會刪掉這些'
    from public.spot_inspections where verdict = '適當'
  union all
  select 4, '　其中本月（台北）登記的', count(*), ''
    from public.spot_inspections
   where verdict = '適當'
     and checked_on >= date_trunc('month', (now() at time zone 'Asia/Taipei')::timestamp)::date
  union all
  select 5, '　其中有附截圖的', count(*), '截圖檔案會留在儲存空間（成為沒人引用的舊檔），不影響使用'
    from public.spot_inspections where verdict = '適當' and coalesce(cardinality(shot_paths), 0) > 0
  union all
  select 6, '　其中被單據（黃單／紅單）引用的', count(*), '應為 0；大於 0 時第 3 步會自動停下不刪'
    from public.spot_tickets t
   where t.inspection_id in (select id from public.spot_inspections where verdict = '適當')
  union all
  select 7, '「本月優良回覆」函式 spot_good_month 是否還在', count(*), '1＝還在（第 2 步會移除）；0＝已移除'
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'spot_good_month'
) x
order by ord;
