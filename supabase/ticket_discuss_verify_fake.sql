-- ============================================================
-- 業務考核系統：異常回覆單「單據編號＋待討論＋區經理紅點與清單」驗證腳本
-- （只用假資料，全程 rollback，不留任何資料）
--
-- ⚠️ 尚未在真實 Supabase 執行，待老闆同意後才執行（且必須先執行過 ticket_discuss_schema.sql）。
--
-- 怎麼跑：Supabase SQL Editor → New query → 貼上整份 → Run。
-- 做了什麼：begin 之後建立假門市 ZZ-D1／ZZ-D2／ZZ-D3、假人員 MI-98xx、假帳號（ad-xxx＋公司網域，網域用拼接產生）、
--   假的區經理對應（只對 ZZ 假門市，不碰真實種子），用 set local role ＋ request.jwt.claims 模擬各角色登入，
--   驗證：單據編號（遞增、作廢保留、紅單、唯一、舊單為 null）、spot_set_discuss 各角色與各種錯誤、
--   spot_badge（客戶關係部門／店長／區經理／不在對應表的總公司主管／其他）、area_discuss_rows 範圍、
--   area_managers 的 RLS 與種子；每項斷言記在暫存表，最後 rollback。
-- 怎麼看結果：最後一個結果＝「序號／測項／預期／實際／通過」表，第一列「總結」顯示 N/M 項通過。
-- 注意：Postgres 的 sequence 不會隨 rollback 倒退，所以本腳本結尾會把 spot_ticket_no_seq 設回開跑前的位置，
--   不會讓真實單據的編號跳號（若中途出錯沒跑到結尾，只會多跳幾號，不會重號）。
-- 舊單檢查：與本腳本無關的「套用 schema 前就存在的舊單」是以員工編號 MI-9701 的預塞單為準
--   （開發機驗證時先預塞；真實資料庫沒有這種單，該項會是 0／0 通過）。真實資料庫的舊單請看 schema 結尾結果表。
-- ============================================================

begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.area_discuss_rows()') is null
     or to_regprocedure('public.spot_set_discuss(uuid, boolean)') is null then
    raise exception '請先執行 ticket_discuss_schema.sql';
  end if;
end
$$;

create temp table vr (
  n int generated always as identity primary key,
  grp text, name text, expected text, actual text, pass boolean
);

create or replace function pg_temp.vr_eq(p_grp text, p_name text, p_expected text, p_actual text)
returns void language plpgsql as $$
begin
  insert into pg_temp.vr (grp, name, expected, actual, pass)
  values (p_grp, p_name, p_expected, coalesce(p_actual, '(null)'), p_expected is not distinct from p_actual);
end $$;

-- 以指定資料庫角色＋email 執行單一值查詢；失敗回 'ERROR: 訊息'；p_email 為 null＝沒有登入者
create or replace function pg_temp.vr_as(p_role text, p_email text, p_sql text)
returns text language plpgsql as $$
declare v_res text;
begin
  perform set_config('request.jwt.claims',
    case when p_email is null then '' else json_build_object('email', p_email, 'role', p_role)::text end, true);
  begin
    execute format('set local role %I', p_role);
    execute p_sql into v_res;
    reset role;
    return coalesce(v_res, '(null)');
  exception when others then
    reset role;
    return 'ERROR: ' || sqlerrm;
  end;
end $$;

-- 擁有者身分查單一值
create or replace function pg_temp.vr_q1(p_sql text) returns text language plpgsql as $$
declare v_res text;
begin
  execute p_sql into v_res;
  return coalesce(v_res, '(null)');
end $$;

-- 假帳號網域（用拼接，避免檔案裡出現真實信箱字串）
create or replace function pg_temp.dom() returns text language sql immutable as $$ select '@' || '2motor' || '.tw' $$;

create or replace function pg_temp.vr_u(p_email text, p_sql text) returns text language sql as $$
  select pg_temp.vr_as('authenticated', p_email, p_sql) $$;

-- 呼叫 spot_set_discuss：成功回 'ok'，失敗回 'ERROR: 訊息'
create or replace function pg_temp.vr_sd(p_email text, p_id uuid, p_on text) returns text language sql as $$
  select pg_temp.vr_u(p_email,
    format($q$select 'ok' from (select public.spot_set_discuss(%L::uuid, %s::boolean)) s$q$, p_id::text, p_on)) $$;

create or replace function pg_temp.vr_badge(p_email text) returns text language sql as $$
  select pg_temp.vr_u(p_email, 'select public.spot_badge()::text') $$;

-- 只看假門市（ZZ-D%）的區經理清單：「編號:員工」逗號串
create or replace function pg_temp.vr_area(p_email text) returns text language sql as $$
  select pg_temp.vr_u(p_email,
    $q$select coalesce(string_agg(employee_id, ',' order by employee_id), '(空)')
         from public.area_discuss_rows() where store_code like 'ZZ-D%'$q$) $$;

