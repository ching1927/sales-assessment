-- ============================================================
-- 業務考核系統：健檢單名單用「所有正式人員」（Supabase / Postgres）
--
-- ⚠️ 尚未在真實 Supabase 執行，待老闆同意後才執行。可重複執行（create or replace），純新增函式，
--    不動任何既有資料表與資料，不需備份表。
--
-- ---------- 規則（老闆 2026-12 決定）----------
--   健檢單分頁（checkup.html#list）的名單改成「所有正式人員」，整季都沒被登記待加強的人也會出現、能下載健檢單。
--   正式人員定義與 spot_candidates() 相同：
--     employees.status = '在職' 且 include_in_assessment 且 probation_since is null
--     且 period_status <> '考核期' 且 (hire_date is null 或（今天台北日期 - hire_date）> 90)
--   權限：客戶關係部門（cs_admin）、總公司主管（hq_viewer）、店長（store_manager）可呼叫；
--         店長只回自己門市；其他角色與沒登入一律「沒有權限」。
--   回傳：employee_id、display_name（與 checkup_roster 一致：exam_req_label(nickname, full_name)）、store_code。
--
-- ---------- 執行順序（前提：roster_schema、checkup_schema 已執行）----------
--   … → checkup_schema → 【本檔 checkup_formal_people.sql】
-- ============================================================

create or replace function public.checkup_formal_people()
returns table(employee_id text, display_name text, store_code text)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
#variable_conflict use_column
declare
  v_role text := coalesce(public.roster_my_role(), '');
  v_store text;
  v_today date := (now() at time zone 'Asia/Taipei')::date;
begin
  if v_role not in ('cs_admin', 'hq_viewer', 'store_manager') then
    raise exception '沒有權限';
  end if;
  if v_role = 'store_manager' then
    v_store := public.roster_my_store();
    if v_store is null then   -- 店長查不到自己門市時不可退成全公司名單
      raise exception '沒有權限';
    end if;
  end if;

  return query
    select e.id,
           public.exam_req_label(e.nickname, e.full_name),
           e.store_code
    from public.employees e
    where e.status = '在職'
      and e.include_in_assessment
      and e.probation_since is null
      and e.period_status <> '考核期'
      and (e.hire_date is null or (v_today - e.hire_date) > 90)
      and (v_store is null or e.store_code = v_store)
    order by e.store_code, e.id;
end;
$$;

revoke execute on function public.checkup_formal_people() from public, anon, authenticated;
grant  execute on function public.checkup_formal_people() to authenticated;

notify pgrst, 'reload schema';

-- ---------- 驗證（只有最後一張結果表會顯示）----------
select '函式 checkup_formal_people 存在（預期 1）' as 項目,
       (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname = 'public' and p.proname = 'checkup_formal_people') as 結果;
