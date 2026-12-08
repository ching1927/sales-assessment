-- ============================================================
-- 業務考核系統：異常回覆單「單據編號」＋「待討論」開關＋區經理轄區紅點與清單（Supabase / Postgres）
--
-- ⚠️ 尚未在真實 Supabase 執行，待老闆同意後才執行。規格與上線步驟：README_ticket_discuss.md。
--
-- 資料安全：本檔「只新增欄位／資料表／函式，不動既有資料」，故不需要備份表。
--   （唯一覆蓋的既有物件是 spot_badge() 函式本身；店長、客戶關係部門的算法逐字保留。
--     若要還原舊版，用 todo_reminder_schema.sql 裡的 spot_badge 定義重跑即可。）
--
-- 異常回覆單＝spot_tickets 裡 kind = '黃' 的單。
--
-- ---------- 做什麼 ----------
--   1. spot_tickets 加 ticket_no（int，可為空、唯一）：單據編號。
--        建 sequence spot_ticket_no_seq（從 1 開始），並把它設成欄位預設值，之後「新插入的列」自動取號。
--        做法是「先加欄位（無預設值）→ 再設預設值」，兩步分開，所以既有的舊單不會被回填、也不占號，ticket_no 維持 null。
--        作廢的單保留原編號（本檔沒有任何東西會改 ticket_no）。
--        備註：預設值是掛在欄位上，所以紅單（kind='紅'，功能已停用）若還有新增也會取號，沒有影響。
--        備註：sequence 取號不會因 rollback 倒退，所以編號可能有跳號（例如登記失敗那次），這是 Postgres 的正常行為。
--   2. spot_tickets 加 needs_discuss（boolean not null default false）：「待討論」開關，舊單全為 false。
--        新函式 spot_set_discuss(p_ticket_id, p_on)：只改 needs_discuss，不寫任何輔導欄位。
--          cs_admin 可操作任何一張單；store_manager 只能操作自己門市的單（別店或找不到＝同一句通用訊息）；
--          其他角色（hq_viewer、anon、沒開通帳號）一律「沒有權限」。
--          只能對「有效」的黃單操作；作廢單、紅單丟明確錯誤訊息。
--          已回填輔導（coached_on 不為空）的單也允許切換（切換不影響輔導紀錄）。
--   3. 新表 area_managers（email, store_code）：區經理對應轄區門市。主鍵 (email, store_code)，RLS 開啟，只有 cs_admin 可讀寫。
--        種子資料（email 一律小寫；11 筆）：
--          dale_yang@2motor.tw   ：中和、新莊、樹林、桃園中壢、新竹
--          sandy_huang@2motor.tw ：旗艦、南台中、太平、台南、高雄、花蓮
--        ※ 老闆說的「桃園」，資料庫門市代碼是「桃園中壢」（見 js/checkup-core.js STORE_ORDER、
--          supabase/import/gen_line_import.js STORE_FIX、checkup_schema.sql）；其餘名稱與代碼相同。
--        種子用一般 insert（on conflict do nothing）：若門市代碼不存在會因外鍵失敗、整份回復，不會默默少資料。
--   4. spot_badge() 擴充：cs_admin、store_manager 的算法逐字保留（有效且還沒回填輔導的黃單張數）；
--        hq_viewer 新增：email 在 area_managers 中 → 自己轄區門市、黃單、有效、needs_discuss = true、coached_on 為空的張數；
--        hq_viewer 不在 area_managers → 0（與原本一致）；其他角色「沒有權限」（與原本一致）。
--   5. area_discuss_rows() → table(id, ticket_no, employee_id, employee_label, store_code, issued_on, reason)
--        同上條件的單：hq_viewer 且在 area_managers 的人只看到自己轄區；cs_admin 看全部符合條件的單（不限轄區）；
--        hq_viewer 不在對應表 → 空；其他角色「沒有權限」。排序：門市、開單日、編號。
--
-- 所有新函式 security definer、set search_path = public, pg_temp；權限：revoke from public, anon；grant to authenticated。
--
-- 前提（執行順序）：… → roster → accounts → spotcheck →（todo_reminder、spot_coach_history）→（本檔）。缺什麼會用中文訊息擋下並整份回復。
-- 可重複執行：欄位 if not exists、sequence if not exists、函式 create or replace、policy 先 drop 再建、種子 on conflict do nothing。
--
-- ---------- 貼到 Supabase 執行後怎麼驗證 ----------
--   本檔最後一個結果表（SQL Editor 只顯示最後一個結果表，所以已合成一張）：
--   「項目／預期／實際／通過」共 8 列，通過欄全為「通過」即成功。
--   另可貼 ticket_discuss_verify_fake.sql（假資料，全程 rollback）跑完整行為驗證。
-- ============================================================
begin;

