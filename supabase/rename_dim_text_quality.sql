-- ============================================================================
-- 面向改名：「文字品質」→「文字品質與標籤姓名正確性」（老闆 2026-12-01 決定，連資料庫一起改）
-- 在 Supabase 的 SQL Editor 整份貼上執行一次。可重複執行（跑第二次不會壞、不會重複改名）。
-- 最後只會出現一張結果表：每一列是「改了幾筆」，最後一列「殘留合計」必須是 0。
--
-- 做的事（順序很重要）：
--   0. 備份：有舊名稱的資料表先整張複製成 bak_dimrename_<原表名>（已存在就不覆蓋）
--   1. 拿掉內含舊名稱的 CHECK 約束（資料改完後再用新名稱裝回去）
--   2. 重建所有內文含舊名稱的資料庫函式（用 pg_get_functiondef 取原文替換後 CREATE OR REPLACE，
--      權限、security definer、search_path 都原樣保留）
--   3. 更新資料：所有 jsonb 與 text[] 欄位裡的舊名稱（成績單等級／分數／備註的鍵、最弱面向、改善面向、
--      異常回覆勾選面向…）。暫時停用兩個「等級檢查」trigger，避免舊單（優／良等舊制）更新時被擋。
--   4. 裝回約束
--   5. 檢查殘留
-- 不動：bak_ 開頭的備份表、不可修改的紀錄表（帳號異動紀錄、下載紀錄、輔導紀錄版本）。
-- 自由文字欄位（輔導備註、考官備註等）不改，只在結果表列出「提到舊名稱的筆數」供參考。
-- ============================================================================

drop table if exists pg_temp._dimrename_log;
create temp table _dimrename_log (item text, n bigint, grp int);

-- 判斷／替換小工具：先把已經是新名稱的還原成舊名稱再統一換成新名稱，所以重複執行不會變成「與標籤姓名正確性與標籤姓名正確性」
create or replace function pg_temp.dr_has(t text) returns boolean language sql immutable as
$f$ select position('文字品質' in replace(coalesce(t, ''), '文字品質與標籤姓名正確性', '')) > 0 $f$;
create or replace function pg_temp.dr_fix(t text) returns text language sql immutable as
$f$ select replace(replace(t, '文字品質與標籤姓名正確性', '文字品質'), '文字品質', '文字品質與標籤姓名正確性') $f$;

-- ---- 0. 備份 ＋ 1. 拿掉內含舊名稱的 CHECK 約束 ----
drop table if exists pg_temp._dimrename_cons;
create temp table _dimrename_cons (rel text, cname text, newdef text);

do $mig$
declare
  r record; v_n bigint;
  v_skip text[] := array['app_users_audit','checkup_download_log','improvement_ticket_coach_versions','spot_ticket_coach_versions'];
begin
  -- 備份：jsonb／text[] 欄位有舊名稱的表
  for r in
    select distinct c.table_name
    from information_schema.columns c
    join pg_class k on k.relname = c.table_name and k.relkind = 'r'
    join pg_namespace s on s.oid = k.relnamespace and s.nspname = 'public'
    where c.table_schema = 'public'
      and (c.data_type = 'jsonb' or (c.data_type = 'ARRAY' and c.udt_name = '_text'))
      and c.table_name not like 'bak\_%' and c.table_name <> all (v_skip)
  loop
    execute format('select count(*) from public.%I t where pg_temp.dr_has(to_jsonb(t)::text)', r.table_name) into v_n;
    if v_n > 0 and not exists (select 1 from pg_tables where schemaname = 'public' and tablename = 'bak_dimrename_' || r.table_name) then
      execute format('create table public.%I as select * from public.%I', 'bak_dimrename_' || r.table_name, r.table_name);
      execute format('alter table public.%I enable row level security', 'bak_dimrename_' || r.table_name); -- 不設任何政策＝網站 API 讀不到備份
      insert into _dimrename_log values ('備份 bak_dimrename_' || r.table_name, v_n, 10);
    end if;
  end loop;

  -- 拿掉內含舊名稱的 CHECK 約束，記下新定義
  for r in
    select c.conrelid::regclass::text as rel, c.conname, pg_get_constraintdef(c.oid) as def
    from pg_constraint c join pg_namespace s on s.oid = c.connamespace
    where s.nspname = 'public' and c.contype = 'c' and pg_temp.dr_has(pg_get_constraintdef(c.oid))
  loop
    insert into _dimrename_cons values (r.rel, r.conname, pg_temp.dr_fix(r.def));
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
    where s.nspname = 'public' and p.prokind = 'f' and pg_temp.dr_has(pg_get_functiondef(p.oid))
  loop
    execute pg_temp.dr_fix(r.def);
    v_n := v_n + 1;
  end loop;
  insert into _dimrename_log values ('重建函式', v_n, 20);
