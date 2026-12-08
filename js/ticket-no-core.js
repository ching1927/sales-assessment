/*
 * 異常回覆單編號的純函式（不連資料庫、不碰畫面）。
 * 瀏覽器：window.TicketNoCore；Node：module.exports。
 *
 * 用法：
 *   TicketNoCore.format(no)        4 位補零「異-0002」；null／空／無效 -> '—'（舊單沒有編號）
 *   TicketNoCore.parseQuery(text)  「異-0002」「異0002」「0002」「2」（全形數字也行）-> 正整數；無法解析回 null
 */
(function (root) {
  function toHalf(s) {
    return String(s).replace(/[０-９]/g, function (c) { return String.fromCharCode(c.charCodeAt(0) - 0xFEE0); })
      .replace(/[－﹣‐‑–—]/g, '-');
  }
  function format(no) {
    if (no == null || no === '') return '—';
    var n = Number(no);
    if (!isFinite(n) || n < 1 || Math.floor(n) !== n) return '—';
    var s = String(n);
    while (s.length < 4) s = '0' + s;
    return '異-' + s;
  }
  function parseQuery(text) {
    if (text == null) return null;
    var s = toHalf(text).replace(/\s+/g, '');
    var m = /^(?:異-?)?(\d+)$/.exec(s);
    if (!m) return null;
    var n = parseInt(m[1], 10);
    return n >= 1 && isFinite(n) ? n : null;
  }
  var api = { format: format, parseQuery: parseQuery };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.TicketNoCore = api;
})(typeof window !== 'undefined' ? window : this);