set local lock_timeout = '10s';

-- ---------- 0. 前置檢查 ----------
do $$
begin
  if to_regclass('public.spot_tickets') is null then
    raise exception '請先執行 spotcheck_schema.sql（缺少 spot_tickets）';
  end if;
  if to_regclass('public.stores') is null or to_regclass('public.app_users') is null then
    raise exception '請先執行 roster_schema.sql（缺少 stores／app_users）';
  end if;
  if to_regprocedure('public.roster_my_role()') is null
     or to_regprocedure('public.roster_my_store()') is null
     or to_regprocedure('public.roster_my_email()') is null then
    raise exception '請先執行 roster_schema.sql（缺少 roster_my_role／roster_my_store／roster_my_email）';
  end if;
  if to_regprocedure('public.spot_badge()') is null then
    raise exception '請先執行 todo_reminder_schema.sql（缺少 spot_badge）';
  end if;
end
$$;

-- ---------- 1. 單據編號 ticket_no ----------
create sequence if not exists public.spot_ticket_no_seq
  as integer minvalue 1 start with 1;

-- 先加欄位（沒有預設值）：舊單的 ticket_no 一律維持 null，不補號、不占號
alter table public.spot_tickets add column if not exists ticket_no int;
-- 再設預設值：只影響「之後新插入的列」，不會回填既有列
alter table public.spot_tickets alter column ticket_no set default nextval('public.spot_ticket_no_seq');

-- 唯一（多個 null 不衝突，所以舊單可以全部是 null）
create unique index if not exists spot_tickets_ticket_no_key on public.spot_tickets(ticket_no);

-- ---------- 2. 待討論開關 needs_discuss ----------
alter table public.spot_tickets add column if not exists needs_discuss boolean not null default false;

create or replace function public.spot_set_discuss(p_ticket_id uuid, p_on boolean)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_role text := coalesce(public.roster_my_role(), '');
  v_t public.spot_tickets%rowtype;
begin
  if v_role not in ('cs_admin', 'store_manager') then
    raise exception '沒有權限';
  end if;
  if p_on is null then
    raise exception '請指定要開啟或關閉待討論';
  end if;

  select * into v_t from public.spot_tickets where id = p_ticket_id for update;
  -- 店長對「找不到、別間門市」的單一律只回同一句通用訊息，不讓店長藉單號探知別間門市的單是否存在
  if v_role = 'store_manager'
     and (not found or v_t.store_code is distinct from public.roster_my_store()) then
    raise exception '找不到這張單據或沒有權限';
  end if;
  if not found then
    raise exception '找不到單據';
  end if;
  if v_t.kind <> '黃' then
    raise exception '只有異常回覆單（黃單）可以設為待討論';
  end if;
  if v_t.status <> '有效' then
    raise exception '作廢的單不能設為待討論';
  end if;

  -- 只改 needs_discuss；已回填輔導的單也允許切換，輔導欄位完全不動
  update public.spot_tickets set needs_discuss = p_on where id = p_ticket_id;
end;
$$;

-- ---------- 3. 區經理對應表 ----------
create table if not exists public.area_managers (
  email text not null check (email = lower(btrim(email)) and length(email) > 0),   -- 強制小寫
  store_code text not null references public.stores(code) on update cascade on delete cascade,
  primary key (email, store_code)
);

alter table public.area_managers enable row level security;

-- 先全收回，再只給 authenticated（實際能做什麼由 RLS 決定）；anon 完全沒有
revoke all on table public.area_managers from public, anon, authenticated;
grant select, insert, update, delete on public.area_managers to authenticated;

drop policy if exists area_managers_cs_all on public.area_managers;
create policy area_managers_cs_all on public.area_managers
  for all to authenticated
  using (public.roster_my_role() = 'cs_admin')
  with check (public.roster_my_role() = 'cs_admin');

-- 種子（11 筆）。門市代碼不存在會因外鍵整份失敗，不會默默少資料
insert into public.area_managers (email, store_code) values
  ('dale_yang@2motor.tw',   '中和'),
  ('dale_yang@2motor.tw',   '新莊'),
  ('dale_yang@2motor.tw',   '樹林'),
  ('dale_yang@2motor.tw',   '桃園中壢'),
  ('dale_yang@2motor.tw',   '新竹'),
  ('sandy_huang@2motor.tw', '旗艦'),
  ('sandy_huang@2motor.tw', '南台中'),
  ('sandy_huang@2motor.tw', '太平'),
  ('sandy_huang@2motor.tw', '台南'),
  ('sandy_huang@2motor.tw', '高雄'),
  ('sandy_huang@2motor.tw', '花蓮')