end
$mig$;

-- ---- 3. 更新資料（暫時停用兩個等級檢查 trigger，改完立刻恢復）----
do $mig$
declare
  r record; v_n bigint;
  v_skip text[] := array['app_users_audit','checkup_download_log','improvement_ticket_coach_versions','spot_ticket_coach_versions'];
begin
  if to_regclass('public.assessment_items') is not null then
    execute 'alter table public.assessment_items disable trigger grade3_items_levels_trg';
  end if;
  if to_regclass('public.spot_inspections') is not null then
    execute 'alter table public.spot_inspections disable trigger grade3_spot_levels_trg';
  end if;

  for r in
    select c.table_name, c.column_name, c.data_type
    from information_schema.columns c
    join pg_class k on k.relname = c.table_name and k.relkind = 'r'
    join pg_namespace s on s.oid = k.relnamespace and s.nspname = 'public'
    where c.table_schema = 'public'
      and (c.data_type = 'jsonb' or (c.data_type = 'ARRAY' and c.udt_name = '_text'))
      and c.table_name not like 'bak\_%' and c.table_name <> all (v_skip)
    order by c.table_name, c.column_name
  loop
    if r.data_type = 'jsonb' then
      execute format('update public.%I set %I = pg_temp.dr_fix(%I::text)::jsonb where pg_temp.dr_has(%I::text)',
                     r.table_name, r.column_name, r.column_name, r.column_name);
    else
      execute format('update public.%I set %I = (select array_agg(pg_temp.dr_fix(x) order by o) from unnest(%I) with ordinality as u(x, o)) where pg_temp.dr_has(%I::text)',
                     r.table_name, r.column_name, r.column_name, r.column_name);
    end if;
    get diagnostics v_n = row_count;
    if v_n > 0 then insert into _dimrename_log values ('更新 ' || r.table_name || '.' || r.column_name, v_n, 30); end if;
  end loop;

  if to_regclass('public.assessment_items') is not null then
    execute 'alter table public.assessment_items enable trigger grade3_items_levels_trg';
  end if;
  if to_regclass('public.spot_inspections') is not null then
    execute 'alter table public.spot_inspections enable trigger grade3_spot_levels_trg';
  end if;
end
$mig$;

-- ---- 4. 裝回約束（新名稱）----
do $mig$
declare r record;
begin
  for r in select * from _dimrename_cons loop
    execute format('alter table %s add constraint %I %s', r.rel, r.cname, r.newdef);
    insert into _dimrename_log values ('重新建立約束 ' || r.rel || '.' || r.cname, 1, 40);
  end loop;
end
$mig$;

-- ---- 5. 檢查殘留（舊名稱單獨出現的地方，應全為 0）----
do $mig$
declare
  r record; v_n bigint;
  v_skip text[] := array['app_users_audit','checkup_download_log','improvement_ticket_coach_versions','spot_ticket_coach_versions'];
