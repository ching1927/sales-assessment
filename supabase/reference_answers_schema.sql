-- ============================================================
-- 業務考核系統：題庫「參考答案」＋成績單 PDF 參考答案頁（Supabase / Postgres）
--
-- ⚠️ 尚未在真實 Supabase 執行，待老闆同意後才執行。可重複執行（純 create or replace，不改任何既有資料列）。
--
-- ---------- 執行順序（前提：下列都已執行過）----------
--   … → bank_schema.sql → fullreport_schema.sql → 【本檔 reference_answers_schema.sql】
--   網頁（questions.html、js/、backoffice.html）要在本檔執行「之後」才上線：
--   * 舊網頁照常能用（舊網頁儲存題目時不送 answer，本檔的 bank_save_question 會存成空字串）。
--   * 新網頁的 PDF 在本檔還沒執行時會降級：PDF 照常產出，只是少了參考答案頁並提示「參考答案讀取失敗」。
--
-- ---------- 備份提醒（執行本檔之前先做）----------
--   本檔只「改一個函式、新增一個函式」，不動資料表與資料列。仍照慣例備份題庫當保險：
--   drop table if exists public.bak_refans_questions;
--   create table public.bak_refans_questions as select * from public.questions;
--   alter table public.bak_refans_questions enable row level security;
--   （備份表不開任何 policy ＝ 網頁角色完全讀不到；確認無誤後可 drop）
--
-- ---------- 這次改了什麼（老闆定案）----------
-- 1) 題庫步驟 questions.steps（jsonb）每步多一個選填鍵 answer（參考答案，≤1000 字）。
--    * bank_save_question：驗證 answer（可缺漏、字串或 null、trim 後 ≤1000 字），存檔保留 action、point、answer 三個鍵。
--      其餘規則、鎖、換分類清已抽記錄的行為與舊版完全相同。
--    * 既有題目沒有 answer 鍵：照常運作；顯示時當作「尚未提供」。不回頭改任何既有資料列。
--    * bank_list_questions 本來就整個 steps 回傳，不用改。
-- 2) 抽題時 assessment_item_secrets.steps 是「整個 steps jsonb 複製」（assess_draw／dual 等全部如此），
--    所以新抽的題自然帶 answer；舊考核的快照沒有 answer，一律當「尚未提供」，不回頭用題庫現值補。
-- 3) 新函式 public.report_reference_answers(p_assessment uuid)：成績單 PDF 的「參考答案」頁資料來源。
--    回傳每個題組一列：seq、is_extra、category、code、title、steps（只含 action、answer 兩個鍵，絕不含 point）。
--    權限（與 fullreport_items 完全一致，函式內自己判斷）：
--      * 沒登入／沒帳號／角色不是 客戶關係部門、總公司主管、店長 → 報錯「沒有權限」（anon 連執行權都被收回）
--      * 客戶關係部門：任何成績單
--      * 總公司主管：只有「已送出且未作廢」的成績單
--      * 店長：只有「自己門市」且「已送出且未作廢」的成績單
--      * 主管／店長查不在範圍內的成績單（草稿、作廢、別間門市）：回傳空，不報錯、不透露是否存在
--
-- ---------- 如何還原 ----------
--   drop function if exists public.report_reference_answers(uuid);
--   bank_save_question 還原：重新執行 bank_schema.sql 內該函式的定義。
--
-- 單一交易：中途任何一步報錯整份自動回復。檔尾最後一個結果是驗證表。
-- ============================================================
begin;
set local lock_timeout = '5s';

-- ---------- 0. 前提檢查 ----------
do $$
begin
  if to_regclass('public.questions') is null
     or to_regclass('public.assessments') is null
     or to_regclass('public.assessment_items') is null
     or to_regclass('public.assessment_item_secrets') is null then
    raise exception '請先執行 assess_schema.sql 與 bank_schema.sql';
  end if;
  if to_regprocedure('public.bank_assert_cs()') is null then
    raise exception '找不到 bank_assert_cs，請先執行 bank_schema.sql';
  end if;
  if to_regprocedure('public.roster_my_role()') is null
     or to_regprocedure('public.roster_my_store()') is null then
    raise exception '找不到 roster_my_role／roster_my_store，請先執行 roster_schema.sql';
  end if;
end
$$;

-- ---------- 1. bank_save_question：多收一個選填的 answer ----------
-- 與 bank_schema.sql 的版本相比只有三處不同：①驗證 answer ②長度檢查多一條 ③存檔多保留 answer 鍵。
create or replace function public.bank_save_question(
  p_id bigint, p_category text, p_code text, p_title text, p_steps jsonb)
returns bigint
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_cat text := btrim(coalesce(p_category, ''));
  v_code text := nullif(btrim(coalesce(p_code, '')), '');
  v_title text := btrim(coalesce(p_title, ''));
  v_steps jsonb;
  v_n int;
  v_bad int;
  v_old text;
  v_id bigint;