-- 一張黃單（含來源抽查），擁有者身分；回傳黃單 id
create or replace function pg_temp.vr_yl(p_emp text, p_store text, p_issued date, p_status text, p_coached boolean, p_discuss boolean)
returns uuid language plpgsql as $$
declare v_i uuid; v_t uuid;
begin
  insert into public.spot_inspections
    (employee_id, employee_label, store_code, checked_on, message, levels, total_score, verdict, reason, examiner_email)
  values (p_emp, '假員' || right(p_emp, 4), p_store, p_issued, 'https://example.test/line', '{}'::jsonb, 50, '不適當', '假原因', ('ad-cs' || pg_temp.dom()))
  returning id into v_i;
  insert into public.spot_tickets
    (kind, employee_id, employee_label, store_code, inspection_id, reason, issued_on, status,
     void_reason, voided_by, voided_at, coached_on, coach_note, coached_by, coached_at, needs_discuss)
  values ('黃', p_emp, '假員' || right(p_emp, 4), p_store, v_i, '假' || p_emp, p_issued, p_status,
          case when p_status = '作廢' then '假作廢' end,
          case when p_status = '作廢' then ('ad-cs' || pg_temp.dom()) end,
          case when p_status = '作廢' then now() end,
          case when p_coached then p_issued end,
          case when p_coached then '假輔導' end,
          case when p_coached then ('ad-sm1' || pg_temp.dom()) end,
          case when p_coached then now() end,
          p_discuss)
  returning id into v_t;
  return v_t;
end $$;

-- ---------- 記下 sequence 開跑前位置（結尾還原） ----------
create temp table vr_seq as
  select last_value, is_called,
         (case when is_called then last_value else last_value - 1 end) as base
    from public.spot_ticket_no_seq;

-- ---------- 假資料 ----------
do $$
begin
  insert into public.stores (code, name) values
    ('ZZ-D1', 'ZZ討論甲店'), ('ZZ-D2', 'ZZ討論乙店'), ('ZZ-D3', 'ZZ討論丙店');
  insert into public.app_users (email, role, store_code) values
    (('ad-cs'  || pg_temp.dom()), 'cs_admin', null),
    (('ad-hq1' || pg_temp.dom()), 'hq_viewer', null),   -- 在 area_managers（轄 ZZ-D1、ZZ-D2）
    (('ad-hq2' || pg_temp.dom()), 'hq_viewer', null),   -- 不在 area_managers
    (('ad-sm1' || pg_temp.dom()), 'store_manager', 'ZZ-D1'),
    (('ad-sm2' || pg_temp.dom()), 'store_manager', 'ZZ-D2'),
    (('ad-sm3' || pg_temp.dom()), 'store_manager', 'ZZ-D3');
  insert into public.area_managers (email, store_code) values
    (('ad-hq1' || pg_temp.dom()), 'ZZ-D1'),
    (('ad-hq1' || pg_temp.dom()), 'ZZ-D2');
end $$;

insert into public.employees (id, nickname, store_code, job_title, hire_date, status, include_in_assessment, period_status) values
  ('MI-9801', '假員9801', 'ZZ-D1', '業務', current_date - 300, '在職', true, '已上線'),
  ('MI-9802', '假員9802', 'ZZ-D1', '業務', current_date - 300, '在職', true, '已上線'),
  ('MI-9803', '假員9803', 'ZZ-D1', '業務', current_date - 300, '在職', true, '已上線'),
  ('MI-9804', '假員9804', 'ZZ-D1', '業務', current_date - 300, '在職', true, '已上線'),
  ('MI-9805', '假員9805', 'ZZ-D2', '業務', current_date - 300, '在職', true, '已上線'),
  ('MI-9806', '假員9806', 'ZZ-D3', '業務', current_date - 300, '在職', true, '已上線'),
  ('MI-9807', '假員9807', 'ZZ-D1', '業務', current_date - 300, '在職', true, '已上線'),
  ('MI-9808', '假員9808', 'ZZ-D1', '業務', current_date - 300, '在職', true, '已上線');

create temp table vr_ids (k text primary key, id uuid);
-- y1：甲店、待討論、未輔導        y2：甲店、不待討論、未輔導   y3：甲店、待討論、已輔導
-- y4：甲店、作廢（待討論旗標硬塞）   y5：乙店、待討論、未輔導     y6：丙店、待討論、未輔導
-- y7：甲店、不待討論、未輔導（編號與作廢測試用）  r1：甲店紅單
insert into vr_ids values
  ('y1', pg_temp.vr_yl('MI-9801', 'ZZ-D1', current_date - 3, '有效', false, true)),
  ('y2', pg_temp.vr_yl('MI-9802', 'ZZ-D1', current_date - 2, '有效', false, false)),
  ('y3', pg_temp.vr_yl('MI-9803', 'ZZ-D1', current_date - 4, '有效', true,  true)),
  ('y4', pg_temp.vr_yl('MI-9804', 'ZZ-D1', current_date - 5, '作廢', false, true)),
  ('y5', pg_temp.vr_yl('MI-9805', 'ZZ-D2', current_date - 1, '有效', false, true)),
  ('y6', pg_temp.vr_yl('MI-9806', 'ZZ-D3', current_date - 1, '有效', false, true)),
  ('y7', pg_temp.vr_yl('MI-9807', 'ZZ-D1', current_date - 1, '有效', false, false));
insert into public.spot_tickets (kind, employee_id, employee_label, store_code, source_ticket_ids, reason, issued_on)
  values ('紅', 'MI-9808', '假員9808', 'ZZ-D1', '{}'::uuid[], '假紅單', current_date);
