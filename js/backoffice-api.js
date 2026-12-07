/*
 * 考核後台資料層（只給 backoffice.html 用）：登入檢查、名冊、成績單列表、弱項分析資料、改善單讀取與四個改善單函式。
 * 資料表、檢視、函式、參數名稱以 supabase/backoffice_schema.sql、assess_schema.sql、roster_schema.sql 為準。
 * 不查機密表（assessment_item_secrets、assessment_item_images）；權限一律由資料庫 RLS 把關，這裡不自己假設資料量。
 * 不把 session／token 寫進 console 或網址列。
 */
(function () {
  var cfg = window.APP_CONFIG;
  // 同一頁若同時載入 assess-api.js 與本檔（考核後台的「近期考核」），共用同一個 client，避免兩個 GoTrueClient；只載入本檔的頁面行為不變
  var sb = window.__sbSharedClient || (window.__sbSharedClient = window.supabase.createClient(cfg.SUPABASE_URL, cfg.SUPABASE_KEY));
  var PAGE = 1000;
  var STORE_ORDER = ['總公司', '中和', '新莊', '樹林', '桃園中壢', '新竹', '旗艦', '南台中', '太平', '台南', '高雄', '花蓮'];
  function storeRank(code) {
    var i = STORE_ORDER.indexOf(code);
    return i < 0 ? STORE_ORDER.length : i;
  }
  function cmp(a, b) { return a < b ? -1 : a > b ? 1 : 0; }

  var NO_PERM = '你沒有這個操作的權限，或登入已過期，請重新登入後再試。';

  // 把錯誤換成白話繁體中文（不顯示原始錯誤碼與內部資訊）
  function explain(err) {
    if (err && err.userMessage) return err.userMessage;
    var code = err && err.code ? String(err.code) : '';
    var raw = err && err.message ? String(err.message) : '';
    var msg = raw.toLowerCase();
    var status = err && (err.status || err.statusCode) ? String(err.status || err.statusCode) : '';
    // 資料庫函式自己丟的白話訊息（P0001，含中文）直接顯示；單純「沒有權限」換成較完整的說明
    if (code === 'P0001' && /[一-鿿]/.test(raw)) return raw === '沒有權限' ? NO_PERM : raw;
    if (code === '42501' || code === 'PGRST301' || msg.indexOf('row-level security') >= 0 || msg.indexOf('permission denied') >= 0 ||
        msg.indexOf('jwt') >= 0 || status === '401' || status === '403') return NO_PERM;
    if (msg.indexOf('failed to fetch') >= 0 || msg.indexOf('networkerror') >= 0 || msg.indexOf('network') >= 0 || msg.indexOf('load failed') >= 0) {
      return '網路連線失敗，請檢查網路後再試一次。';
    }
    return '系統發生問題，請稍後再試；若持續發生請聯絡客戶關係部門。';
  }

  function fail(error) { var e = new Error(explain(error)); e.userMessage = e.message; throw e; }
  function wrap(p) {
    return p.then(function (r) { if (r.error) fail(r.error); return r; }, function (e) { fail(e); });
  }

  // 分頁讀完：build(from, to) 回傳一個 supabase 查詢（必須有穩定排序）
  function pageAll(build) {
    var all = [];
    function next(from) {
      return wrap(build(from, from + PAGE - 1)).then(function (r) {
        var rows = r.data || [];
        all = all.concat(rows);
        if (rows.length === PAGE) return next(from + PAGE);
        return all;
      });
    }
    return next(0);
  }

  window.BackofficeApi = {
    explain: explain,
    storeRank: storeRank,

    // ---- 登入與身分 ----
    getSession: function () {
      return sb.auth.getSession().then(function (r) { return r.data ? r.data.session : null; }, function () { return null; });
    },
    onSignedOut: function (cb) {
      sb.auth.onAuthStateChange(function (event) { if (event === 'SIGNED_OUT') cb(); });
    },
    signOut: function () { return sb.auth.signOut().catch(function () {}); },
    loadMe: function (email) {
      return wrap(sb.from('app_users').select('email,role,store_code').eq('email', email.toLowerCase()).maybeSingle())
        .then(function (r) { return r.data || null; });
    },
    loadStores: function () {
      return wrap(sb.from('stores').select('code,name').order('code')).then(function (r) {
        return (r.data || []).sort(function (a, b) { return storeRank(a.code) - storeRank(b.code) || cmp(a.code, b.code); });
      });
    },

    // ---- 讀取（RLS 已依角色過濾，全部分頁讀完）----
    // 考生基本資料（店長只會拿到自己門市）
    loadEmployees: function () {
      return pageAll(function (from, to) {
        return sb.from('employees').select('id,nickname,full_name,store_code,hire_date,status,include_in_assessment').order('id').range(from, to);
      });
    },
    // 已送出的成績單（不含機密欄位）
    loadSummaries: function () {
      return pageAll(function (from, to) {
        return sb.from('assessment_summaries')
          .select('id,employee_id,employee_label,store_code,store_name,created_at,submitted_at,tenure,total_score,verdict,weakest_dims,item_count,kind,checkup_year,checkup_quarter')
          .eq('status', 'submitted').order('submitted_at', { ascending: false }).order('id').range(from, to);
      });
    },
    // 弱項分析資料：每張已送出成績單、每個題組、每個面向一列
    loadDimRates: function () {
      return pageAll(function (from, to) {
        return sb.from('analytics_dim_rates').select('assessment_id,employee_id,store_code,submitted_at,item_id,dim,level_pct')
          .order('assessment_id').order('item_id').order('dim').range(from, to);
      });
    },
    // 改善單（含考生名稱、來源成績單摘要、逾期）
    loadTickets: function () {
      return pageAll(function (from, to) {
        return sb.from('improvement_ticket_view')
          .select('id,assessment_id,employee_id,employee_label,store_code,status,target_dims,due_date,coached_on,coach_note,coached_by,coached_at,closed_by,closed_at,closed_by_assessment_id,close_note,cancelled_by,cancelled_at,cancel_reason,created_at,updated_at,source_assessed_on,source_total_score,source_verdict,source_tenure,is_overdue,days_overdue')
          .order('created_at', { ascending: false }).order('id').range(from, to);
      });
    },

    // 「已輔導但尚未約考」清單（資料庫依身分過濾：客戶關係部門、主管全部，店長自己門市）。
    // 資料庫還沒執行 coached_reminder_schema.sql 或呼叫失敗時回空清單，不影響改善單其他功能
    coachedPending: function () {
      return Promise.resolve(sb.rpc('coached_pending')).then(function (r) { return r && !r.error ? (r.data || []) : []; }, function () { return []; });
    },

    // ---- 改善單操作（全部走資料庫函式）----
    updatePlan: function (ticketId, dims, dueDate) {
      return wrap(sb.rpc('improve_update_plan', { p_ticket_id: ticketId, p_target_dims: dims, p_due_date: dueDate }));
    },
    markCoached: function (ticketId, coachedOn, note) {
      return wrap(sb.rpc('improve_mark_coached', { p_ticket_id: ticketId, p_coached_on: coachedOn, p_note: note }));
    },
    closeTicket: function (ticketId, recheckAssessmentId, note) {
      return wrap(sb.rpc('improve_close', { p_ticket_id: ticketId, p_recheck_assessment_id: recheckAssessmentId, p_note: note || null }));
    },
    cancelTicket: function (ticketId, reason) {
      return wrap(sb.rpc('improve_cancel', { p_ticket_id: ticketId, p_reason: reason }));
    },
    // 輔導紀錄的編輯版本（新到舊）：客戶關係部門與該店店長可讀，其他人資料庫回「沒有權限」。
    // 每列：version_no, coached_on, coach_note, edited_at, editor_label（門市-暱稱）, edited_by（只有客戶關係部門有值）, is_current
    // 資料庫還沒執行 coach_history_schema.sql 時會失敗，由呼叫端決定要不要顯示版本資訊
    coachVersions: function (ticketId) {
      return wrap(sb.rpc('improve_coach_versions', { p_ticket_id: ticketId })).then(function (r) { return r.data || []; });
    },
    // 版本標題：「第 3 版（目前）」「第 1 版（首次回填）」「第 2 版」；只有一版時「第 1 版（目前、首次回填）」
    coachVersionTitle: function (v) {
      var tags = [];
      if (v.is_current) tags.push('目前');
      if (Number(v.version_no) === 1) tags.push('首次回填');
      return '第 ' + v.version_no + ' 版' + (tags.length ? '（' + tags.join('、') + '）' : '');
    },

    // ---- 成績單 PDF 用（只讀；權限由資料庫 RLS 把關）----
    // 某位考生的全部考核列（RLS 已過濾：客戶關係部門含草稿與作廢，主管與店長只有已送出；前端再用 ReportPdfCore 排除未送出、作廢）
    // kind 預設 'exam'（一般考核：成績單 PDF 的「上一次」「走勢」不混入健檢）；建議單傳 'checkup'
    loadEmployeeAssessments: function (employeeId, kind) {
      return pageAll(function (from, to) {
        return sb.from('assessments')
          .select('id,employee_id,store_code,status,tenure,total_score,verdict,pass_line,hire_date_snapshot,created_at,submitted_at,voided_at,kind,checkup_year,checkup_quarter')
          .eq('employee_id', employeeId).eq('kind', kind || 'exam').order('created_at').order('id').range(from, to);
      });
    },
    // 建議單用（只讀）：單張考核列（含 kind、健檢年度與季次）；RLS 擋住或不存在都回 null
    loadAssessmentById: function (id) {
      return wrap(sb.from('assessments')
        .select('id,employee_id,store_code,status,tenure,total_score,verdict,pass_line,hire_date_snapshot,created_at,submitted_at,voided_at,kind,checkup_year,checkup_quarter')
        .eq('id', id).maybeSingle()).then(function (r) { return r.data || null; });
    },
    // 建議單用（只讀）：單一員工基本資料（店長只讀得到自己門市）；讀不到回 null
    loadEmployee: function (id) {
      return wrap(sb.from('employees').select('id,nickname,full_name,store_code,hire_date').eq('id', id).maybeSingle())
        .then(function (r) { return r.data || null; });
    },
    // 雙考官成績單用（只讀）：單張考核的 is_dual、slot1_name、slot2_name（暱稱，不含信箱；總公司主管與店長也可看）。
    // 資料庫還沒執行 dual_examiner_schema.sql（沒有這些欄位）、讀不到或出錯一律回 null，呼叫端照單人成績單顯示。
    loadDualInfo: function (assessmentId) {
      return Promise.resolve(sb.from('assessments').select('id,is_dual,slot1_name,slot2_name').eq('id', assessmentId).maybeSingle())
        .then(function (r) { return r && !r.error && r.data ? r.data : null; }, function () { return null; });
    },
    // 雙考官成績單用（只讀）：某張考核每個題組是哪位考官負責 -> { 題組id: 1 或 2 }；單人、舊資料、欄位不存在或出錯回 {}
    loadItemSlots: function (assessmentId) {
      return Promise.resolve(sb.from('assessment_items').select('id,examiner_slot').eq('assessment_id', assessmentId))
        .then(function (r) {
          var out = {};
          if (r && !r.error) (r.data || []).forEach(function (x) { if (x.examiner_slot === 1 || x.examiner_slot === 2) out[x.id] = x.examiner_slot; });
          return out;
        }, function () { return {}; });
    },
    // 成績單 PDF 的參考答案頁資料：走資料庫函式 report_reference_answers（資料庫依角色與門市把關，只回 action、answer，不含考點；前端不查機密表）。
    // 回傳原始列 [{ seq, is_extra, category, code, title, steps:[{action,answer}] }]；失敗會丟錯，由 PDF 流程降級（略過該頁）。
    loadReferenceAnswers: function (assessmentId) {
      return wrap(sb.rpc('report_reference_answers', { p_assessment: assessmentId })).then(function (r) { return r.data || []; });
    },
    // 指定考核的題組（等級、得分、分類、題號、是否加考）；回傳 { 考核id: [題組] }。
    // withTitle 為 true 才取題名與面向備註：客戶關係部門直接讀 assessment_item_secrets；店長與主管（viaRpc）只呼叫 fullreport_items，前端絕不查機密表（資料庫也只放行客戶關係部門）。建議單傳 false，不取。
    // viaRpc（店長與總公司主管的完整版 PDF 才傳 true）：題名與面向備註改走資料庫函式 fullreport_items（不直接查機密表），並多帶題組備註 note。
    loadReportItems: function (assessmentIds, withTitle, viaRpc) {
      if (!assessmentIds.length) return Promise.resolve({});
      return wrap(sb.from('assessment_items').select('id,assessment_id,seq,category,code,levels,item_score,is_extra' + (viaRpc ? ',note' : ''))
        .in('assessment_id', assessmentIds).order('assessment_id').order('seq')).then(function (r) {
        var rows = r.data || [], ids = rows.map(function (i) { return i.id; });
        var titles = (withTitle && ids.length)
          ? (viaRpc
            ? wrap(sb.rpc('fullreport_items', { p_assessment_ids: assessmentIds })).then(function (t) { return t.data || []; })
            : wrap(sb.from('assessment_item_secrets').select('item_id,title,dim_notes').in('item_id', ids)).then(function (t) { return t.data || []; }))
          : Promise.resolve([]);
        return titles.then(function (ts) {
          var tmap = {}, out = {};
          var nmap = {};
          ts.forEach(function (t) { tmap[t.item_id] = t.title || ''; nmap[t.item_id] = t.dim_notes && typeof t.dim_notes === 'object' ? t.dim_notes : {}; });
          rows.forEach(function (i) {
            var it = { id: i.id, seq: i.seq, category: i.category, code: i.code, levels: i.levels || {}, item_score: i.item_score, isExtra: !!i.is_extra };
            if (withTitle) { it.title = tmap[i.id] || ''; it.dimNotes = nmap[i.id] || {}; }
            if (viaRpc) it.note = i.note || '';
            (out[i.assessment_id] = out[i.assessment_id] || []).push(it);
          });
          return out;
        });
      });
    }
  };
})();