begin
  select count(*) into v_n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public' and p.prokind = 'f' and pg_temp.dr_has(pg_get_functiondef(p.oid));
  insert into _dimrename_log values ('殘留：函式內文', v_n, 90);

  select count(*) into v_n from pg_constraint c join pg_namespace s on s.oid = c.connamespace
    where s.nspname = 'public' and pg_temp.dr_has(pg_get_constraintdef(c.oid));
  insert into _dimrename_log values ('殘留：約束', v_n, 90);

  select count(*) into v_n from pg_policies where schemaname = 'public' and pg_temp.dr_has(coalesce(qual, '') || coalesce(with_check, ''));
  insert into _dimrename_log values ('殘留：資料列安全政策（RLS）', v_n, 90);

  select count(*) into v_n from pg_attrdef d join pg_class k on k.oid = d.adrelid join pg_namespace s on s.oid = k.relnamespace
    where s.nspname = 'public' and pg_temp.dr_has(pg_get_expr(d.adbin, d.adrelid));
  insert into _dimrename_log values ('殘留：欄位預設值', v_n, 90);

  select count(*) into v_n from pg_views where schemaname = 'public' and pg_temp.dr_has(definition);
  insert into _dimrename_log values ('殘留：檢視表（view）', v_n, 90);

  select count(*) into v_n from pg_indexes where schemaname = 'public' and pg_temp.dr_has(indexdef);
  insert into _dimrename_log values ('殘留：索引', v_n, 90);

  -- 資料：jsonb／text[] 欄位
  v_n := 0;
  for r in
    select c.table_name, c.column_name
    from information_schema.columns c
    join pg_class k on k.relname = c.table_name and k.relkind = 'r'
    join pg_namespace s on s.oid = k.relnamespace and s.nspname = 'public'
    where c.table_schema = 'public'
      and (c.data_type = 'jsonb' or (c.data_type = 'ARRAY' and c.udt_name = '_text'))
      and c.table_name not like 'bak\_%' and c.table_name <> all (v_skip)
  loop
    declare v_c bigint;
    begin
      execute format('select count(*) from public.%I where pg_temp.dr_has(%I::text)', r.table_name, r.column_name) into v_c;
      v_n := v_n + v_c;
    end;
  end loop;
  insert into _dimrename_log values ('殘留：jsonb／text[] 資料欄位', v_n, 90);

  -- 參考用：自由文字欄位提到舊名稱的筆數（不改、不算殘留）
  v_n := 0;
  for r in
    select c.table_name, c.column_name
    from information_schema.columns c
    join pg_class k on k.relname = c.table_name and k.relkind = 'r'
    join pg_namespace s on s.oid = k.relnamespace and s.nspname = 'public'
    where c.table_schema = 'public' and c.data_type in ('text', 'character varying')
      and c.table_name not like 'bak\_%' and c.table_name <> all (v_skip)
  loop
    declare v_c bigint;
    begin
      execute format('select count(*) from public.%I where pg_temp.dr_has(%I)', r.table_name, r.column_name) into v_c;
      v_n := v_n + v_c;
    end;
  end loop;
  insert into _dimrename_log values ('參考：自由文字欄位提到舊名稱（不改，不算殘留）', v_n, 95);
end
$mig$;

-- ---- 結果表（只留這一張）----
select item as 項目, n as 筆數 from (
  select item, n, grp, 0 as o from _dimrename_log
  union all
  select '殘留合計（必須是 0）', coalesce(sum(n), 0), 99, 1 from _dimrename_log where grp = 90
) x
order by grp, o, item;

-- ============================================================================
-- 還原方式（萬一要退回舊名稱）：
--   1. 資料：備份表 bak_dimrename_<原表名> 是改名前的整張複製。例如：
--        update public.assessment_items a set levels = b.levels, dim_points = b.dim_points,
--               na_dims = b.na_dims, weakest_dims = b.weakest_dims
--        from public.bak_dimrename_assessment_items b where a.id = b.id;
--      （改 assessment_items／spot_inspections 的 levels 前，要先 alter table … disable trigger
--        grade3_items_levels_trg／grade3_spot_levels_trg，改完再 enable）
--   2. 函式與約束：把舊版 supabase/*_schema.sql（git 上改名前的版本）重新貼上執行即可。
--   3. 確認沒問題、不再需要時，才手動 drop table bak_dimrename_…。
-- ============================================================================
