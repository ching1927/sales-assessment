-- ============================================================================
-- 部門改名：「客服部」→「客戶關係部門」（老闆 2026-12-03 決定，連資料庫一起改）
-- 在 Supabase 的 SQL Editor 整份貼上執行一次。可重複執行（跑第二次不會壞）。
-- 最後只會出現一張結果表：每一列是「改了幾筆」，「殘留合計」必須是 0。
--
-- ★ 部署順序（重要）：
--     1. 先推網站（新版網頁把「客服部」換成「客戶關係部門」，包括待考回報的 cancel_by／requested_role 比對值）；
--     2. 網站更新後「馬上」貼這份 SQL。
--     兩步中間（通常幾分鐘）待考回報的「退回」狀態可能顯示不正確（舊資料仍寫「客服部」、新網頁找「客戶關係部門」），
--     貼完 SQL 後就會恢復正常。這段時間新增待考回報會失敗（資料庫約束還只認「客服部」），請避開上班尖峰。
--
-- 做的事（順序很重要）：
--   0. 備份：存著「客服部」的資料表先整張複製成 bak_csrename_<原表名>（已存在就不覆蓋；開 RLS 不設政策，網站讀不到）
--   1. 拿掉內含「客服部」的 CHECK 約束（例如 exam_requests.requested_role、cancel_by 的 in ('店長','客服部')），資料改完再用新名稱裝回
--   2. 重建所有內文含「客服部」的資料庫函式（pg_get_functiondef 取原文替換後 CREATE OR REPLACE，
--      權限、security definer、search_path 原樣保留；例如寫入 requested_role／cancel_by 的待考回報函式、錯誤訊息文字）
--   3. 更新資料：文字欄位「整個值剛好是客服部」的（requested_role、cancel_by）改成客戶關係部門；
--      cancel_reason 為「客服部撤回」的改成「客戶關係部門撤回」；text[] 欄位裡剛好等於客服部的元素也改。
--      更新時暫停該資料表的自動觸發器（例如更新時間 trigger），避免舊紀錄被標成「剛剛更新」，改完立刻恢復。
--   4. 裝回約束（新名稱）
--   5. 檢查殘留
-- 不動：bak_ 開頭的備份表、不可修改的紀錄表（帳號異動紀錄、下載紀錄、輔導紀錄版本）。
-- 自由文字（備註、考官備註、jsonb 內的文字等）不改，只在結果表列出「提到舊名稱的筆數」供參考。
-- ============================================================================

drop table if exists pg_temp._csrename_log;
create temp table _csrename_log (item text, n bigint, grp int);

-- 判斷／替換小工具（新名稱不含舊名稱，所以重複執行不會再被換）
create or replace function pg_temp.cs_has(t text) returns boolean language sql immutable as
$f$ select position('客服部' in coalesce(t, '')) > 0 $f$;
create or replace function pg_temp.cs_fix(t text) returns text language sql immutable as
$f$ select replace(t, '客服部', '客戶關係部門') $f$;

-- ---- 0. 備份 ＋ 1. 拿掉內含「客服部」的 CHECK 約束 ----
drop table if exists pg_temp._csrename_cons;
create temp table _csrename_cons (rel text, cname text, newdef text);
drop table if exists pg_temp._csrename_tabs;
create temp table _csrename_tabs (tname text primary key);

do $mig$
declare
  r record; v_n bigint;
  v_skip text[] := array['app_users_audit','checkup_download_log','improvement_ticket_coach_versions','spot_ticket_coach_versions'];