insert into vr_ids select 'r1', id from public.spot_tickets where employee_id = 'MI-9808' and kind = '紅';

create or replace function pg_temp.tid(p_k text) returns uuid language sql as $$ select id from pg_temp.vr_ids where k = p_k $$;

-- ============================================================
-- 一 單據編號
-- ============================================================
select pg_temp.vr_eq('一 編號', '套用前就存在的舊單（預塞 MI-9701）ticket_no 全為 null（有編號的筆數）', '0',
  (select count(*) filter (where ticket_no is not null)::text from public.spot_tickets where employee_id = 'MI-9701'));
select pg_temp.vr_eq('一 編號', '舊單 needs_discuss 全為 false（為 true 的筆數）', '0',
  (select count(*) filter (where needs_discuss)::text from public.spot_tickets where employee_id = 'MI-9701'));
select pg_temp.vr_eq('一 編號', '新單從 base+1 起連續遞增（y1）', ((select base from vr_seq) + 1)::text,
  (select ticket_no::text from public.spot_tickets where id = pg_temp.tid('y1')));
select pg_temp.vr_eq('一 編號', '新單連續遞增（y1..y7 依插入順序為 +1..+7，紅單 r1 排第 8）',
  (select string_agg(((select base from vr_seq) + g)::text, ',' order by g) from generate_series(1, 8) g),
  (select string_agg(t.ticket_no::text, ',' order by t.ticket_no)
     from public.spot_tickets t where t.id in (select id from vr_ids)));
select pg_temp.vr_eq('一 編號', '紅單也會取號（預設值掛在欄位上，無影響）', ((select base from vr_seq) + 8)::text,
  (select ticket_no::text from public.spot_tickets where id = pg_temp.tid('r1')));
select pg_temp.vr_eq('一 編號', '作廢的單（y4）保留原編號', ((select base from vr_seq) + 4)::text,
  (select ticket_no::text from public.spot_tickets where id = pg_temp.tid('y4')));

-- 作廢既有單（y7）走正式函式，編號不變
select pg_temp.vr_eq('一 編號', 'cs_admin 作廢 y7 成功', 'ok',
  pg_temp.vr_u(('ad-cs' || pg_temp.dom()),
    format($q$select 'ok' from (select public.spot_void_ticket(%L::uuid, '假作廢原因')) s$q$, pg_temp.tid('y7')::text)));
select pg_temp.vr_eq('一 編號', '作廢後 y7 編號不變且狀態為作廢', ((select base from vr_seq) + 7)::text || '/作廢',
  (select ticket_no::text || '/' || status from public.spot_tickets where id = pg_temp.tid('y7')));

do $$
declare v text;
begin
  begin
    update public.spot_tickets set ticket_no = (select ticket_no from public.spot_tickets where id = pg_temp.tid('y1'))
     where id = pg_temp.tid('y2');
    v := '沒有被擋';
  exception when unique_violation then
    v := '被擋（唯一）';
  end;
  perform pg_temp.vr_eq('一 編號', '編號唯一：重複編號被擋', '被擋（唯一）', v);
end $$;
update public.spot_tickets set ticket_no = null where id in (pg_temp.tid('y2'), pg_temp.tid('y3'));
select pg_temp.vr_eq('一 編號', '編號可為 null、可多筆（舊單形態）：把 y2、y3 設為 null 成功', '2',
  (select count(*)::text from public.spot_tickets where id in (pg_temp.tid('y2'), pg_temp.tid('y3')) and ticket_no is null));
-- 把 y2、y3 的編號還原（不影響後面測試）
update public.spot_tickets t set ticket_no = (select base from vr_seq) + case t.id when pg_temp.tid('y2') then 2 else 3 end
 where t.id in (pg_temp.tid('y2'), pg_temp.tid('y3'));
select pg_temp.vr_eq('一 編號', '欄位預設值是 nextval、needs_discuss 預設 false', 'true/false',
  (select (c.column_default like 'nextval(%spot_ticket_no_seq%')::text from information_schema.columns c
    where c.table_schema = 'public' and c.table_name = 'spot_tickets' and c.column_name = 'ticket_no')
  || '/' ||
  (select (c.column_default)::text from information_schema.columns c
    where c.table_schema = 'public' and c.table_name = 'spot_tickets' and c.column_name = 'needs_discuss'));
select pg_temp.vr_eq('一 編號', '新插入的單 needs_discuss 預設 false（y2）', 'false',
  (select needs_discuss::text from public.spot_tickets where id = pg_temp.tid('y2')));

-- ============================================================
-- 二 spot_set_discuss
-- ============================================================
-- 先快照 y3（已輔導單）的所有欄位（排除 needs_discuss），之後比對只改了 needs_discuss
create temp table vr_snap as
  select id, md5((to_jsonb(t) - 'needs_discuss')::text) as h from public.spot_tickets t
   where id in (select id from vr_ids);

select pg_temp.vr_eq('二 開關', 'cs_admin 對 y2 開啟成功', 'ok', pg_temp.vr_sd(('ad-cs' || pg_temp.dom()), pg_temp.tid('y2'), 'true'));
select pg_temp.vr_eq('二 開關', 'y2 needs_discuss 變 true', 'true',
  (select needs_discuss::text from public.spot_tickets where id = pg_temp.tid('y2')));
