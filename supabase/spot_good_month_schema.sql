-- 【已停用（2026-12 起不再登記優良回覆）：見 spot_drop_good_schema.sql，該檔會 drop 這個函式；本檔僅留作歷史紀錄，不要再執行】
-- 人員登記狀態新增「本月優良回覆」：新函式 spot_good_month()，只新增、不動既有函式與資料表。
-- 算法：本月（台北日曆月）判定「適當」的登記筆數，按「人」算（含調店前、別間門市登記的），
--       和 spot_status 的「本月異常回覆」同一個算法與同一份人員名單範圍（客戶關係部門／總公司主管看全部，店長只看自己門市人員）。
-- 執行方式：老闆貼進 Supabase SQL Editor 執行一次。重複執行不會出錯。
begin;

create or replace function public.spot_good_month()
returns table(employee_id text, good_month int)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
#variable_conflict use_column
declare
  v_role text := coalesce(public.roster_my_role(), '');
  v_store text := public.roster_my_store();
  v_today date := (now() at time zone 'Asia/Taipei')::date;
begin
  if v_role not in ('cs_admin', 'hq_viewer', 'store_manager') then
    raise exception '沒有權限';
  end if;

  return query
    select e.id,
           (select count(*)::int
              from public.spot_inspections i
             where i.employee_id = e.id
               and i.verdict = '適當'
               and i.checked_on >= date_trunc('month', v_today::timestamp)::date
               and i.checked_on <  (date_trunc('month', v_today::timestamp) + interval '1 month')::date)
    from public.employees e
    where e.status = '在職'
      and e.include_in_assessment
      and (e.probation_since is not null
           or e.hire_date is null
           or (v_today - e.hire_date) > 90)
      and (v_role in ('cs_admin', 'hq_viewer') or e.store_code = v_store)
    order by e.id;
end;
$$;

revoke execute on function public.spot_good_month() from public, anon;
grant  execute on function public.spot_good_month() to authenticated;

commit;