begin
  -- 備份：text／text[] 欄位剛好等於舊值（或 cancel_reason＝客服部撤回）的表
  for r in
    select distinct c.table_name
    from information_schema.columns c
    join pg_class k on k.relname = c.table_name and k.relkind = 'r'
    join pg_namespace s on s.oid = k.relnamespace and s.nspname = 'public'
    where c.table_schema = 'public'
      and (c.data_type in ('text', 'character varying') or (c.data_type = 'ARRAY' and c.udt_name = '_text'))
      and c.table_name not like 'bak\_%' and c.table_name <> all (v_skip)
  loop
    execute format('select count(*) from public.%I t where pg_temp.cs_has(to_jsonb(t)::text)', r.table_name) into v_n;
    if v_n > 0 then
      insert into _csrename_tabs values (r.table_name) on conflict do nothing;
      if not exists (select 1 from pg_tables where schemaname = 'public' and tablename = 'bak_csrename_' || r.table_name) then
        execute format('create table public.%I as select * from public.%I', 'bak_csrename_' || r.table_name, r.table_name);
        execute format('alter table public.%I enable row level security', 'bak_csrename_' || r.table_name); -- 不設任何政策＝網站 API 讀不到備份
        insert into _csrename_log values ('備份 bak_csrename_' || r.table_name, v_n, 10);
      end if;
    end if;
  end loop;

  -- 拿掉內含舊名稱的 CHECK 約束，記下新定義
  for r in
    select c.conrelid::regclass::text as rel, c.conname, pg_get_constraintdef(c.oid) as def
    from pg_constraint c join pg_namespace s on s.oid = c.connamespace
    where s.nspname = 'public' and c.contype = 'c' and pg_temp.cs_has(pg_get_constraintdef(c.oid))
  loop
    insert into _csrename_cons values (r.rel, r.conname, pg_temp.cs_fix(r.def));
    execute format('alter table %s drop constraint %I', r.rel, r.conname);
  end loop;
end
$mig$;

-- ---- 2. 重建函式 ----
do $mig$
declare r record; v_n int := 0;
begin
  for r in
    select p.oid, pg_get_functiondef(p.oid) as def
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public' and p.prokind = 'f' and pg_temp.cs_has(pg_get_functiondef(p.oid))
  loop
    execute pg_temp.cs_fix(r.def);
    v_n := v_n + 1;
  end loop;
  insert into _csrename_log values ('重建函式', v_n, 20);
end
$mig$;

-- ---- 3. 更新資料（暫停該表自動觸發器，改完恢復）----
do $mig$
declare
  r record; t record; v_n bigint;
  v_skip text[] := array['app_users_audit','checkup_download_log','improvement_ticket_coach_versions','spot_ticket_coach_versions'];
begin
  for t in select tname from _csrename_tabs loop
    execute format('alter table public.%I disable trigger user', t.tname);
  end loop;

  for r in
    select c.table_name, c.column_name, c.data_type
    from information_schema.columns c
    join pg_class k on k.relname = c.table_name and k.relkind = 'r'
    join pg_namespace s on s.oid = k.relnamespace and s.nspname = 'public'
    where c.table_schema = 'public'
      and (c.data_type in ('text', 'character varying') or (c.data_type = 'ARRAY' and c.udt_name = '_text'))
      and c.table_name not like 'bak\_%' and c.table_name <> all (v_skip)
    order by c.table_name, c.column_name
  loop
    if r.data_type = 'ARRAY' then
      execute format('update public.%I set %I = (select array_agg(case when x = %L then %L else x end order by o) from unnest(%I) with ordinality as u(x, o)) where %L = any(%I)',
                     r.table_name, r.column_name, '客服部', '客戶關係部門', r.column_name, '客服部', r.column_name);
    else
      -- 整個值剛好是「客服部」（角色值）或「客服部撤回」（撤回原因）才改；其他自由文字不動
      execute format('update public.%I set %I = pg_temp.cs_fix(%I) where %I in (%L, %L)',
                     r.table_name, r.column_name, r.column_name, r.column_name, '客服部', '客服部撤回');
    end if;
    get diagnostics v_n = row_count;
    if v_n > 0 then insert into _csrename_log values ('更新 ' || r.table_name || '.' || r.column_name, v_n, 30); end if;
  end loop;

  for t in select tname from _csrename_tabs loop
    execute format('alter table public.%I enable trigger user', t.tname);
  end loop;
end
$mig$;

-- ---- 4. 裝回約束（新名稱）----
do $mig$
declare r record;
begin
  for r in select * from _csrename_cons loop
    execute format('alter table %s add constraint %I %s', r.rel, r.cname, r.newdef);
    insert into _csrename_log values ('重新建立約束 ' || r.rel || '.' || r.cname, 1, 40);
  end loop;
end
$mig$;

-- ---- 5. 檢查殘留（「客服部」單獨出現的地方，應全為 0）----
do $mig$
declare
  r record; v_n bigint;
  v_skip text[] := array['app_users_audit','checkup_download_log','improvement_ticket_coach_versions','spot_ticket_coach_versions'];