select pg_temp.vr_eq('二 開關', 'cs_admin 對 y2 關閉成功', 'ok', pg_temp.vr_sd(('ad-cs' || pg_temp.dom()), pg_temp.tid('y2'), 'false'));
select pg_temp.vr_eq('二 開關', 'y2 needs_discuss 回 false', 'false',
  (select needs_discuss::text from public.spot_tickets where id = pg_temp.tid('y2')));
select pg_temp.vr_eq('二 開關', 'cs_admin 可操作別店的單（y6 丙店）關閉', 'ok', pg_temp.vr_sd(('ad-cs' || pg_temp.dom()), pg_temp.tid('y6'), 'false'));
select pg_temp.vr_eq('二 開關', 'cs_admin 把 y6 再開回來', 'ok', pg_temp.vr_sd(('ad-cs' || pg_temp.dom()), pg_temp.tid('y6'), 'true'));
select pg_temp.vr_eq('二 開關', '店長 sm1 對自己門市的 y2 開啟成功', 'ok', pg_temp.vr_sd(('ad-sm1' || pg_temp.dom()), pg_temp.tid('y2'), 'true'));
select pg_temp.vr_eq('二 開關', '店長 sm1 對自己門市的 y2 關閉成功', 'ok', pg_temp.vr_sd(('ad-sm1' || pg_temp.dom()), pg_temp.tid('y2'), 'false'));
select pg_temp.vr_eq('二 開關', '店長 sm1 跨店（乙店 y5）被拒（通用訊息）', 'ERROR: 找不到這張單據或沒有權限',
  pg_temp.vr_sd(('ad-sm1' || pg_temp.dom()), pg_temp.tid('y5'), 'false'));
select pg_temp.vr_eq('二 開關', '店長 sm1 跨店（丙店 y6）被拒', 'ERROR: 找不到這張單據或沒有權限',
  pg_temp.vr_sd(('ad-sm1' || pg_temp.dom()), pg_temp.tid('y6'), 'false'));
select pg_temp.vr_eq('二 開關', '店長跨店被拒後 y5 沒被改動', 'true',
  (select needs_discuss::text from public.spot_tickets where id = pg_temp.tid('y5')));
select pg_temp.vr_eq('二 開關', '店長對不存在的單 id：與跨店同一句通用訊息', 'ERROR: 找不到這張單據或沒有權限',
  pg_temp.vr_sd(('ad-sm1' || pg_temp.dom()), '00000000-0000-0000-0000-000000000000'::uuid, 'true'));
select pg_temp.vr_eq('二 開關', 'cs_admin 對不存在的單 id：找不到單據', 'ERROR: 找不到單據',
  pg_temp.vr_sd(('ad-cs' || pg_temp.dom()), '00000000-0000-0000-0000-000000000000'::uuid, 'true'));
select pg_temp.vr_eq('二 開關', '總公司主管（hq_viewer）被拒', 'ERROR: 沒有權限', pg_temp.vr_sd(('ad-hq1' || pg_temp.dom()), pg_temp.tid('y1'), 'false'));
select pg_temp.vr_eq('二 開關', '有登入但沒開通帳號被拒', 'ERROR: 沒有權限', pg_temp.vr_sd(('ad-nobody' || pg_temp.dom()), pg_temp.tid('y1'), 'false'));
select pg_temp.vr_eq('二 開關', '未登入（anon）被拒（沒有執行權限）', 'true',
  (pg_temp.vr_as('anon', null, format($q$select public.spot_set_discuss(%L::uuid, true)::text$q$, pg_temp.tid('y1')::text))
     like 'ERROR: permission denied%')::text);
select pg_temp.vr_eq('二 開關', '作廢單（y4）被擋：明確訊息（cs_admin）', 'ERROR: 作廢的單不能設為待討論',
  pg_temp.vr_sd(('ad-cs' || pg_temp.dom()), pg_temp.tid('y4'), 'true'));
select pg_temp.vr_eq('二 開關', '作廢單（y4）被擋：明確訊息（店長）', 'ERROR: 作廢的單不能設為待討論',
  pg_temp.vr_sd(('ad-sm1' || pg_temp.dom()), pg_temp.tid('y4'), 'false'));
select pg_temp.vr_eq('二 開關', '紅單（r1）被擋：明確訊息', 'ERROR: 只有異常回覆單（黃單）可以設為待討論',
  pg_temp.vr_sd(('ad-cs' || pg_temp.dom()), pg_temp.tid('r1'), 'true'));
select pg_temp.vr_eq('二 開關', 'p_on 為 null 被擋', 'ERROR: 請指定要開啟或關閉待討論',
  pg_temp.vr_u(('ad-cs' || pg_temp.dom()),
    format($q$select 'ok' from (select public.spot_set_discuss(%L::uuid, null)) s$q$, pg_temp.tid('y1')::text)));
-- 已回填輔導的單（y3）允許切換，輔導欄位不動
select pg_temp.vr_eq('二 開關', '已回填輔導的單（y3）cs_admin 可關閉', 'ok', pg_temp.vr_sd(('ad-cs' || pg_temp.dom()), pg_temp.tid('y3'), 'false'));
select pg_temp.vr_eq('二 開關', '已回填輔導的單（y3）needs_discuss 變 false', 'false',
  (select needs_discuss::text from public.spot_tickets where id = pg_temp.tid('y3')));