begin
  perform public.bank_assert_cs();

  if v_cat = '' then raise exception '分類不可空白'; end if;
  if v_title = '' then raise exception '題組名稱不可空白'; end if;
  if length(v_title) > 100 then raise exception '題組名稱太長（最多 100 字）'; end if;
  if v_code is not null and length(v_code) > 10 then raise exception '代號太長（最多 10 字）'; end if;

  if p_steps is null or jsonb_typeof(p_steps) <> 'array' then
    raise exception '步驟格式不正確，必須是清單';
  end if;
  v_n := jsonb_array_length(p_steps);
  if v_n < 1 then raise exception '至少要有 1 個步驟'; end if;
  if v_n > 30 then raise exception '步驟太多（最多 30 個）'; end if;

  -- 每個步驟必須是物件，action 為非空字串，point、answer 為字串或缺漏
  select count(*) into v_bad
  from jsonb_array_elements(p_steps) e
  where jsonb_typeof(e) <> 'object'
     or jsonb_typeof(e -> 'action') is distinct from 'string'
     or btrim(e ->> 'action') = ''
     or (e ? 'point' and jsonb_typeof(e -> 'point') not in ('string', 'null'))
     or (e ? 'answer' and jsonb_typeof(e -> 'answer') not in ('string', 'null'));
  if v_bad > 0 then
    raise exception '每個步驟都要有「考官操作」文字，考點與參考答案必須是文字';
  end if;

  select count(*) into v_bad
  from jsonb_array_elements(p_steps) e
  where length(btrim(e ->> 'action')) > 500
     or length(btrim(coalesce(e ->> 'point', ''))) > 500;
  if v_bad > 0 then
    raise exception '步驟文字太長（考官操作、考點各最多 500 字）';
  end if;

  select count(*) into v_bad
  from jsonb_array_elements(p_steps) e
  where length(btrim(coalesce(e ->> 'answer', ''))) > 1000;
  if v_bad > 0 then
    raise exception '參考答案太長（每步最多 1000 字）';
  end if;

  -- 只保留 action、point、answer 三個鍵並 trim，依原順序
  select jsonb_agg(jsonb_build_object(
           'action', btrim(e.v ->> 'action'),
           'point', btrim(coalesce(e.v ->> 'point', '')),
           'answer', btrim(coalesce(e.v ->> 'answer', ''))) order by e.n)
    into v_steps
  from jsonb_array_elements(p_steps) with ordinality as e(v, n);

  -- 與抽題共用同一把鎖：抽題與管理操作不會同時發生
  perform pg_advisory_xact_lock(hashtext('exam_draw_questions'));

  if p_id is null then
    insert into public.questions (category, code, title, steps)
    values (v_cat, v_code, v_title, v_steps)
    returning id into v_id;
    return v_id;
  end if;

  select q.category into v_old from public.questions q where q.id = p_id for update;
  if not found then
    raise exception '找不到題目：%', p_id;
  end if;

  update public.questions
     set category = v_cat, code = v_code, title = v_title, steps = v_steps
   where id = p_id;

  -- 換分類時，把這題從已抽記錄移除，避免記錄錯亂
  if v_old is distinct from v_cat then
    delete from public.drawn where question_id = p_id;
  end if;

  return p_id;
end;
$$;

-- ---------- 2. report_reference_answers：成績單 PDF 的參考答案頁 ----------
create or replace function public.report_reference_answers(p_assessment uuid)
returns table(seq int, is_extra boolean, category text, code text, title text, steps jsonb)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
#variable_conflict use_column
declare
  v_role  text := public.roster_my_role();
  v_store text := public.roster_my_store();
begin
  if coalesce(v_role, '') not in ('cs_admin', 'hq_viewer', 'store_manager') then
    raise exception '沒有權限';
  end if;
  if p_assessment is null then
    return;
  end if;

  return query
    select i.seq, coalesce(i.is_extra, false), i.category, i.code,
           coalesce(s.title, ''),
           -- 只取 action 與 answer；考點（point）與其他任何鍵都不外流；舊快照沒有 answer 就給空字串
           coalesce((select jsonb_agg(jsonb_build_object(
                              'action', coalesce(e.v ->> 'action', ''),
                              'answer', coalesce(e.v ->> 'answer', '')) order by e.n)
                       from jsonb_array_elements(
                              case when jsonb_typeof(s.steps) = 'array' then s.steps else '[]'::jsonb end
                            ) with ordinality as e(v, n)),
                    '[]'::jsonb)
      from public.assessments a
      join public.assessment_items i on i.assessment_id = a.id
      left join public.assessment_item_secrets s on s.item_id = i.id
     where a.id = p_assessment
       and (   v_role = 'cs_admin'
            or (a.status = 'submitted' and a.voided_at is null
                and (   v_role = 'hq_viewer'
                     or (v_role = 'store_manager' and v_store is not null and a.store_code = v_store))))
     order by i.seq;
end;
$$;

revoke execute on function public.report_reference_answers(uuid) from public, anon;
grant  execute on function public.report_reference_answers(uuid) to authenticated;

commit;

-- ---------- 3. 驗證結果（只有最後這一張會顯示；「通過」欄全是「通過」才算成功）----------
select t.n as 序號, t.name as 測項, t.expected as 預期, t.actual as 實際,
       case when t.expected = t.actual then '通過' else '不通過' end as 通過
from (values
  (1, 'report_reference_answers 存在', 'true',
      (to_regprocedure('public.report_reference_answers(uuid)') is not null)::text),
  (2, 'report_reference_answers 為 security definer', 'true',
      coalesce((select p.prosecdef::text from pg_proc p where p.oid = to_regprocedure('public.report_reference_answers(uuid)')), 'false')),
  (3, 'anon 沒有執行權', 'false',
      has_function_privilege('anon', 'public.report_reference_answers(uuid)', 'execute')::text),
  (4, 'authenticated 有執行權', 'true',
      has_function_privilege('authenticated', 'public.report_reference_answers(uuid)', 'execute')::text),
  (5, 'bank_save_question 已含 answer 驗證', 'true',
      (pg_get_functiondef(to_regprocedure('public.bank_save_question(bigint,text,text,text,jsonb)')) like '%參考答案太長%')::text),
  (6, '函式回傳欄位不含 point', 'true',
      (pg_get_functiondef(to_regprocedure('public.report_reference_answers(uuid)')) not like '%''point''%')::text)
) as t(n, name, expected, actual)
order by t.n;