begin
  select count(*) into v_n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public' and p.prokind = 'f' and pg_temp.cs_has(pg_get_functiondef(p.oid));
  insert into _csrename_log values ('殘留：函式內文', v_n, 90);

  select count(*) into v_n from pg_constraint c join pg_namespace s on s.oid = c.connamespace
    where s.nspname = 'public' and pg_temp.cs_has(pg_get_constraintdef(c.oid));
  insert into _csrename_log values ('殘留：約束', v_n, 90);

  select count(*) into v_n from pg_policies where schemaname = 'public' and pg_temp.cs_has(coalesce(qual, '') || coalesce(with_check, ''));
  insert into _csrename_log values ('殘留：資料列安全政策（RLS）', v_n, 90);

  select count(*) into v_n from pg_attrdef d join pg_class k on k.oid = d.adrelid join pg_namespace s on s.oid = k.relnamespace
    where s.nspname = 'public' and pg_temp.cs_has(pg_get_expr(d.adbin, d.adrelid));
  insert into _csrename_log values ('殘留：欄位預設值', v_n, 90);

  select count(*) into v_n from pg_views where schemaname = 'public' and pg_temp.cs_has(definition);
  insert into _csrename_log values ('殘留：檢視表（view）', v_n, 90);

  select count(*) into v_n from pg_indexes where schemaname = 'public' and pg_temp.cs_has(indexdef);
  insert into _csrename_log values ('殘留：索引', v_n, 90);

  -- 資料：文字欄位「整個值」剛好是舊值（角色值）或舊撤回原因、text[] 元素剛好等於舊值
  v_n := 0;
  for r in
    select c.table_name, c.column_name, c.data_type
    from information_schema.columns c
    join pg_class k on k.relname = c.table_name and k.relkind = 'r'
    join pg_namespace s on s.oid = k.relnamespace and s.nspname = 'public'
    where c.table_schema = 'public'
      and (c.data_type in ('text', 'character varying') or (c.data_type = 'ARRAY' and c.udt_name = '_text'))
      and c.table_name not like 'bak\_%' and c.table_name <> all (v_skip)
  loop
    declare v_c bigint;
    begin
      if r.data_type = 'ARRAY' then
        execute format('select count(*) from public.%I where %L = any(%I)', r.table_name, '客服部', r.column_name) into v_c;
      else
        execute format('select count(*) from public.%I where %I in (%L, %L)', r.table_name, r.column_name, '客服部', '客服部撤回') into v_c;
      end if;
      v_n := v_n + v_c;
    end;
  end loop;
  insert into _csrename_log values ('殘留：資料欄位（角色值／撤回原因）', v_n, 90);

  -- 參考用：自由文字與 jsonb 提到舊名稱的列數（不改、不算殘留）
  v_n := 0;
  for r in
    select c.table_name
    from information_schema.columns c
    join pg_class k on k.relname = c.table_name and k.relkind = 'r'
    join pg_namespace s on s.oid = k.relnamespace and s.nspname = 'public'
    where c.table_schema = 'public' and c.ordinal_position = 1
      and c.table_name not like 'bak\_%' and c.table_name <> all (v_skip)
  loop
    declare v_c bigint;
    begin
      execute format('select count(*) from public.%I t where pg_temp.cs_has(to_jsonb(t)::text)', r.table_name) into v_c;
      v_n := v_n + v_c;
    end;
  end loop;
  insert into _csrename_log values ('參考：資料列內任何欄位提到舊名稱（自由文字、jsonb；不改，不算殘留）', v_n, 95);
end
$mig$;

-- ---- 結果表（只留這一張）----
select item as 項目, n as 筆數 from (
  select item, n, grp, 0 as o from _csrename_log
  union all
  select '殘留合計（必須是 0）', coalesce(sum(n), 0), 99, 1 from _csrename_log where grp = 90
) x
order by grp, o, item;

-- ============================================================================
-- 還原方式（萬一要退回舊名稱）：
--   1. 資料：備份表 bak_csrename_<原表名> 是改名前的整張複製。例如待考回報：
--        alter table public.exam_requests disable trigger user;
--        update public.exam_requests a set requested_role = b.requested_role, cancel_by = b.cancel_by, cancel_reason = b.cancel_reason
--        from public.bak_csrename_exam_requests b where a.id = b.id;
--        alter table public.exam_requests enable trigger user;
--      （還原前要先把 exam_requests 的兩個約束改回 in ('店長','客服部')，或暫時 drop 後再裝回）
--   2. 函式與約束：把舊版 supabase/*_schema.sql（git 上改名前的版本）重新貼上執行即可。
--   3. 確認沒問題、不再需要時，才手動 drop table bak_csrename_…。
-- ============================================================================