select pg_temp.vr_eq('二 開關', '已回填輔導的單（y3）店長可再開啟', 'ok', pg_temp.vr_sd(('ad-sm1' || pg_temp.dom()), pg_temp.tid('y3'), 'true'));
select pg_temp.vr_eq('二 開關', '已回填輔導的單（y3）輔導欄位完全沒被動到', 'true/假輔導',
  (select ((t.coached_on is not null and t.coached_by is not null and t.coached_at is not null)::text || '/' || t.coach_note)
     from public.spot_tickets t where t.id = pg_temp.tid('y3')));
select pg_temp.vr_eq('二 開關', '全部操作後，除 needs_discuss 外所有欄位（含輔導欄位、編號）都沒變（變動筆數）', '0',
  (select count(*)::text from public.spot_tickets t join vr_snap s on s.id = t.id
    where md5((to_jsonb(t) - 'needs_discuss')::text) <> s.h));
-- 還原 y3 = true（與初始相同）；y2 目前 false；y1 true
select pg_temp.vr_eq('二 開關', '開關操作不產生輔導版本（spot_ticket_coach_versions 對 y1/y2 無資料）', '0',
  (select count(*)::text from public.spot_ticket_coach_versions where ticket_id in (pg_temp.tid('y1'), pg_temp.tid('y2'))));

-- ============================================================
-- 三 spot_badge
-- ============================================================
-- 目前待討論＋有效＋未輔導：y1(甲)、y5(乙)、y6(丙)；y3 已輔導、y4 作廢、y2 關
select pg_temp.vr_eq('三 紅點', 'cs_admin：算法不變（有效＋未輔導＋在職納入考核的黃單張數）',
  (select count(*)::text from public.spot_tickets t join public.employees e on e.id = t.employee_id
    where t.kind = '黃' and t.status = '有效' and t.coached_on is null and e.status = '在職' and e.include_in_assessment),
  pg_temp.vr_badge(('ad-cs' || pg_temp.dom())));
select pg_temp.vr_eq('三 紅點', '店長 sm1（甲店）：y1、y2 ＝ 2（y3 已輔導、y4 作廢不算；與待討論無關）', '2', pg_temp.vr_badge(('ad-sm1' || pg_temp.dom())));
select pg_temp.vr_eq('三 紅點', '店長 sm2（乙店）：y5 ＝ 1', '1', pg_temp.vr_badge(('ad-sm2' || pg_temp.dom())));
select pg_temp.vr_eq('三 紅點', '店長 sm3（丙店）：y6 ＝ 1', '1', pg_temp.vr_badge(('ad-sm3' || pg_temp.dom())));
select pg_temp.vr_eq('三 紅點', '區經理 hq1（轄甲、乙）：y1＋y5 ＝ 2（y6 丙店、y3 已輔導、y4 作廢、y2 未待討論都不算）', '2',
  pg_temp.vr_badge(('ad-hq1' || pg_temp.dom())));
select pg_temp.vr_eq('三 紅點', '不在對應表的總公司主管 hq2：0', '0', pg_temp.vr_badge(('ad-hq2' || pg_temp.dom())));
select pg_temp.vr_eq('三 紅點', '有登入但沒開通帳號：沒有權限', 'ERROR: 沒有權限', pg_temp.vr_badge(('ad-nobody' || pg_temp.dom())));
select pg_temp.vr_eq('三 紅點', '未登入（anon）：沒有執行權限', 'true',
  (pg_temp.vr_as('anon', null, 'select public.spot_badge()::text') like 'ERROR: permission denied%')::text);
-- 變動後即時反映
do $$ begin perform pg_temp.vr_sd(('ad-cs' || pg_temp.dom()), pg_temp.tid('y2'), 'true'); end $$;
select pg_temp.vr_eq('三 紅點', 'cs 把 y2 開待討論 → hq1 變 3', '3', pg_temp.vr_badge(('ad-hq1' || pg_temp.dom())));
select pg_temp.vr_eq('三 紅點', '待討論開關不影響店長紅點（sm1 仍 2）', '2', pg_temp.vr_badge(('ad-sm1' || pg_temp.dom())));
-- 店長回填輔導 y1 → hq1 少一張
select pg_temp.vr_eq('三 紅點', '店長 sm1 回填 y1 輔導成功', 'ok',
  pg_temp.vr_u(('ad-sm1' || pg_temp.dom()),
    format($q$select 'ok' from (select public.spot_coach(%L::uuid, current_date, '假輔導備註')) s$q$, pg_temp.tid('y1')::text)));
select pg_temp.vr_eq('三 紅點', 'y1 回填輔導後 hq1 變 2（y2＋y5）', '2', pg_temp.vr_badge(('ad-hq1' || pg_temp.dom())));
select pg_temp.vr_eq('三 紅點', 'y1 回填輔導後 sm1 變 1（y2）', '1', pg_temp.vr_badge(('ad-sm1' || pg_temp.dom())));
-- 把 y1 的輔導清掉還原（擁有者直接改，只為後面範圍測試）
update public.spot_tickets set coached_on = null, coach_note = null, coached_by = null, coached_at = null
 where id = pg_temp.tid('y1');