on conflict (email, store_code) do nothing;

-- ---------- 4. spot_badge：cs_admin／店長算法逐字保留，新增區經理分支 ----------
create or replace function public.spot_badge()
returns int
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_role text := coalesce(public.roster_my_role(), '');
  v_n int;
begin
  if v_role in ('cs_admin', 'store_manager') then
    select count(*)::int into v_n
      from public.spot_tickets t
      join public.employees e on e.id = t.employee_id
     where t.kind = '黃'
       and t.status = '有效'
       and t.coached_on is null
       and e.status = '在職'
       and e.include_in_assessment
       and (v_role = 'cs_admin' or t.store_code = public.roster_my_store());
  elsif v_role = 'hq_viewer' then
    -- 區經理：自己轄區、待討論、還沒回填輔導的有效黃單；不在對應表的總公司主管＝0
    select count(*)::int into v_n
      from public.spot_tickets t
      join public.employees e on e.id = t.employee_id
     where t.kind = '黃'
       and t.status = '有效'
       and t.needs_discuss
       and t.coached_on is null
       and e.status = '在職'
       and e.include_in_assessment
       and t.store_code in (select a.store_code from public.area_managers a
                             where a.email = public.roster_my_email());
  else
    raise exception '沒有權限';
  end if;
  return v_n;
end;
$$;

-- ---------- 5. 區經理待討論清單 ----------
create or replace function public.area_discuss_rows()
returns table(id uuid, ticket_no int, employee_id text, employee_label text,
              store_code text, issued_on date, reason text)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
#variable_conflict use_column
declare
  v_role text := coalesce(public.roster_my_role(), '');
begin
  if v_role not in ('cs_admin', 'hq_viewer') then
    raise exception '沒有權限';
  end if;
  return query
    select t.id, t.ticket_no, t.employee_id, t.employee_label, t.store_code, t.issued_on, t.reason
      from public.spot_tickets t
      join public.employees e on e.id = t.employee_id
     where t.kind = '黃'
       and t.status = '有效'
       and t.needs_discuss
       and t.coached_on is null
       and e.status = '在職'
       and e.include_in_assessment
       and (v_role = 'cs_admin'
            or t.store_code in (select a.store_code from public.area_managers a
                                 where a.email = public.roster_my_email()))
     order by t.store_code, t.issued_on, t.ticket_no, t.id;
end;
$$;

-- ---------- 函式權限 ----------
revoke execute on function public.spot_set_discuss(uuid, boolean) from public, anon;
revoke execute on function public.spot_badge()                    from public, anon;
revoke execute on function public.area_discuss_rows()             from public, anon;

grant execute on function public.spot_set_discuss(uuid, boolean)  to authenticated;
grant execute on function public.spot_badge()                     to authenticated;
grant execute on function public.area_discuss_rows()              to authenticated;

commit;

-- ---------- 結果表（SQL Editor 只顯示最後一個結果表，所以合成一張） ----------
select v.item as "項目", v.expected as "預期", v.actual as "實際",
       case when v.expected = v.actual then '通過' else '不通過' end as "通過"
from (values
  ('1 spot_tickets.ticket_no 欄位', '1',
     (select count(*)::text from information_schema.columns
       where table_schema = 'public' and table_name = 'spot_tickets' and column_name = 'ticket_no')),
  ('2 ticket_no 預設值取自 sequence', 'true',
     (select coalesce(bool_or(column_default like 'nextval(%spot_ticket_no_seq%'), false)::text
        from information_schema.columns
       where table_schema = 'public' and table_name = 'spot_tickets' and column_name = 'ticket_no')),
  ('3 spot_tickets.needs_discuss 欄位', '1',
     (select count(*)::text from information_schema.columns
       where table_schema = 'public' and table_name = 'spot_tickets' and column_name = 'needs_discuss')),
  ('4 函式 spot_set_discuss 存在', 'true', (to_regprocedure('public.spot_set_discuss(uuid, boolean)') is not null)::text),
  ('5 函式 area_discuss_rows 存在', 'true', (to_regprocedure('public.area_discuss_rows()') is not null)::text),
  ('6 函式 spot_badge 存在', 'true', (to_regprocedure('public.spot_badge()') is not null)::text),
  ('7 area_managers 筆數（種子 11 筆）', '11', (select count(*)::text from public.area_managers)),
  ('8 area_managers 已開 RLS', 'true',
     (select c.relrowsecurity::text from pg_class c where c.oid = 'public.area_managers'::regclass))
) as v(item, expected, actual);
