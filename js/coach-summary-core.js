/*
 * 「店長回填及查詢」分頁頂端摘要條的純函式（不連資料庫、不碰畫面）。
 * 瀏覽器：window.CoachSummary；Node：module.exports。
 *
 * 用法：
 *   CoachSummary.summarize(rows, { isMgr, storeCode, storeName })
 *     rows      人員登記狀態資料（每列有 store_code、yellow_month）；非陣列視為空
 *     isMgr     店長：範圍固定「本店」，不依門市篩選
 *     storeCode 客戶關係部門／總公司主管在新分頁門市下拉選的門市代碼；空＝全公司
 *     storeName 該門市顯示名稱（沒給就用代碼）
 *   回傳 { scope, count, prefix, suffix, text }
 *     count＝範圍內 yellow_month 加總（非數字當 0）
 *     count>0：prefix＋count＋suffix＝「本月{scope}新增 N 張異常回覆」；count=0：prefix 為整句「本月{scope}沒有新增異常回覆」、suffix 空
 */
(function (root) {
  function toNum(v) {
    var n = Number(v);
    return isFinite(n) && n > 0 ? n : 0;
  }
  function summarize(rows, opts) {
    var o = opts || {};
    var list = Array.isArray(rows) ? rows : [];
    var code = !o.isMgr && o.storeCode ? String(o.storeCode) : '';
    var scope = o.isMgr ? '本店' : code ? String(o.storeName || code) : '全公司';
    var count = 0;
    list.forEach(function (r) {
      if (!r) return;
      if (code && r.store_code !== code) return;
      count += toNum(r.yellow_month);
    });
    var prefix, suffix;
    if (count > 0) { prefix = '本月' + scope + '新增 '; suffix = ' 張異常回覆'; }
    else { prefix = '本月' + scope + '沒有新增異常回覆'; suffix = ''; }
    return { scope: scope, count: count, prefix: prefix, suffix: suffix, text: count > 0 ? prefix + count + suffix : prefix };
  }
  var api = { summarize: summarize };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.CoachSummary = api;
})(typeof window !== 'undefined' ? window : this);