select pg_temp.vr_eq('三 紅點', '把 y2 關掉再把 y1 輔導還原後 hq1 又是 3（y1、y2、y5）', '3', pg_temp.vr_badge(('ad-hq1' || pg_temp.dom())));
do $$ begin perform pg_temp.vr_sd(('ad-cs' || pg_temp.dom()), pg_temp.tid('y2'), 'false'); end $$;
select pg_temp.vr_eq('三 紅點', 'y2 再關掉 → hq1 回 2', '2', pg_temp.vr_badge(('ad-hq1' || pg_temp.dom())));
-- 區經理轄區增減
delete from public.area_managers where email = ('ad-hq1' || pg_temp.dom()) and store_code = 'ZZ-D2';
select pg_temp.vr_eq('三 紅點', '轄區拿掉乙店 → hq1 只剩 y1 ＝ 1', '1', pg_temp.vr_badge(('ad-hq1' || pg_temp.dom())));
insert into public.area_managers (email, store_code) values (('ad-hq1' || pg_temp.dom()), 'ZZ-D2');
select pg_temp.vr_eq('三 紅點', '轄區加回乙店 → hq1 回 2', '2', pg_temp.vr_badge(('ad-hq1' || pg_temp.dom())));

-- ============================================================
-- 四 area_discuss_rows
-- ============================================================
select pg_temp.vr_eq('四 清單', '區經理 hq1：只看到轄區（甲、乙）的 y1、y5', 'MI-9801,MI-9805', pg_temp.vr_area(('ad-hq1' || pg_temp.dom())));
select pg_temp.vr_eq('四 清單', '不在對應表的 hq2：空', '(空)', pg_temp.vr_area(('ad-hq2' || pg_temp.dom())));
select pg_temp.vr_eq('四 清單', 'cs_admin：看全部符合條件的單（不限轄區，含丙店 y6）', 'MI-9801,MI-9805,MI-9806',
  pg_temp.vr_area(('ad-cs' || pg_temp.dom())));
select pg_temp.vr_eq('四 清單', '店長：沒有權限', 'ERROR: 沒有權限', pg_temp.vr_area(('ad-sm1' || pg_temp.dom())));
select pg_temp.vr_eq('四 清單', '有登入但沒開通帳號：沒有權限', 'ERROR: 沒有權限', pg_temp.vr_area(('ad-nobody' || pg_temp.dom())));
select pg_temp.vr_eq('四 清單', '未登入（anon）：沒有執行權限', 'true',
  (pg_temp.vr_as('anon', null, 'select count(*)::text from public.area_discuss_rows()') like 'ERROR: permission denied%')::text);
select pg_temp.vr_eq('四 清單', '清單欄位', 'TABLE(id uuid, ticket_no integer, employee_id text, employee_label text, store_code text, issued_on date, reason text)',
  pg_get_function_result('public.area_discuss_rows()'::regprocedure));
select pg_temp.vr_eq('四 清單', 'hq1 的 y1 那列內容正確（編號／員工／門市／開單日／原因）',
  ((select base from vr_seq) + 1)::text || '|MI-9801|假員9801|ZZ-D1|' || (current_date - 3)::text || '|假MI-9801',
  pg_temp.vr_u(('ad-hq1' || pg_temp.dom()),
    $q$select ticket_no::text || '|' || employee_id || '|' || employee_label || '|' || store_code || '|' || issued_on::text || '|' || reason
         from public.area_discuss_rows() where employee_id = 'MI-9801'$q$));
select pg_temp.vr_eq('四 清單', '作廢（y4）與已輔導（y3）不出現在 cs_admin 清單', '0',
  pg_temp.vr_u(('ad-cs' || pg_temp.dom()),
    $q$select count(*)::text from public.area_discuss_rows() where employee_id in ('MI-9803', 'MI-9804')$q$));
select pg_temp.vr_eq('四 清單', '清單依門市、開單日排序（cs_admin 甲店→乙店→丙店）', 'ZZ-D1,ZZ-D2,ZZ-D3',
  pg_temp.vr_u(('ad-cs' || pg_temp.dom()),
    $q$select string_agg(store_code, ',') from (select store_code from public.area_discuss_rows() where store_code like 'ZZ-D%') s$q$));

-- ============================================================
-- 四之二 離職／不納入考核者的待討論單不計入（區經理與 cs_admin 清單、區經理紅點）
-- ============================================================
insert into public.employees (id, nickname, store_code, job_title, hire_date, status, include_in_assessment, period_status) values
  ('MI-9811', '假員9811', 'ZZ-D1', '業務', current_date - 300, '離職', true,  '已上線'),
  ('MI-9812', '假員9812', 'ZZ-D1', '業務', current_date - 300, '在職', false, '已上線'),
  ('MI-9813', '假員9813', 'ZZ-D1', '業務', current_date - 300, '在職', true,  '已上線');
insert into vr_ids values
  ('z1', pg_temp.vr_yl('MI-9811', 'ZZ-D1', current_date - 1, '有效', false, true)),
  ('z2', pg_temp.vr_yl('MI-9812', 'ZZ-D1', current_date - 1, '有效', false, true)),
  ('z3', pg_temp.vr_yl('MI-9813', 'ZZ-D1', current_date - 1, '有效', false, true));
select pg_temp.vr_eq('四之二 在職過濾', '區經理 hq1 紅點：離職(z1)、不納入考核(z2)不計，在職納入(z3)計入 ＝ y1＋y5＋z3 ＝ 3', '3',
  pg_temp.vr_badge(('ad-hq1' || pg_temp.dom())));
select pg_temp.vr_eq('四之二 在職過濾', '區經理 hq1 清單：不含離職 MI-9811、不納入 MI-9812，含在職納入 MI-9813', 'MI-9801,MI-9805,MI-9813',
  pg_temp.vr_area(('ad-hq1' || pg_temp.dom())));
select pg_temp.vr_eq('四之二 在職過濾', 'cs_admin 清單同樣套用（不含 MI-9811、MI-9812，含 MI-9813）', 'MI-9801,MI-9805,MI-9806,MI-9813',
  pg_temp.vr_area(('ad-cs' || pg_temp.dom())));
update public.employees set status = '在職' where id = 'MI-9811';
select pg_temp.vr_eq('四之二 在職過濾', '離職者改回在職後，其待討論單回到 hq1 紅點 ＝ 4', '4', pg_temp.vr_badge(('ad-hq1' || pg_temp.dom())));
update public.employees set status = '離職' where id = 'MI-9811';
update public.employees set include_in_assessment = true where id = 'MI-9812';
select pg_temp.vr_eq('四之二 在職過濾', '不納入考核者改為納入後，其待討論單回到 hq1 清單', 'MI-9801,MI-9805,MI-9812,MI-9813',
  pg_temp.vr_area(('ad-hq1' || pg_temp.dom())));
update public.employees set include_in_assessment = false where id = 'MI-9812';
-- 清掉這批單，不影響後面測試
delete from public.spot_tickets where id in (pg_temp.tid('z1'), pg_temp.tid('z2'), pg_temp.tid('z3'));

-- ============================================================
-- 五 area_managers 資料表（RLS、種子）
-- ============================================================
select pg_temp.vr_eq('五 對應表', 'cs_admin 讀到假資料 2 筆', '2',
  pg_temp.vr_u(('ad-cs' || pg_temp.dom()), $q$select count(*)::text from public.area_managers where store_code like 'ZZ-D%'$q$));
select pg_temp.vr_eq('五 對應表', '總公司主管讀不到（RLS 過濾為 0 筆）', '0',
  pg_temp.vr_u(('ad-hq1' || pg_temp.dom()), $q$select count(*)::text from public.area_managers$q$));
select pg_temp.vr_eq('五 對應表', '店長讀不到（0 筆）', '0',
  pg_temp.vr_u(('ad-sm1' || pg_temp.dom()), $q$select count(*)::text from public.area_managers$q$));
select pg_temp.vr_eq('五 對應表', 'anon 沒有讀取權限', 'true',
  (pg_temp.vr_as('anon', null, 'select count(*)::text from public.area_managers') like 'ERROR: permission denied%')::text);
select pg_temp.vr_eq('五 對應表', 'cs_admin 可新增', '1',
  pg_temp.vr_u(('ad-cs' || pg_temp.dom()),
    $q$with i as (insert into public.area_managers (email, store_code) values ('ad-hq2@x.test', 'ZZ-D3') returning 1) select count(*)::text from i$q$));
select pg_temp.vr_eq('五 對應表', 'cs_admin 可刪除', '1',
  pg_temp.vr_u(('ad-cs' || pg_temp.dom()),
    $q$with d as (delete from public.area_managers where email = 'ad-hq2@x.test' returning 1) select count(*)::text from d$q$));
select pg_temp.vr_eq('五 對應表', '總公司主管不能新增（RLS）', 'true',
  (pg_temp.vr_u(('ad-hq1' || pg_temp.dom()),
    $q$insert into public.area_managers (email, store_code) values ('ad-x@x.test', 'ZZ-D3')$q$)
   like 'ERROR: new row violates row-level security%')::text);
select pg_temp.vr_eq('五 對應表', '店長不能新增（RLS）', 'true',
  (pg_temp.vr_u(('ad-sm1' || pg_temp.dom()),
    $q$insert into public.area_managers (email, store_code) values ('ad-x@x.test', 'ZZ-D1')$q$)
   like 'ERROR: new row violates row-level security%')::text);
do $$ begin perform pg_temp.vr_u(('ad-hq1' || pg_temp.dom()), 'delete from public.area_managers'); end $$;
select pg_temp.vr_eq('五 對應表', '總公司主管嘗試刪除後假資料仍 2 筆', '2',
  (select count(*)::text from public.area_managers where store_code like 'ZZ-D%'));
select pg_temp.vr_eq('五 對應表', 'anon 不能新增', 'true',
  (pg_temp.vr_as('anon', null, $q$insert into public.area_managers (email, store_code) values ('ad-x@x.test', 'ZZ-D1')$q$)
   like 'ERROR: permission denied%')::text);
select pg_temp.vr_eq('五 對應表', 'email 必須小寫（大寫被擋）', 'true',
  (pg_temp.vr_u(('ad-cs' || pg_temp.dom()),
    $q$insert into public.area_managers (email, store_code) values ('AD-X@x.test', 'ZZ-D1')$q$)
   like 'ERROR: new row for relation "area_managers" violates check constraint%')::text);
select pg_temp.vr_eq('五 對應表', '門市代碼必須存在（外鍵）', 'true',
  (pg_temp.vr_u(('ad-cs' || pg_temp.dom()),
    $q$insert into public.area_managers (email, store_code) values ('ad-x@x.test', 'ZZ-沒有這家')$q$)
   like 'ERROR: insert or update on table "area_managers" violates foreign key constraint%')::text);
select pg_temp.vr_eq('五 對應表', '主鍵 (email, store_code) 不可重複', 'true',
  (pg_temp.vr_u(('ad-cs' || pg_temp.dom()),
    format($q$insert into public.area_managers (email, store_code) values (%L, 'ZZ-D1')$q$, 'ad-hq1' || pg_temp.dom()))
   like 'ERROR: duplicate key value violates unique constraint%')::text);
select pg_temp.vr_eq('五 對應表', '資料表已開 RLS', 'true',
  (select c.relrowsecurity::text from pg_class c where c.oid = 'public.area_managers'::regclass));
-- 種子（真實門市代碼；開發機驗證前由跑法腳本先建門市）
select pg_temp.vr_eq('五 種子', '種子共 11 筆（dale 5 ＋ sandy 6，email 皆小寫）', '5/6',
  (select count(*) filter (where email = 'dale_yang@2motor.tw')::text || '/' ||
          count(*) filter (where email = 'sandy_huang@2motor.tw')::text
     from public.area_managers));
select pg_temp.vr_eq('五 種子', 'dale 轄中和、新莊、樹林、桃園中壢、新竹', '5',
  (select count(*)::text from public.area_managers
    where email = 'dale_yang@2motor.tw' and store_code in ('中和', '新莊', '樹林', '桃園中壢', '新竹')));
select pg_temp.vr_eq('五 種子', 'sandy 轄旗艦、南台中、太平、台南、高雄、花蓮', '6',
  (select count(*)::text from public.area_managers
    where email = 'sandy_huang@2motor.tw' and store_code in ('旗艦', '南台中', '太平', '台南', '高雄', '花蓮')));

-- ============================================================
-- 六 權限與簽名
-- ============================================================
select pg_temp.vr_eq('六 權限', 'spot_set_discuss／area_discuss_rows／spot_badge：anon 不可執行', 'false/false/false',
  has_function_privilege('anon', 'public.spot_set_discuss(uuid, boolean)', 'execute')::text || '/' ||
  has_function_privilege('anon', 'public.area_discuss_rows()', 'execute')::text || '/' ||
  has_function_privilege('anon', 'public.spot_badge()', 'execute')::text);
select pg_temp.vr_eq('六 權限', 'spot_set_discuss／area_discuss_rows／spot_badge：authenticated 可執行', 'true/true/true',
  has_function_privilege('authenticated', 'public.spot_set_discuss(uuid, boolean)', 'execute')::text || '/' ||
  has_function_privilege('authenticated', 'public.area_discuss_rows()', 'execute')::text || '/' ||
  has_function_privilege('authenticated', 'public.spot_badge()', 'execute')::text);
select pg_temp.vr_eq('六 權限', '三個函式都是 security definer 且 search_path = public, pg_temp', '3',
  (select count(*)::text from pg_proc p
    where p.oid in ('public.spot_set_discuss(uuid, boolean)'::regprocedure, 'public.area_discuss_rows()'::regprocedure, 'public.spot_badge()'::regprocedure)
      and p.prosecdef and p.proconfig @> array['search_path=public, pg_temp']));
select pg_temp.vr_eq('六 權限', 'spot_badge 回傳型別仍是 integer', 'integer',
  pg_get_function_result('public.spot_badge()'::regprocedure));
select pg_temp.vr_eq('六 權限', 'authenticated 直接 update spot_tickets 仍被拒（待討論只能走函式）', 'true',
  (pg_temp.vr_u(('ad-cs' || pg_temp.dom()), $q$update public.spot_tickets set needs_discuss = true$q$)
   like 'ERROR: permission denied%')::text);

-- ---------- 還原 sequence 位置（不讓驗證消耗真實編號） ----------
select setval('public.spot_ticket_no_seq', (select last_value from vr_seq), (select is_called from vr_seq));

-- ---------- 輸出結果 ----------
do $$
declare
  v_total int; v_ok int; v_rows text;
begin
  select count(*), count(*) filter (where pass) into v_total, v_ok from pg_temp.vr;
  select string_agg(
           format('(%s, %L, %L, %L, %L)', n, grp || '｜' || name, coalesce(expected, ''), coalesce(actual, '(null)'),
                  case when pass then '通過' else '失敗' end),
           ', ' order by n)
    into v_rows from pg_temp.vr;
  begin execute 'deallocate ticket_discuss_vr_out'; exception when others then null; end;
  execute 'prepare ticket_discuss_vr_out as select * from (values (0, '
          || quote_literal('總結') || ', ' || quote_literal('全部通過') || ', '
          || quote_literal(v_ok::text || '/' || v_total::text || ' 項通過'
                           || case when v_ok = v_total then ''
                                   else '；未通過：' || (select string_agg(n::text, '、' order by n) from pg_temp.vr where not pass) end)
          || ', ' || quote_literal(case when v_ok = v_total then '通過' else '失敗' end)
          || '), ' || v_rows
          || ') as t("序號", "測項", "預期", "實際", "通過") order by 1';
end
$$;

rollback;

execute ticket_discuss_vr_out;
