/* 健檢單純函式測試：node tests/checkup-sheet-core.test.js
 * 「現在」一律傳固定值，結果可重現。 */
var assert = require('node:assert');
var S = require('../js/checkup-sheet-core.js');
var D = require('../js/spotdims-core.js');

var passed = 0;
function eq(actual, expected, label) {
  assert.deepStrictEqual(actual, expected, label + '：預期 ' + JSON.stringify(expected) + '，實際 ' + JSON.stringify(actual));
  passed++;
}
function ok(cond, label) { assert.ok(cond, label); passed++; }

// ---- 日曆季範圍 ----
eq(S.quarterRange(2026, 1), { start: '2026-01-01', end: '2026-03-31' }, 'Q1');
eq(S.quarterRange(2026, 2), { start: '2026-04-01', end: '2026-06-30' }, 'Q2');
eq(S.quarterRange(2026, 3), { start: '2026-07-01', end: '2026-09-30' }, 'Q3');
eq(S.quarterRange(2026, 4), { start: '2026-10-01', end: '2026-12-31' }, 'Q4');
eq(S.quarterRange(2024, 1), { start: '2024-01-01', end: '2024-03-31' }, '閏年 Q1 仍是 3/31 結束');
eq(S.quarterRange('2026', '4'), { start: '2026-10-01', end: '2026-12-31' }, '字串年季也可');
eq(S.quarterRange(2026, 5), null, '季次 5 不合法');
eq(S.quarterRange(2026, 0), null, '季次 0 不合法');
eq(S.quarterRange(2026, 1.5), null, '季次小數不合法');
eq(S.quarterRange(1999, 1), null, '年度太小不合法');
eq(S.quarterRange(null, 1), null, 'null 年度不合法');
eq(S.quarterLabel(2026, 3), '2026 年第 3 季（7–9 月）', 'Q3 標題');
eq(S.quarterLabel(2026, 4), '2026 年第 4 季（10–12 月）', 'Q4 標題');

// ---- 面向次數與被勾最多 ----
var DIMS = D.DIMS;
eq(S.dimCounts([]), [0, 0, 0, 0, 0, 0, 0], '沒有紀錄全 0');
eq(S.dimCounts([{ improve_dims: ['問題掌握', '亂寫'] }, { improve_dims: ['問題掌握', '資訊正確性'] }, { improve_dims: [] }, {}]),
  [1, 0, 2, 0, 0, 0, 0], '算次數、忽略不認得與空值');
eq(S.dimCounts([{ improve_dims: ['問題掌握', '問題掌握'] }]), [0, 0, 1, 0, 0, 0, 0], '同一筆重複只算一次');
eq(S.topDims([0, 0, 0, 0, 0, 0, 0]), [], '全 0 沒有被勾最多');
eq(S.topDims([3, 0, 1, 0, 0, 0, 0]), ['資訊正確性'], '單一最多');
eq(S.topDims([2, 0, 2, 0, 0, 0, 2]), ['資訊正確性', '問題掌握', '文字品質與標籤姓名正確性'], '並列全列，依七面向順序');
eq(S.topDims(null), [], 'null 回空');

// ---- 彙整 ----
function R(id, emp, store, day, verdict, dims, extra) {
  var r = { id: id, employee_id: emp, employee_label: '範例' + emp.slice(-1), store_code: store, checked_on: day, verdict: verdict,
    improve_dims: dims || [], improve_note: '', shot_paths: [], total_score: null, created_at: day + 'T01:00:00Z' };
  Object.keys(extra || {}).forEach(function (k) { r[k] = extra[k]; });
  return r;
}
var ROWS = [
  R('r3', 'MI-0002', '新莊', '2026-09-19', '不適當', ['資訊正確性', '主動引導']),
  R('r1', 'MI-0002', '新莊', '2026-07-08', '適當', ['主動引導']),
  R('r2', 'MI-0002', '新莊', '2026-07-22', '不適當', ['資訊正確性', '風險意識'], { improve_note: '  保固報錯  ', shot_paths: ['spot/a/b.jpg'] }),
  R('r4', 'MI-0001', '中和', '2026-08-01', '適當', []),
  R('r5', 'MI-0009', '台南', '2026-08-02', '適當', ['文字品質與標籤姓名正確性']),
  R('r6', 'MI-0003', '新莊', '2026-08-02', '適當', [])
];
var sum = S.summarize(ROWS);
eq(sum.map(function (s) { return s.employee_id; }), ['MI-0001', 'MI-0002', 'MI-0003', 'MI-0009'], '依門市順序（中和、新莊、台南）再員編');
var s2 = sum[1];
eq([s2.total, s2.good, s2.weak], [3, undefined, 2], '登記次數與待加強次數（不再統計優良回覆）');
eq(s2.counts, [2, 0, 0, 2, 1, 0, 0], '面向被勾次數');
eq(s2.top, ['資訊正確性', '主動引導'], '被勾最多並列');
eq(s2.records.map(function (r) { return r.id; }), ['r1', 'r2', 'r3'], '紀錄依日期由舊到新');
eq(sum[0].top, [], '沒勾面向的人沒有被勾最多');
eq(S.summarize([]), [], '沒有紀錄沒有人（沒紀錄的不出現）');
eq(S.summarize(null), [], 'null 沒有人');
eq(S.summarize([{ employee_id: '', checked_on: '2026-07-01' }, { employee_id: 'MI-0001' }]), [], '缺員編或日期的列忽略');
eq(S.filterByStore(sum, '新莊').map(function (s) { return s.employee_id; }), ['MI-0002', 'MI-0003'], '門市篩選');
eq(S.filterByStore(sum, '').length, 4, '空字串＝全部');
// 同一人跨門市：以最新一筆的門市為準
var moved = S.summarize([R('m1', 'MI-0005', '中和', '2026-07-01', '適當'), R('m2', 'MI-0005', '新莊', '2026-09-01', '適當')]);
eq(moved[0].store_code, '新莊', '調店者以最新一筆門市為準');
// 同日同 created_at 以 id 穩定排序
var tie = S.summarize([R('b', 'MI-0001', '中和', '2026-07-01', '適當'), R('a', 'MI-0001', '中和', '2026-07-01', '適當')]);
eq(tie[0].records.map(function (r) { return r.id; }), ['a', 'b'], '同日同時間依 id 排序');

// ---- PDF 內容 ----
var NOW = Date.parse('2026-10-02T09:00:00+08:00');
var m = S.buildModel(s2, { year: 2026, quarter: 3, storeName: '新莊店', nowMs: NOW });
eq([m.name, m.id, m.store, m.quarterText], ['範例2', 'MI-0002', '新莊店', '2026 年第 3 季（7–9 月）'], '標題資料');
eq([m.total, m.good, m.weak], [3, undefined, 2], '次數（不再有優良回覆數）');
eq(m.generated, '2026-10-02', '產生日期（台北）');
eq(m.records[1].verdict, '待加強回覆', '判定顯示名（待加強回覆）');
eq(m.records[0].verdict, '優良回覆', '判定顯示名（優良回覆）');
eq(m.records[1].isWeak, true, '待加強旗標');
eq(m.records[1].note, '保固報錯', '說明去頭尾空白');
eq(m.records[1].shots, ['spot/a/b.jpg'], '截圖路徑');
eq(m.records[0].shots, [], '沒截圖');
eq(m.records[1].dims, ['資訊正確性', '風險意識'], '面向依七面向順序');
eq(m.records[0].legacy, null, '新制沒有舊制分數');
var m2 = S.buildModel(S.summarize([R('x', 'MI-0001', '中和', '2026-07-01', '適當', [], { total_score: 78.5, shot_paths: ['spot/x/1.jpg', 'evil/path.jpg', 5] })])[0], { year: 2026, quarter: 3, nowMs: NOW });
eq(m2.records[0].legacy, 78.5, '舊制紀錄帶舊制分數');
eq(m2.records[0].shots, ['spot/x/1.jpg'], '只收 spot/ 開頭的路徑');
eq(m2.store, '中和', '沒給門市名稱用代碼');
var many = [];
for (var i = 0; i < 12; i++) many.push('spot/x/' + i + '.jpg');
eq(S.buildModel(S.summarize([R('y', 'MI-0001', '中和', '2026-07-01', '適當', [], { shot_paths: many })])[0], { year: 2026, quarter: 3, nowMs: NOW }).records[0].shots.length, D.MAX_SHOTS, '截圖最多 10 張');
eq(S.fileName(m), '健檢單_範例2_2026Q3.pdf', '檔名');
eq(S.fileName({ name: 'a/b:c', year: 2026, quarter: 1 }), '健檢單_a_b_c_2026Q1.pdf', '檔名去掉不允許字元');

// ---- 面向分數（新算法：1 − 被勾次數 ÷ 登記次數，越外圈越好）----
var near = function (a, b) { return Math.abs(a - b) < 1e-9; };
var M8 = { checks: 8, weak: 3, counts: [4, 2, 5, 1, 3, 0, 2] };
var sc8 = S.scoreOf(M8);
[0.5, 0.75, 0.375, 0.875, 0.625, 1, 0.75].forEach(function (v, i) { ok(near(sc8[i], v), '手算分數 ' + D.DIMS[i] + '＝' + v); });
eq(S.pct(sc8[2]), 38, '37.5% 進位顯示 38');
eq(S.scoreOf({ checks: 0, weak: 0, counts: [0, 0, 0, 0, 0, 0, 0] }), null, '登記 0 筆不產生');
eq(S.scoreOf(null), null, 'null 不產生');
eq(S.scoreOf({ checks: 5, weak: 0, counts: [0, 0, 0, 0, 0, 0, 0] }), [1, 1, 1, 1, 1, 1, 1], '整季沒被勾＝全 100%（最外圈）');
eq(S.scoreOf({ checks: 2, weak: 2, counts: [2, 2, 2, 2, 2, 2, 2] }), [0, 0, 0, 0, 0, 0, 0], '每次都被勾＝圓心 0%');
eq(S.quarterModel([]), null, '沒紀錄沒有模型');
eq(S.quarterModel(ROWS.filter(function (r) { return r.employee_id === 'MI-0002'; })), { checks: 3, weak: 2, counts: [2, 0, 0, 2, 1, 0, 0] }, '由紀錄算模型');
// 舊制紀錄（沒有 improve_dims）視為未被勾；全舊制不壞
var legacyOnly = S.quarterModel([R('o1', 'MI-0001', '中和', '2026-07-01', '適當', undefined, { improve_dims: null, total_score: 80 }), R('o2', 'MI-0001', '中和', '2026-07-02', '不適當', undefined, { improve_dims: null, total_score: 60 })]);
eq(legacyOnly, { checks: 2, weak: 1, counts: [0, 0, 0, 0, 0, 0, 0] }, '全舊制：登記 2 筆、無勾選');
eq(S.scoreOf(legacyOnly), [1, 1, 1, 1, 1, 1, 1], '全舊制：分數全 100% 不壞');
ok(S.quarterCompareSvg(legacyOnly, null).svg.indexOf('</svg>') > 0, '全舊制仍能畫圖');
eq(S.totalModel([M8, null, { checks: 2, weak: 1, counts: [1, 0, 0, 0, 0, 0, 1] }]), { checks: 10, weak: 4, counts: [5, 2, 5, 1, 3, 0, 3] }, '全年彙整：次數各季加總');
eq(S.totalModel([null, null, null, null]).checks, 0, '全年都沒紀錄');

// ---- 上一季與年度脈絡（含跨年）----
eq(S.prevQuarterOf(2026, 3), { year: 2026, quarter: 2 }, '上一季');
eq(S.prevQuarterOf(2026, 1), { year: 2025, quarter: 4 }, '第一季的上一季是去年第四季');
eq(S.contextRange(2026, 3), { start: '2026-04-01', end: '2026-06-30' }, '第三季抓第二季');
eq(S.contextRange(2026, 1), { start: '2025-10-01', end: '2025-12-31' }, '第一季抓去年第四季');
eq(S.contextRange(2026, 4), { start: '2026-07-01', end: '2026-09-30' }, '第四季的季度健檢單只抓第三季');
eq(S.yearRange(2026), { start: '2026-01-01', end: '2026-12-31' }, '年度健檢單抓全年');
eq(S.yearRange(1999), null, '年度不合法回 null');
var CTX = [
  R('c1', 'MI-0002', '新莊', '2025-11-05', '適當', ['問題掌握']), R('c2', 'MI-0002', '新莊', '2025-12-30', '不適當', []),
  R('c3', 'MI-0002', '新莊', '2026-02-10', '適當', ['文字品質與標籤姓名正確性']),
  R('c4', 'MI-0002', '新莊', '2026-05-10', '不適當', ['主動引導']), R('c5', 'MI-0002', '新莊', '2026-06-30', '適當', ['主動引導', '風險意識']),
  R('c6', 'MI-0002', '新莊', '2026-07-08', '適當', ['主動引導']),
  R('c7', 'MI-0001', '中和', '2026-06-01', '適當', ['資訊正確性']),
  R('c8', 'MI-0002', '新莊', '2026-10-05', '適當', ['問題掌握']), R('c9', 'MI-0002', '新莊', '2026-12-31', '不適當', ['資訊正確性'])
];
eq(S.modelFromRows(CTX, 'MI-0002', 2026, 2), { checks: 2, weak: 1, counts: [0, 0, 0, 2, 1, 0, 0] }, '只取這位業務、這一季（含 6/30 邊界）');
eq(S.modelFromRows(CTX, 'MI-0002', 2026, 4).checks, 2, '含 12/31 邊界');
eq(S.modelFromRows(CTX, 'MI-0009', 2026, 2), null, '別人沒紀錄');
var q3sum = S.summarize(ROWS.filter(function (r) { return r.employee_id === 'MI-0002'; }))[0];
var mq3 = S.buildModel(q3sum, { year: 2026, quarter: 3, nowMs: NOW, ctxRows: CTX });
eq([mq3.isQ4, mq3.prevName, mq3.prev.checks], [false, '第二季', 2], '第三季對比第二季');
eq(mq3.yearQs, null, '第三季沒有年度頁');
eq(mq3.yearAnalysis, null, '第三季沒有年度分析');
var mnone = S.buildModel(q3sum, { year: 2026, quarter: 3, nowMs: NOW, ctxRows: [] });
eq(mnone.prev, null, '上季沒紀錄：prev 為 null');
eq(S.buildModel(q3sum, { year: 2026, quarter: 3, nowMs: NOW }).prev, null, '沒給脈絡紀錄也不壞');
var q1sum = S.summarize([R('q1a', 'MI-0002', '新莊', '2026-01-15', '適當', ['問題掌握'])])[0];
var mq1 = S.buildModel(q1sum, { year: 2026, quarter: 1, nowMs: NOW, ctxRows: CTX });
eq([mq1.prevName, mq1.prev.checks, mq1.prev.weak], ['第四季', 2, 1], '第一季對比去年第四季（跨年）');
var q4sum = S.summarize(CTX.filter(function (r) { return r.employee_id === 'MI-0002' && r.checked_on >= '2026-10-01'; }))[0];
var mq4 = S.buildModel(q4sum, { year: 2026, quarter: 4, nowMs: NOW, ctxRows: CTX, yearRows: CTX });
var mq4q = S.buildModel(q4sum, { year: 2026, quarter: 4, nowMs: NOW, ctxRows: CTX.filter(function (r) { return r.checked_on >= '2026-07-01' && r.checked_on <= '2026-09-30'; }) });
eq([mq4q.yearQs, mq4q.yearItems, mq4q.prev.checks], [null, null, 1], '第四季季度健檢單：不帶年度資料，只抓第三季');
eq([mq4.isQ4, mq4.prevName, mq4.prev.checks], [true, '第三季', 1], '第四季對比第三季');
eq(mq4.yearQs.map(function (q) { return q ? q.checks : null; }), [1, 2, 1, 2], '年度彙整：Q1~Q4 登記次數（2025 年的不算）');
eq(mq4.yearQs[3], { checks: 2, weak: 1, counts: [1, 0, 1, 0, 0, 0, 0] }, 'Q4 模型來自當季彙整');
ok(Array.isArray(mq4.yearAnalysis) && mq4.yearAnalysis.length >= 2, '第四季有年度分析');
var mq4b = S.buildModel(q4sum, { year: 2026, quarter: 4, nowMs: NOW, ctxRows: CTX.filter(function (r) { return r.checked_on >= '2026-10-01'; }), yearRows: CTX.filter(function (r) { return r.checked_on >= '2026-10-01'; }) });
eq(mq4b.yearQs.map(function (q) { return q ? q.checks : null; }), [null, null, null, 2], '年度資料沒紀錄的季是 null（不畫點）');
eq(mq4b.prev, null, '第四季沒有第三季紀錄：不畫對比');

// ---- 副標 ----
eq(Object.keys(D.DIM_SUBTITLE).length, 7, '七個面向都有副標');
DIMS.forEach(function (d) { ok(typeof D.DIM_SUBTITLE[d] === 'string' && D.DIM_SUBTITLE[d].length > 0, '有副標：' + d); });
eq(D.DIM_SUBTITLE['問題掌握'], '聽懂客戶需求，針對問題提供重點回答', '副標原文照用');
eq(D.DIM_SUBTITLE['風險意識'], '預先評估客訴風險，避免不當承諾及爭議', '副標原文照用 2');
ok(S.DIM_SUBTITLE === D.DIM_SUBTITLE, '副標只有一處定義（core 引用 spotdims-core）');

// ---- 星狀圖 SVG ----
function texts(svg) {
  var out = [], re = /<text ([^>]*)>([^<]*)<\/text>/g, mm;
  while ((mm = re.exec(svg))) {
    var a = mm[1], fsz = Number(a.match(/font-size="([\d.]+)"/)[1]), bold = /font-weight="(7|8)00"/.test(a);
    var x = Number(a.match(/(?:^| )x="([-\d.]+)"/)[1]), anc = (a.match(/text-anchor="(\w+)"/) || [0, 'start'])[1], txt = mm[2];
    var w = 0; for (var i = 0; i < txt.length; i++) w += txt.charCodeAt(i) > 255 ? fsz : fsz * (bold ? 0.62 : 0.56);
    out.push({ txt: txt, fs: fsz, x: x, y: Number(a.match(/(?:^| )y="([-\d.]+)"/)[1]), l: anc === 'end' ? x - w : anc === 'middle' ? x - w / 2 : x, r: anc === 'end' ? x : anc === 'middle' ? x + w / 2 : x + w });
  }
  return out;
}
var prevM = { checks: 9, weak: 4, counts: [3, 2, 4, 1, 2, 1, 3] };
var QC = S.quarterCompareSvg(M8, prevM);
ok(QC.svg.indexOf('<svg') === 0 && QC.svg.indexOf('</svg>') > 0, '單季星狀圖是 SVG');
ok(QC.svg.indexOf('<title>') < 0, '星狀圖沒有 tooltip（title）');
ok(QC.svg.indexOf('var(--') < 0 && QC.svg.indexOf('class=') < 0, '星狀圖不靠外部 CSS（可單獨轉圖）');
ok(QC.svg.indexOf('stroke-dasharray="8 5"') > 0, '有上一季虛線');
ok(QC.svg.indexOf('rgba(217,255,0,.45)') > 0, '本季黃綠填色');
ok(QC.svg.indexOf('stroke-width="2.5"') > 0, '本季黑粗線');
ok(S.quarterCompareSvg(M8, null).svg.indexOf('stroke-dasharray="8 5"') < 0, '上季無紀錄只畫實線');
var tx = texts(QC.svg);
DIMS.forEach(function (d, i) {
  var tail8 = '（' + S.pct(sc8[i]) + '%）', cut8 = d.indexOf('與') + 1, want8 = d.length <= 8 ? [d + tail8] : [d.slice(0, cut8), d.slice(cut8) + tail8];   // 名稱超過 8 字折成兩行
  ok(want8.every(function (w) { return tx.some(function (t) { return t.txt === w; }); }), '軸標籤「' + d + '（百分比）」');
  var sub = D.DIM_SUBTITLE[d].replace(/，/g, '');
  ok(tx.filter(function (t) { return t.fs < 17; }).map(function (t) { return t.txt; }).join('').replace(/，/g, '').indexOf(sub) >= 0, '副標出現：' + d);
});
ok(QC.svg.indexOf('font-weight="800"') > 0, '最低分面向標籤加粗');
tx.forEach(function (t) { ok(t.l >= 0 && t.r <= QC.width, '星狀圖文字不被裁切：' + t.txt + '（' + Math.round(t.l) + '～' + Math.round(t.r) + ' / ' + QC.width + '）'); });
ok(QC.height > 0 && QC.width / QC.height > 0.9 && QC.width / QC.height < 2.2, '星狀圖長寬比合理');
var T4 = S.totalSvg(mq4.yearQs);
ok(T4.svg.indexOf('<title>') < 0 && T4.svg.indexOf('</svg>') > 0, '全年總合星狀圖');
// 全年總合分數：全年被勾次數 ÷ 全年登記次數
var totM = S.totalModel(mq4.yearQs), totS = S.scoreOf(totM);
ok(near(totS[2], 1 - 1 / 6) && near(S.scoreOf(totM)[3], 1 - 3 / 6), '全年總合分數用全年加總：1−被勾÷登記');
ok(T4.svg.indexOf('問題掌握（' + S.pct(totS[2]) + '%）') > 0, '全年總合標籤百分比');
// ---- 年度洞察、摘要卡、重點三條（假資料同設計圖）----
var YQS = [{ checks: 6, weak: 2, counts: [2, 1, 3, 0, 1, 0, 2] }, { checks: 9, weak: 4, counts: [3, 2, 4, 1, 2, 1, 3] }, M8, { checks: 10, weak: 5, counts: [3, 1, 6, 0, 2, 1, 4] }];
var INS = S.yearInsights(YQS);
eq(INS.ts.map(S.pct), [64, 82, 45, 94, 76, 94, 67], '全年綜合分數（手算：1 − 被勾 ÷ 登記）');
eq(INS.strong, [], '全年強項：每個面向全年都曾被登記到待加強 → 沒有強項');
eq(INS.perfect, false, '全年有待加強回覆：不是「回覆表現優良」');
eq(INS.weakest.map(function (i) { return DIMS[i]; }), ['問題掌握'], '全年最低');
eq([INS.improve.i, INS.improve.diff, INS.decline.i, INS.decline.diff], [0, 20, 6, 15], 'Q4 進步最多 ▲20、退步最多 ▼15');
eq(S.yearCards(YQS).map(function (c) { return c.title + '：' + c.text; }), ['全年強項：null', '最需要加強：問題掌握 45%', 'Q4 進步最多：資訊正確性 ▲20', 'Q4 需要留意：文字品質與標籤姓名正確性 ▼15'], '四張摘要卡');
// 沒有符合者：卡片 text 為 null、不報錯
var noImp = S.yearCards([null, null, null, M8]);
eq([noImp[2].text, noImp[3].text], [null, null], '沒有第三季：進步／退步卡沒有內容');
eq(S.yearCards([null, null, null, null]).map(function (c) { return c.text; }), ['七個面向都很穩', null, null, null], '全年沒紀錄：強項卡寫七個面向都很穩、其餘沒內容、不報錯');
var lowAll = S.yearCards([null, null, null, { checks: 10, weak: 5, counts: [3, 3, 3, 3, 3, 3, 3] }]);
eq(lowAll[0].text, null, '每個面向都被登記到：沒有強項');
eq(lowAll[1].text, null, '全部相同：沒有最弱');
// 強項＝沒有被登記到待加強的面向（次數 = 0），不看分數
eq(S.yearInsights([null, null, null, { checks: 20, weak: 3, counts: [0, 5, 5, 5, 5, 5, 5] }]).strong, [0], '只有一個面向沒被登記：它是強項');
eq(S.yearInsights([null, null, null, { checks: 20, weak: 3, counts: [1, 5, 5, 5, 5, 5, 5] }]).strong, [], '每個面向都被登記過（哪怕只 1 次）：沒有強項');
eq(S.yearInsights([null, null, null, { checks: 20, weak: 3, counts: [0, 0, 0, 0, 0, 0, 5] }]).strong, [0, 1, 2, 3, 4, 5], '多個面向沒被登記：並列全列');
var perfY = [null, null, null, { checks: 10, weak: 0, counts: [0, 0, 0, 0, 0, 0, 0] }];
eq(S.yearInsights(perfY).perfect, true, '全年沒有待加強回覆：perfect');
eq(S.yearInsights(perfY).strong, [0, 1, 2, 3, 4, 5, 6], '全年沒有待加強回覆：七個面向都是強項');
eq(S.yearCards(perfY)[0].text, '七個面向都很穩', '全年優良：強項卡寫七個面向都很穩');
eq(S.yearItems(perfY).map(function (it) { return it.tag; }), ['感謝', '強項'], '全年優良：感謝＋強項兩列');
eq(S.yearItems(perfY)[0].text, '這一年回覆表現優良，沒有被登記到任何待加強回覆，你好棒，謝謝你的用心！', '全年優良感謝句');
eq(S.yearItems(perfY)[1].text, '七個面向都很穩，繼續保持！', '全年優良強項句');
eq(S.strongIdxOf(null), [], '沒有資料：沒有強項');
eq(S.strongIdxOf({ checks: 0, weak: 0, counts: [0, 0, 0, 0, 0, 0, 0] }), [], '登記次數 0：沒有強項');
eq(S.STRONG_MIN, undefined, '舊的 85% 強項門檻已移除');

// ---- 星狀圖：60% 待加強線、強項（綠）／最弱（紅）、副標單行截斷 ----
var YQS_S = [{ checks: 6, weak: 2, counts: [2, 1, 3, 0, 1, 0, 2] }, { checks: 9, weak: 4, counts: [3, 2, 4, 0, 2, 0, 3] }, { checks: 8, weak: 3, counts: [4, 2, 5, 0, 3, 0, 2] }, { checks: 10, weak: 5, counts: [3, 1, 6, 0, 2, 0, 4] }];   // 第 4、6 個面向全年沒被登記
var TS = S.totalSvg(YQS_S);
eq((S.totalSvg(YQS).svg.match(/★ 全年強項/g) || []).length, 0, '每個面向都被登記過：星狀圖沒有強項標示');
ok(TS.svg.indexOf('stroke-dasharray="6 4"') < 0 && !/fill="none" stroke="#D64B3C"/.test(TS.svg), '全年綜合星狀圖沒有紅色 60% 虛線');
eq((TS.svg.match(/★ 全年強項/g) || []).length, 2, '強項並列兩個都標 ★ 全年強項');
eq((TS.svg.match(/▲ 最需要加強/g) || []).length, 1, '最弱標 ▲ 最需要加強');
ok(TS.svg.indexOf('fill="' + S.COLORS.greenTx + '"') > 0 && TS.svg.indexOf('fill="' + S.COLORS.redTx + '"') > 0, '強項標籤綠色、最弱標籤紅色');
ok(TS.svg.indexOf('fill="' + S.COLORS.green + '" stroke="#fff"') > 0 && TS.svg.indexOf('fill="' + S.COLORS.red + '" stroke="#fff"') > 0, '強項點綠色、最弱點紅色');
ok(TS.svg.indexOf('易…') < 0 && TS.svg.indexOf('不…') < 0, '過長副標不再被「…」截斷');
ok(TS.svg.indexOf('排版方便易讀') > 0, '過長副標完整折行顯示在圖上');
ok(TS.svg.indexOf('聽懂客戶需求') < 0, '有強調標籤的面向以標籤取代副標');
texts(TS.svg).forEach(function (t) { ok(t.l >= 0 && t.r <= TS.width, '全年綜合星狀圖文字不被裁切：' + t.txt); });
ok(S.totalSvg([null, null, null, { checks: 5, weak: 0, counts: [0, 0, 0, 0, 0, 0, 0] }]).svg.indexOf('最需要加強') < 0, '全 100%：沒有最弱標示');
var QE = S.quarterCompareSvg(M8, prevM);
ok(QE.svg.indexOf('stroke-dasharray="6 4"') < 0 && !/fill="none" stroke="#D64B3C"/.test(QE.svg), '單季星狀圖沒有紅色 60% 虛線');
ok(QE.svg.indexOf('★ 本季強項') > 0 && QE.svg.indexOf('▲ 最需要加強') > 0, '單季：最強（語氣與禮貌 100%）綠色、最弱（問題掌握）紅色標示');
ok(QE.svg.indexOf('聽懂客戶需求') > 0, '單季標籤保留副標（標示接在副標下）');
eq(Object.keys(S.emphOf([0.9, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8], false, { checks: 10, weak: 6, counts: [0, 2, 2, 2, 2, 2, 2] })).length, 7, '強項與最弱都標（沒被登記的面向強項、其餘並列最弱）');
eq(S.emphOf([1, 1, 1, 1, 1, 1, 1], false, { checks: 10, weak: 0, counts: [0, 0, 0, 0, 0, 0, 0] })[0].tag, '★ 全年強項', '全部一樣：只有強項、沒有最弱');
eq(S.emphOf([1, 1, 1, 1, 1, 1, 1], true, { checks: 10, weak: 0, counts: [0, 0, 0, 0, 0, 0, 0] })[0].tag, '★ 本季強項', '單季標「本季強項」');
eq(Object.keys(S.emphOf([0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7], false, { checks: 10, weak: 5, counts: [3, 3, 3, 3, 3, 3, 3] })).length, 0, '全部都被登記且分數相同：沒有強項也沒有最弱');
eq(S.emphOf([0.9, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8]) && Object.keys(S.emphOf([0.9, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8], false, null)).filter(function (k) { return S.emphOf([0.9, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8], false, null)[k].tag.indexOf('強項') >= 0; }).length, 0, '沒給資料模型：不會標強項');



// ---- 全年數值表：色階與 ▲▼ ----
var TM = S.yearTableModel(YQS);
var c0 = TM[0].cells;
eq(c0.map(function (c) { return c.pct; }), [67, 67, 50, 70], '資訊正確性 各季');
eq(c0.map(function (c) { return c.diff ? c.diff.dir + c.diff.n : null; }), [null, null, 'down17', 'up20'], '▲▼ 與上一季差距（Q1 不標）');
eq(c0.map(function (c) { return c.bg; }), ['', '', 'red', ''], '< 60% 紅底；有被登記到的格子不是綠底');
eq(TM[1].cells.map(function (c) { return [c.bg, c.diff ? c.diff.dir + c.diff.n : null].join('|'); }), ['|', '|', '|', '|up15'], '預設訊息運用：有被登記到、不是綠底，▲15 照標');
eq(S.yearTableModel(YQS_S)[3].cells.map(function (c) { return c.bg; }), ['green', 'green', 'green', 'green'], '該季沒被登記到待加強的面向：綠底');
eq(S.yearTableModel([null, null, null, { checks: 10, weak: 0, counts: [0, 0, 0, 0, 0, 0, 0] }])[0].cells.map(function (c) { return c.bg; }), [undefined, undefined, undefined, 'green'], '沒紀錄的季不上色、0 筆待加強的季整排綠底');
eq([TM[2].nameRed, TM[2].total.bg, TM[0].nameRed], [true, 'red', false], '全年 < 60% 的面向名稱與全年格標紅');
eq(TM[5].cells.map(function (c) { return c.diff ? c.diff.dir + c.diff.n : null; }), [null, 'down11', 'up11', 'down10'], '差距剛好 10 也標');
var tm9 = S.yearTableModel([{ checks: 100, weak: 0, counts: [10, 0, 0, 0, 0, 0, 0] }, { checks: 100, weak: 0, counts: [1, 0, 0, 0, 0, 0, 0] }, null, null]);
eq([tm9[0].cells[0].pct, tm9[0].cells[1].pct, tm9[0].cells[1].diff], [90, 99, null], '差距 9 不標');
eq(S.yearTableModel([null, M8, null, M8])[0].cells[3].diff, null, '上一季沒紀錄不標差異');
eq(TM[0].cells.every(function (c) { return c.has; }), true, '有紀錄的格子 has');
eq(S.yearTableModel([null, null, null, M8])[0].cells.map(function (c) { return c.has; }), [false, false, false, true], '沒紀錄的季 has=false');
ok(TM.every(function (r) { return r.sub === D.DIM_SUBTITLE[r.name]; }), '表格保留面向副標');

// ---- 年度分析：帶標籤的條列 ----
var YI = S.yearItems(YQS);
eq(YI.map(function (it) { return it.tag; }), ['感謝', '待加強', '進步', '留意'], '標籤順序（每個面向都被登記過：沒有強項列）');
eq(YI[0].text, '這一年有登記到的待加強回覆已整理在下方，謝謝你願意一起把回覆做得更好！', '感謝列（有待加強回覆）');
var YIS = S.yearItems(YQS_S);
ok(YIS[1].tag === '強項' && YIS[1].text.indexOf('全年都沒有被登記到待加強') > 0 && YIS[1].text.indexOf('「') === 0, '部分面向沒被登記：強項列點名這些面向');
ok(YI[1].text.indexOf('「問題掌握」全年 45%，四季都是最低') === 0 && YI[1].advice === S.DIM_ADVICE['問題掌握'], '待加強列：全年最低＋四季都最低＋建議');
ok(YI[2].text.indexOf('「資訊正確性」第四季從 50% 進步到 70%') === 0 && YI[2].advice.indexOf(S.DIM_ADVICE['資訊正確性']) >= 0, '進步列：由 50% 到 70%＋建議');
ok(YI[3].text.indexOf('「文字品質與標籤姓名正確性」第四季降到 60%') === 0 && YI[3].advice === S.DIM_ADVICE['文字品質與標籤姓名正確性'], '留意列：降到 60%＋建議');
YI.forEach(function (it) { ok(!/[（）()]/.test(it.text + (it.advice || '')), '年度分析句子沒有括號：' + it.tag); ok(!/\d+\s*次/.test(it.text), '年度分析沒有次數句：' + it.tag); ok(!!S.TAG_COLOR[it.tag], '標籤有顏色：' + it.tag); });
ok(YI[0].advice === undefined && YIS[1].advice === undefined, '感謝與強項列沒有建議');
eq(S.yearItems([YQS[0], YQS[1], YQS[2], { checks: 10, weak: 0, counts: [0, 0, 0, 0, 0, 0, 0] }]).map(function (it) { return it.tag; }).indexOf('留意'), -1, '沒有退步：不產生留意列');
eq(S.yearItems([null, null, null, M8]).map(function (it) { return it.tag; }).indexOf('進步'), -1, '沒有第三季：不產生進步列');
ok(S.yearItems([null, null, null, M8]).some(function (it) { return it.tag === '待加強' && it.text.indexOf('是全年最低') > 0; }), '只有一季資料：不說「四季都是最低」');
eq(S.yearItems([null, null, null, null]).map(function (it) { return it.tag; }), ['感謝', '強項'], '全年沒紀錄（沒被登記的正式人員）：回覆表現優良，感謝＋強項');
eq(S.yearAnalysis(YQS).length, 4, '年度分析字串陣列與列數一致');
eq(S.quarterItems(M8, prevM).map(function (it) { return it.tag; }), ['強項', '進步', '待加強', '待加強'], '單季小結用標籤：強項（語氣與禮貌沒被登記）、進步、待加強');
ok(S.quarterItems(M8, prevM)[0].text.indexOf('「語氣與禮貌」都沒有被登記到待加強') > 0, '單季強項列點名沒被登記的面向');
var allFlagged = { checks: 10, weak: 6, counts: [1, 1, 1, 1, 1, 1, 1] };
ok(S.quarterItems(allFlagged, null).every(function (it) { return it.tag !== '強項'; }), '單季每個面向都被登記：沒有強項列');
var zeroQ = S.quarterItems({ checks: 10, weak: 0, counts: [0, 0, 0, 0, 0, 0, 0] }, null);
eq(zeroQ.map(function (it) { return it.tag; }), ['感謝', '強項'], '單季 0 筆待加強：感謝＋強項');
eq(zeroQ[0].text, '這季回覆表現優良，沒有被登記到任何待加強回覆，你好棒，謝謝你的用心！', '單季優良感謝句');
eq(zeroQ[1].text, '七個面向都很穩，繼續保持！', '單季優良強項句');
eq(S.quarterItems(allGood0(), null)[0].tag, '強項', '單季全穩：強項');
function allGood0() { return { checks: 20, weak: 1, counts: [1, 0, 0, 2, 0, 0, 0] }; }

// ---- 配色對比（文字對底色至少 4.5:1）----
function lum(hex) { var c = [1, 3, 5].map(function (i) { var v = parseInt(hex.substr(i, 2), 16) / 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }); return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]; }
function contrast(a, b) { var x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); }
['green', 'red', 'blue', 'gold'].forEach(function (k) {
  ok(contrast(S.COLORS[k + 'Tx'], S.COLORS[k + 'Bg']) >= 4.5, k + ' 文字對淡底 ≥ 4.5：' + contrast(S.COLORS[k + 'Tx'], S.COLORS[k + 'Bg']).toFixed(2));
  ok(contrast(S.COLORS[k + 'Tx'], '#FFFFFF') >= 4.5, k + ' 文字對白底 ≥ 4.5');
});
Object.keys(S.TAG_COLOR).forEach(function (t) { ok(contrast('#FFFFFF', S.TAG_COLOR[t]) >= 4.5, '標籤白字對色塊 ≥ 4.5：' + t); });
ok(contrast(S.COLORS.grayTx, S.COLORS.grayBg) >= 4.5 && contrast('#6B7280', '#FFFFFF') >= 4.5, '灰字對比');
eq([S.COLORS.green, S.COLORS.red, S.COLORS.blue, S.COLORS.gold, S.COLORS.gray], ['#2E7D5B', '#D64B3C', '#1F6FD1', '#C98A00', '#9AA0A6'], '配色主色');
eq([S.WEAK_LINE, S.DIFF_MIN], [0.6, 10], '門檻常數');
eq(S.fileNameYear({ name: '範例2', year: 2026 }), '年度健檢單_範例2_2026.pdf', '年度檔名');
eq(S.fileNameYear({ name: 'a/b:c', year: 2026 }), '年度健檢單_a_b_c_2026.pdf', '年度檔名去掉不允許字元');
ok(S.fileNameYear({ name: 'x', year: 2026 }) !== S.fileName({ name: 'x', year: 2026, quarter: 4 }), '季度與年度檔名不同');

// ---- PDF 頁面組裝：季度頁 vs 年度頁（用假 window 載入 pdf 檔，只測組字串，不碰 DOM）----
global.window = { CheckupSheetCore: S };
require('../js/checkup-sheet-pdf.js');
var PDF = global.window.CheckupSheetPdf;
var mQ = S.buildModel(q4sum, { year: 2026, quarter: 4, nowMs: NOW, ctxRows: CTX, yearRows: CTX });
var hq = PDF._buildHtml(mQ, {}, 'quarter'), hy = PDF._buildHtml(mQ, {}, 'year');
ok(hq.indexOf('本季小結') > 0 && hq.indexOf('登記紀錄（共 2 筆）') > 0 && hq.indexOf('對比：第三季') > 0, '季度頁：小結、登記紀錄、對比第三季');
ok(hq.indexOf('年度') < 0 && hq.indexOf('全年') < 0, '季度頁（含第四季）完全沒有年度內容或字樣');
ok(hy.indexOf('年度健檢單') > 0 && hy.indexOf('class="cards"') > 0 && hy.indexOf('各面向四季變化') > 0 && hy.indexOf('年度分析') > 0 && hy.indexOf('class="yt"') > 0, '年度頁：頁首、摘要卡、年度分析、第 2 頁總表');
ok(hy.indexOf('登記紀錄') < 0 && hy.indexOf('data-type="row"') < 0 && hy.indexOf('<img alt="截圖') < 0, '年度頁沒有登記紀錄與截圖');
ok(hy.indexOf('本季小結') < 0 && hy.indexOf('stat ok') < 0, '年度頁沒有單季小結與次數卡');
ok(hy.split('class="card"').length - 1 === 4, '年度頁 4 張摘要卡');
ok(hy.indexOf('▼17') > 0 || hy.indexOf('▲') > 0, '年度表有 ▲▼ 文字符號');
ok(hy.indexOf('綠底＝85% 以上') > 0 && hy.indexOf('紅底＝低於 60%') > 0 && hy.indexOf('▲▼＝與上一季相比（差 10 個百分點以上才標）') > 0 && hy.indexOf('迷你折線＝四季走勢，刻度') > 0, '年度表圖例說明（含迷你折線刻度）');
ok(hy.indexOf('重點三條') < 0 && hy.indexOf('chip') < 0 && hy.indexOf('待加強線') < 0 && hy.indexOf('各面向四季變化（分數，越高越好）') > 0, '年度頁：沒有舊的折線圖、膠囊圖例；有第 2 頁標題');
eq(hy.split('class="sp"').length - 1, 7, '總表七列各一條迷你折線');
eq(hy.split('class="ph"').length - 1, 2, '兩頁各一個黑底頁首');
eq(hy.split('data-break="1"').length - 1, 1, '年度檔固定兩頁：只有第 2 頁頁首強制換頁');
ok(hy.indexOf('登記次數') > 0 && hy.indexOf('class="tagc"') > 0 && hy.indexOf('Q4 進步最多') > 0, '總表有登記次數列與列尾標籤');
ok(hy.indexOf('<td class="tg">') > 0 && hy.indexOf('<colgroup>') > 0, '總表欄位');
ok(PDF._buildHtml(mq4b, {}, 'year').indexOf('<td class="na">—</td>') > 0, '只有 Q4 有紀錄：其餘季顯示「—」，版面照常');
eq(PDF._buildHtml(mq4b, {}, 'year').split('class="sp"').length - 1, 7, '只有 Q4：迷你折線仍七條（單點）');
[hq, hy].forEach(function (h, k) { ok(h.indexOf('抽查') < 0, '頁面文字沒有「抽查」#' + k); });
var hq3 = PDF._buildHtml(S.buildModel(q3sum, { year: 2026, quarter: 3, nowMs: NOW, ctxRows: [] }), {}, 'quarter');
ok(hq3.indexOf('上季無紀錄，只畫本季實線') > 0, '季度頁：上季無紀錄的說明');
ok(PDF._buildHtml(mQ, {}) === hq, '預設是季度頁');

// ---- 小結文案 ----
var A = S.quarterAnalysis(M8, prevM);
eq(A, '這季「語氣與禮貌」都沒有被登記到待加強，做得很穩！「語氣與禮貌」比上季進步很多，繼續保持！「問題掌握」還有進步空間，建議：' + S.DIM_ADVICE['問題掌握'] + '「資訊正確性」還有進步空間，建議：' + S.DIM_ADVICE['資訊正確性'], '單季小結：進步鼓勵＋最低兩個面向建議（手算核對）');
var allGood = { checks: 20, weak: 1, counts: [1, 0, 0, 2, 0, 0, 0] };   // 95%、100%、100%、90%…全部 ≥ 90%
var AG = S.quarterAnalysis(allGood, null);
ok(AG.indexOf('建議') < 0 && AG.indexOf('很穩') > 0, '全部 ≥ 90%：只寫鼓勵、沒有不足建議');
var edge = { checks: 10, weak: 1, counts: [1, 0, 0, 0, 0, 0, 0] };   // 資訊正確性剛好 90%
ok(S.quarterAnalysis(edge, null).indexOf('建議') < 0, '剛好 90% 不算不足');
var below = { checks: 10, weak: 1, counts: [2, 0, 0, 0, 0, 0, 0] };  // 80%
ok(S.quarterAnalysis(below, null).indexOf('「資訊正確性」還有進步空間') >= 0, '80% 算不足');
var manyLow = { checks: 10, weak: 9, counts: [5, 4, 3, 2, 6, 1, 7] };
var ml = S.quarterAnalysis(manyLow, null);
eq((ml.match(/還有進步空間/g) || []).length, 2, '不足面向最多 2 個');
ok(ml.indexOf('「文字品質與標籤姓名正確性」還有進步空間') >= 0 && ml.indexOf('「風險意識」還有進步空間') >= 0, '不足取分數最低的兩個（文字品質與標籤姓名正確性 30%、風險意識 40%）');
var manyUp = S.quarterAnalysis({ checks: 10, weak: 0, counts: [0, 0, 0, 0, 0, 0, 0] }, { checks: 10, weak: 9, counts: [5, 4, 3, 2, 6, 1, 7] });
ok(manyUp.indexOf('回覆表現優良') > 0 && manyUp.indexOf('建議') < 0, '本季沒有待加強回覆：只鼓勵');
eq(((manyUp.match(/「[^」]+」/g)) || []).length <= 3, true, '優秀面向最多 3 個');
var qaList = [A, AG, ml, manyUp, S.quarterAnalysis(M8, null), S.quarterAnalysis(legacyOnly, null)];
var yaList = S.yearAnalysis(mq4.yearQs).concat(S.yearAnalysis([M8, M8, M8, M8]), S.yearAnalysis([null, null, null, M8]), S.yearAnalysis([allGood, allGood, allGood, allGood]));
qaList.concat(yaList).forEach(function (t) {
  ok(!/[（）()]/.test(t), '小結沒有括號：' + t.slice(0, 20));
  ok(!/\d+\s*次/.test(t) && t.indexOf('次紀錄') < 0 && t.indexOf('次抽查') < 0, '小結沒有紀錄次數句：' + t.slice(0, 20));
  ok(t.indexOf('抽查') < 0, '小結沒有抽查字樣');
});
Object.keys(S.DIM_ADVICE).forEach(function (k) { ok(DIMS.indexOf(k) >= 0 && S.DIM_ADVICE[k].indexOf('抽查') < 0 && !/[（）()]/.test(S.DIM_ADVICE[k]), '建議句：' + k); });
eq(Object.keys(S.DIM_ADVICE).length, 7, '七個面向都有建議句');
var YA = S.yearAnalysis([allGood, allGood, allGood, allGood]);
ok(YA.join('').indexOf('建議') < 0 && YA[0].indexOf('待加強回覆已整理在下方') >= 0, '年度全穩：只鼓勵、有登記就說已整理在下方');
ok(S.yearAnalysis(perfY)[0].indexOf('回覆表現優良') >= 0, '年度 0 筆待加強：回覆表現優良');
var YB = S.yearAnalysis([manyLow, manyLow, manyLow, manyLow]);
eq(YB.filter(function (t) { return t.indexOf('建議：') > 0; }).length, 1, '年度只點名全年最低的一個面向給建議');
ok(S.yearAnalysis([M8, null, null, prevM]).length >= 2, '年度分析可處理缺季');
ok(YA.every(function (t) { return typeof t === 'string'; }), '年度分析是字串陣列');
// 全站字樣：顯示用文字都沒有「抽查」
[QC.svg, T4.svg, S.quarterLabel(2026, 3), JSON.stringify(S.DIM_ADVICE), JSON.stringify(D.DIM_SUBTITLE), mq4.analysis, mq4.yearAnalysis.join('')].forEach(function (t, k) { ok(t.indexOf('抽查') < 0, '輸出文字不含「抽查」#' + k); });

// ---- 登記截圖卡片：資料組裝、續卡編號、分頁 ----
eq(S.cardDate('2026-11-13'), { md: '11/13', wk: '（五）', text: '11/13（五）' }, '星期依實際曆法：2026-11-13 是週五');
eq([S.cardDate('2026-01-01').text, S.cardDate('2024-02-29').text, S.cardDate('2026-10-04').text, S.cardDate('2026-07-08').text], ['1/1（四）', '2/29（四）', '10/4（日）', '7/8（三）'], '星期：元旦、閏日、週日、個位數月日不補零');
function CR(id, day, verdict, dims, extra) { return R(id, 'MI-0002', '新莊', day, verdict, dims, extra); }
var cardSum = S.summarize([
  CR('k1', '2026-11-13', '不適當', ['問題掌握', '文字品質與標籤姓名正確性'], { improve_note: '三段對話都有漏接客人的追問。', shot_paths: ['spot/k1/a.jpg', 'spot/k1/b.jpg', 'spot/k1/c.jpg'] }),
  CR('k2', '2026-11-05', '適當', [], { shot_paths: ['spot/k2/a.jpg'] }),
  CR('k3', '2026-10-08', '不適當', ['資訊正確性'], { improve_note: '  只有說明沒有截圖  ' }),
  CR('k4', '2026-10-09', '適當', [], { total_score: 72, improve_dims: null })
])[0];
var cm = S.buildModel(cardSum, { year: 2026, quarter: 4, nowMs: NOW });
var cards = S.buildCards(cm.records);
eq(cards.length, 6, '3 張截圖 + 1 張 + 兩筆沒有截圖 = 6 張卡片');
eq(cards.map(function (c) { return c.recId; }), ['k3', 'k4', 'k2', 'k1', 'k1', 'k1'], '依登記日期排序，每筆的截圖依序展開');
var k1 = cards.filter(function (c) { return c.recId === 'k1'; });
eq(k1.map(function (c) { return c.seq; }), ['(1/3)', '(2/3)', '(3/3)'], '一筆三張截圖：續卡編號 (1/3)(2/3)(3/3)');
eq(k1.map(function (c) { return c.cap; }), ['截圖 1/3', '截圖 2/3', '截圖 3/3'], '截圖 n/N 小膠囊');
eq(k1.map(function (c) { return c.shot; }), ['spot/k1/a.jpg', 'spot/k1/b.jpg', 'spot/k1/c.jpg'], '每張卡片對應一張截圖');
ok(k1.every(function (c) { return c.dateText === '11/13（五）' && c.verdict === '待加強回覆' && c.isWeak && c.note === '三段對話都有漏接客人的追問。' && c.dims.join() === '問題掌握,文字品質與標籤姓名正確性'; }), '續卡重複相同日期、判定、面向、說明');
eq(k1[0].dimIdx, [2, 6], '面向索引（對應七色）');
var k2 = cards.filter(function (c) { return c.recId === 'k2'; })[0];
eq([k2.seq, k2.cap, k2.verdict, k2.isWeak, k2.dimIdx, k2.note], ['', '截圖', '優良回覆', false, [], ''], '單張截圖：不標續卡、只寫「截圖」；無面向、無說明');
var k3 = cards.filter(function (c) { return c.recId === 'k3'; })[0];
eq([k3.hasShot, k3.shot, k3.cap, k3.seq, k3.note], [false, null, '', '', '只有說明沒有截圖'], '沒有截圖的登記：一張沒有截圖框的小卡');
var k4 = cards.filter(function (c) { return c.recId === 'k4'; })[0];
eq(S.buildCards([]), [], '沒有紀錄沒有卡片'); eq(S.buildCards(null), [], 'null 沒有卡片');
eq(S.clampNote('a'.repeat(72)), 'a'.repeat(72), '說明剛好 72 字不截');
eq(S.clampNote('字'.repeat(100)), '字'.repeat(72) + '…', '說明超過 72 字截成「…」');
eq(S.clampNote('  第一行\n\n 第二行  '), '第一行 第二行', '說明換行與多餘空白收成一個空格');
eq(S.clampNote(null), '', '沒有說明');
ok(S.buildCards(S.buildModel(S.summarize([CR('z', '2026-10-01', '適當', [], { improve_note: '字'.repeat(100) })])[0], { year: 2026, quarter: 4, nowMs: NOW }).records)[0].noteCut, '說明被截斷有旗標');
// 分頁：有截圖的卡一頁 2 張
function shotCard(i) { return { hasShot: true, dimIdx: [], note: '', id: i }; }
function bareCard(o) { return { hasShot: false, dimIdx: o && o.dims ? [0] : [], note: o && o.note ? '說明' : '' }; }
var PG = { pageH: 1045, firstOffset: 48, footH: 36 };
function sizes(p) { return p.map(function (x) { return x.length; }); }
eq(sizes(S.paginateCards([shotCard(1), shotCard(2), shotCard(3), shotCard(4)], PG)), [2, 2], '4 張有截圖：每頁 2 張');
eq(sizes(S.paginateCards([shotCard(1), shotCard(2), shotCard(3), shotCard(4), shotCard(5)], PG)), [2, 2, 1], '單數張：最後一頁只有一張');
eq(sizes(S.paginateCards([shotCard(1)], PG)), [1], '只有 1 張');
eq(sizes(S.paginateCards([shotCard(1), shotCard(2)], PG)), [2], '剛好 2 張（含標題與頁尾）仍同一頁');
eq(sizes(S.paginateCards([shotCard(1), shotCard(2), shotCard(3)], PG)), [2, 1], '3 張：2＋1');
eq(S.paginateCards([], PG), [], '沒有卡片沒有頁');
var many = []; for (var qi = 0; qi < 7; qi++) many.push(shotCard(qi));
var pgs = S.paginateCards(many, PG);
eq(pgs.reduce(function (a, p) { return a.concat(p.map(function (c) { return c.id; })); }, []), [0, 1, 2, 3, 4, 5, 6], '分頁不漏卡、不重複、順序不變');
ok(pgs.every(function (p, i) { return p.reduce(function (a, c) { return a + S.cardHeight(c) + S.CARD_GAP; }, 0) <= 1045 - (i === 0 ? 48 : 0); }), '每頁高度都放得下（卡片不被切）');
eq(sizes(S.paginateCards([shotCard(1), bareCard(), shotCard(3)], PG)), [2, 1], '有截圖＋小卡＋有截圖：小卡與前一張同頁，第三張換頁');
eq(sizes(S.paginateCards([bareCard(), bareCard(), bareCard()], PG)), [3], '沒有截圖的小卡依高度自然排列，不硬湊兩張一頁');
var bares = []; for (var bi = 0; bi < 10; bi++) bares.push(bareCard());
eq(sizes(S.paginateCards(bares, PG)), [9, 1], '頁尾放不下時最後一張移到下一頁（頁尾不單獨成頁）');
ok(S.cardHeight(bareCard({ dims: 1, note: 1 })) > S.cardHeight(bareCard()), '小卡高度隨面向與說明增加');
eq(S.cardHeight(shotCard(1)), S.CARD_H, '有截圖的卡片固定高度');
ok(2 * (S.CARD_H + S.CARD_GAP) + 48 + 36 <= 1045, '一頁 2 張＋標題＋頁尾放得下');
eq(S.CARD.dim.length, 7, '七個面向各有膠囊顏色');
eq([S.CARD.ok, S.CARD.bad, S.CARD.bg, S.CARD.line, S.CARD.edge], ['#10B981', '#EF4444', '#FAFBFC', '#E8EAEE', '#DDE0E5'], '卡片配色（優良綠、待加強紅、很淡的灰底、分隔線、極淡外框）');
ok(Object.keys(S.buildCards(cm.records)[0]).indexOf('legacy') < 0, '卡片資料不含舊制分數');

// ---- 卡片 HTML（PDF 頁面組裝）----
var cardsHtml = PDF._buildHtml(S.buildModel(cardSum, { year: 2026, quarter: 4, nowMs: NOW }), { 'spot/k1/a.jpg': { src: 'data:image/png;base64,AAAA', w: 360, h: 640 }, 'spot/k1/b.jpg': { src: 'data:image/png;base64,AAAA', w: 1000, h: 620 }, 'spot/k2/a.jpg': null }, 'quarter');
var cardPart = cardsHtml.slice(cardsHtml.indexOf('登記紀錄（共'));
eq(cardPart.split('class="ccard').length - 1, 6, '6 張卡片');
eq(cardPart.split('<img alt=').length - 1, 2, '取到圖的 2 張放截圖');
eq(cardPart.split('截圖載入失敗').length - 1, 2, '取圖失敗的 2 張顯示「截圖載入失敗」（k1 第 3 張、k2）');
eq(cardPart.split('可私訊客戶關係部門確認聊天室網址').length - 1, 2, '失敗卡片第二行小字');
ok(cardPart.indexOf('class="fail"><b>截圖載入失敗</b><small>可私訊客戶關係部門確認聊天室網址</small>') > 0, '失敗框兩行：大字＋小字');
ok(cardPart.indexOf('(2/3)') > 0 && cardPart.indexOf('(3/3)') > 0 && cardPart.indexOf('11/13') > 0 && cardPart.indexOf('（五）') > 0, '日期、星期、續卡膠囊');
ok(cardPart.indexOf('優良回覆') > 0 && cardPart.indexOf('待加強回覆') > 0 && cardPart.indexOf('<svg') > 0, '判定徽章含 SVG 圖示');
ok(!/[\u{1F300}-\u{1FAFF}☀-➿☺]/u.test(cardPart), '卡片區沒有 emoji（笑臉、驚嘆號用 SVG）');
ok(cardPart.indexOf('可改善面向') > 0 && cardPart.indexOf('background:' + S.CARD.dim[2].bg) > 0, '面向膠囊用既有七色');
ok(cardPart.indexOf('舊制分數') < 0 && cardPart.indexOf('clegacy') < 0, '卡片上不顯示舊制分數');
ok(cardPart.indexOf('class="cap">截圖 1/3<') > 0 && cardPart.indexOf('class="cap">截圖<') > 0, '截圖 n/N 與單張「截圖」');
eq(cardPart.split('data-break="1"').length - 1, 2, '第一張卡片之後每頁第一張強制換頁（6 張＝有截圖 3 張一頁 2 張 → 換頁處）');
ok(cardPart.indexOf('抽查') < 0, '卡片區沒有「抽查」');
ok(hy.indexOf('ccard') < 0, '年度頁沒有登記卡片');

// ---- 小結後的「往下滑」提醒顯示條件 ----
eq(S.HINT_MIN_GAP, 260, '提醒門檻常數');
eq(S.HINT_TEXT, '往下滑看本季登記詳細紀錄', '提醒文字');
eq(S.showScrollHint(500, 3), true, '有卡片、空白大：顯示');
eq(S.showScrollHint(261, 1), true, '空白剛好超過門檻：顯示');
eq(S.showScrollHint(260, 1), false, '空白剛好等於門檻：不顯示（要大於）');
eq(S.showScrollHint(120, 5), false, '空白小：不顯示');
eq(S.showScrollHint(800, 0), false, '沒有任何卡片：不顯示');
eq(S.showScrollHint(800, undefined), false, '沒有卡片資料：不顯示');
ok(PDF._buildHtml(mQ, {}, 'year').indexOf('往下滑') < 0, '年度頁沒有提醒');

// ---- 第 1 頁固定＝頁首＋摘要卡＋星狀圖＋本季小結（版面預算）----
eq(S.SUMMARY_MAX_ROWS, 5, '小結最多 5 列');
var seven = [{ tag: '感謝', text: 'a' }, { tag: '進步', text: 'b' }, { tag: '留意', text: 'c' }, { tag: '待加強', text: 'd', advice: 'x' }, { tag: '待加強', text: 'e', advice: 'x' }, { tag: '強項', text: 'f' }, { tag: '待加強', text: 'g', advice: 'x' }];
eq(S.capItems(seven).map(function (it) { return it.text; }), ['b', 'd', 'e', 'f', 'g'], '超過 5 列：依優先序（強項、待加強、進步、留意、感謝）留前 5 名，留意與感謝被捨棄，原順序不變');
eq(S.capItems(seven.slice(0, 4)).length, 4, '不超過 5 列不動');
var seed = 7; function rnd() { seed = (seed * 9301 + 49297) % 233280; return seed / 233280; }
var maxChartH = 0, maxRows = 0, minR = 999;
for (var ti = 0; ti < 60; ti++) {
  var cc = [], pc = [];
  for (var di = 0; di < 7; di++) { cc.push(Math.floor(rnd() * 11)); pc.push(Math.floor(rnd() * 11)); }
  var curM = { checks: 10, weak: 3, counts: cc }, prevM2 = rnd() < 0.7 ? { checks: 10, weak: 3, counts: pc } : null;
  var fit = S.fitQuarterChart(curM, prevM2);
  maxChartH = Math.max(maxChartH, fit.height); minR = Math.min(minR, fit.R);
  ok(fit.height <= S.quarterChartMaxH(), '星狀圖高度不超過剩餘高度 #' + ti);
  ok(fit.width === S.QCHART_W, '星狀圖寬度撐滿內容欄 #' + ti);
  var its = S.quarterItems(curM, prevM2);
  maxRows = Math.max(maxRows, its.length);
  ok(its.length <= S.SUMMARY_MAX_ROWS && its.length <= 4, '單季小結最多 4 列 #' + ti);
  ok(S.summaryHeight(its) <= S.summaryBudget(fit.height), '小結高度排得進第 1 頁預算 #' + ti);
}
ok(minR >= 140, '星狀圖半徑 ≥ 140（最小 ' + minR + '，原本 116）');
ok(maxRows >= 3, '亂數情況涵蓋 3 列以上：' + maxRows);
var longest = Object.keys(S.DIM_ADVICE).reduce(function (a, k) { return S.DIM_ADVICE[k].length > a.length ? S.DIM_ADVICE[k] : a; }, '');
var worst = S.worstSummaryItems();
ok(longest.length <= 40, '最長建議句不超過 40 字（單行放得下）：' + longest.length);
eq(worst.map(function (it) { return it.tag; }), ['強項', '進步', '待加強', '待加強'], '最壞小結：強項、進步（不帶建議）、待加強 ×2（帶最長建議）');
ok(S.summaryHeight(worst) <= S.summaryBudget(maxChartH), '最壞小結高度 ' + S.summaryHeight(worst) + ' ≤ 預算 ' + S.summaryBudget(maxChartH) + '（最高的圖 ' + maxChartH + '）');
ok(S.summaryHeight([{ tag: '強項', text: 'a' }]) < S.summaryHeight(worst), '只有 1 列時高度小很多');
ok(S.summaryHeight(S.worstSummaryItems()) + S.quarterChartMaxH() <= S.PAGE1.content - S.PAGE1.head - S.PAGE1.stats - S.PAGE1.chartExtra - S.PAGE1.safety, '圖與最壞小結加總不超過第 1 頁可用高度');
eq(S.QCHART_W, 714, '單季星狀圖寬度＝內容欄全寬');
// 沒有登記卡片：不產生「登記紀錄」標題、不強制換頁（第 1 頁後不會多出空白頁）
var noCardHtml = PDF._buildHtml(S.buildModel(cardSum, { year: 2026, quarter: 4, nowMs: NOW }) && Object.assign({}, S.buildModel(cardSum, { year: 2026, quarter: 4, nowMs: NOW }), { records: [] }), {}, 'quarter');
ok(noCardHtml.indexOf('登記紀錄') < 0 && noCardHtml.indexOf('data-break') < 0 && noCardHtml.indexOf('class="ccard') < 0, '沒有卡片：沒有標題、沒有強制換頁');
ok(noCardHtml.indexOf('本季小結') > 0, '沒有卡片仍有小結');
ok(cardsHtml.indexOf('data-type="title" data-break="1"') > 0, '有卡片：登記紀錄標題強制換頁（從第 2 頁開始）');
var iT = cardsHtml.indexOf('data-type="title"'), iS = cardsHtml.indexOf('本季小結'), iC = cardsHtml.indexOf('class="ccard');
ok(iS > 0 && iS < iT && iT < iC, '順序：小結在標題之前、卡片在標題之後');

// ---- 年度健檢單固定兩頁版：迷你折線、第 2 頁總表、第 1 頁星狀圖預算 ----
eq(S.sparkRange([[0.9, 0.5, 0.6, 0.7]]), { min: 0.4, max: 1 }, '迷你折線刻度：全部 ≥ 40% → 40%~100%');
eq(S.sparkRange([[0.9, 0.38, 0.6, 0.7]]), { min: 0.3, max: 1 }, '有 38% → 下限 30%');
eq(S.sparkRange([[0.25, 0.9]]).min, 0.2, '有 25% → 下限 20%');
eq(S.sparkRange([[0.4, 0.9]]).min, 0.4, '剛好 40% 不延伸');
eq(S.sparkRange([[0.05, 0.9]]).min, 0, '有 5% → 下限 0%');
eq(S.sparkRange([null, [0.7, 0.5], null, [0.9]]), { min: 0.4, max: 1 }, '缺資料的季略過');
eq(S.sparkRange([null, null, null, null]), { min: 0.4, max: 1 }, '全部缺 → 預設 40%~100%');
eq(S.sparkRange(null), { min: 0.4, max: 1 }, 'null → 預設');
function cnt(str, sub) { return str.split(sub).length - 1; }
var SR0 = S.sparkRange([[0.67, 0.67, 0.5, 0.7]]);
var sp1 = S.sparkSvg([0.67, 0.67, 0.5, 0.7], SR0);
ok(sp1.indexOf('width="190" height="66"') > 0, '迷你折線尺寸 190×66');
eq([cnt(sp1, '<line '), cnt(sp1, '<circle '), cnt(sp1, 'r="5.5"'), cnt(sp1, 'r="3.5"'), cnt(sp1, 'stroke-width="2.5"')], [4, 4, 1, 3, 3], '四季都有：3 段線＋1 條中線、4 個點（Q4 點較大）、線寬 2.5');
ok(sp1.indexOf('>67%<') > 0 && sp1.indexOf('>70%<') > 0 && cnt(sp1, '<text ') === 2, 'Q1 與 Q4 兩端點旁標分數（12px 灰字）');
var sp2 = S.sparkSvg([0.5, null, 0.6, 0.7], SR0);
eq([cnt(sp2, '<line '), cnt(sp2, '<circle ')], [2, 3], 'Q2 缺資料：不畫點、線斷開（只剩 Q3–Q4 一段＋中線）');
var sp3 = S.sparkSvg([null, null, null, 0.8], SR0);
eq([cnt(sp3, '<line '), cnt(sp3, '<circle '), cnt(sp3, '<text ')], [1, 1, 1], '只有 Q4：單點、只標 Q4 分數');
eq(S.sparkSvg([null, null, null, null], SR0).indexOf('<circle'), -1, '全缺：沒有點');
function firstCy(svg) { return Number(svg.match(/<circle cx="[\d.]+" cy="([\d.]+)"/)[1]); }
eq(firstCy(S.sparkSvg([0.7, 0.7, 0.7, 0.7], SR0)), firstCy(S.sparkSvg([0.7, 0.9, 0.9, 0.9], SR0)), '同一刻度：相同分數畫在相同高度（所有列共用範圍）');
ok(firstCy(S.sparkSvg([0.4, 0.4, 0.4, 0.4], SR0)) > firstCy(S.sparkSvg([1, 1, 1, 1], SR0)), '分數越高越靠上');
var TM2 = S.yearTableModel(YQS);
eq(TM2.map(function (r) { return r.nameCls; }), ['', '', 'rn', '', '', '', ''], '面向名稱顏色：全年最低紅字（每個面向都被登記過：沒有綠字）');
eq(S.yearTableModel(YQS_S).map(function (r) { return r.nameCls; }), ['', '', 'rn', 'gn', '', 'gn', ''], '面向名稱顏色：全年沒被登記到的面向綠字');
eq(TM2.map(function (r) { return r.tags.map(function (t) { return t.t; }); }), [['Q4 進步最多'], [], ['全年最低'], [], [], [], ['Q4 退步最多']], '列尾標籤（每個面向都被登記過：沒有全年強項）');
eq(S.yearTableModel(YQS_S).map(function (r) { return r.tags.map(function (t) { return t.t; }).indexOf('全年強項') >= 0; }), [false, false, false, true, false, true, false], '全年沒被登記到的面向標「全年強項」');
eq(TM2[0].scores, [YQS[0], YQS[1], YQS[2], YQS[3]].map(function (m) { return S.scoreOf(m)[0]; }), '每列帶四季分數（給迷你折線）');
var dupT = S.yearTableModel([null, null, { checks: 10, weak: 0, counts: [0, 0, 0, 0, 0, 0, 0] }, { checks: 10, weak: 5, counts: [6, 1, 1, 1, 1, 1, 1] }]);
eq(dupT[0].tags.map(function (t) { return t.t; }), ['全年最低', 'Q4 退步最多'], '一列可有多個標籤');
eq(S.yearTableModel([null, null, null, M8]).map(function (r) { return r.scores.slice(0, 3); })[0], [null, null, null], '缺資料季：分數 null');
// 第 1 頁：星狀圖半徑預算
var fitY = S.fitYearChart(YQS);
ok(fitY.R >= 150 && fitY.width <= 754 && fitY.height <= fitY.maxH, '全年綜合星狀圖半徑 ≥ 150（實際 ' + fitY.R + '），放得進第 1 頁（' + fitY.width + '×' + fitY.height + ' ≤ ' + fitY.maxH + '）');
eq(fitY.maxH, S.YEAR1.content - S.YEAR1.head - S.YEAR1.cards - S.YEAR1.chartTitle - S.yearItemsHeight(S.yearItems(YQS)) - S.YEAR1.safety, '星狀圖可用高度＝第 1 頁高度扣掉其他區塊');
var minYR = 999;
for (var yi = 0; yi < 40; yi++) {
  var yq = [];
  for (var yk = 0; yk < 4; yk++) { var yc = []; for (var yd = 0; yd < 7; yd++) yc.push(Math.floor(rnd() * 11)); yq.push(rnd() < 0.2 && yk < 3 ? null : { checks: 10, weak: 4, counts: yc }); }
  yq[3] = yq[3] || { checks: 10, weak: 4, counts: [3, 3, 3, 3, 3, 3, 3] };
  var yf = S.fitYearChart(yq);
  minYR = Math.min(minYR, yf.R);
  ok(yf.R >= 150 && yf.width <= 754 && yf.height <= yf.maxH, '各種資料：星狀圖半徑 ≥ 150 且放得進 #' + yi);
}
var worstYear = [{ tag: '感謝', text: 't' }, { tag: '強項', text: '「資訊正確性」、「預設訊息運用」、「風險意識」全年都是 94%，是你最穩定的地方，請繼續保持。' }, { tag: '待加強', text: 'x', advice: longest }, { tag: '進步', text: '「文字品質與標籤姓名正確性」第四季從 50% 進步到 70%，是本季進步最多的面向，很棒！', advice: '持續保持，' + longest }, { tag: '留意', text: 'x', advice: longest }];
ok(S.YEAR1.head + S.YEAR1.cards + S.YEAR1.chartTitle + S.yearItemsHeight(worstYear) + S.totalSvg(YQS, S.YEAR1.floorR).height + S.YEAR1.safety <= S.YEAR1.content, '最壞情況（分析 5 列、建議最長）加上半徑 140 的星狀圖仍放得進第 1 頁');
ok(S.yearItemsHeight(worstYear) >= S.yearItemsHeight(S.yearItems(YQS)), '最壞分析比實際分析高');
eq(S.YEAR1.minR, 150, '星狀圖最小半徑底線 150');
eq([typeof S.lineChartSvg, typeof S.markerSvg, typeof S.DIM_COLORS, typeof S.DIM_DASH], ['undefined', 'undefined', 'undefined', 'undefined'], '舊的年度折線圖已移除');

// ---- mergeFormal：名單改為所有正式人員 ----
var mfSums = S.summarize([R('f1', 'MI-0002', '新莊', '2026-07-05', '不適當', ['問題掌握'])]);
var mfPeople = [
  { employee_id: 'MI-0001', display_name: '小明', store_code: '中和' },
  { employee_id: 'MI-0002', display_name: '改名後', store_code: '新莊' },
  { employee_id: 'MI-0003', display_name: '小華', store_code: '新莊' }
];
var mf = S.mergeFormal(mfSums, mfPeople);
eq(mf.length, 3, '正式人員 3 人（1 人有登記）→ 3 筆');
var mf1 = mf.filter(function (s) { return s.employee_id === 'MI-0001'; })[0];
eq(mf1, { employee_id: 'MI-0001', name: '小明', store_code: '中和', total: 0, weak: 0, counts: [0, 0, 0, 0, 0, 0, 0], top: [], records: [] }, '沒登記者補成零登記摘要');
eq(Object.keys(mf1).sort(), Object.keys(mfSums[0]).sort(), '補入摘要與 summarize 輸出同形');
eq(mf.filter(function (s) { return s.employee_id === 'MI-0002'; })[0], mfSums[0], '已有登記者保留原樣（不被名單覆蓋）');
// 離職但有登記者仍保留（不在 people 內）
var mfGone = S.mergeFormal(S.summarize([R('g1', 'MI-0009', '中和', '2026-07-05', '不適當', [])]), [{ employee_id: 'MI-0001', display_name: '小明', store_code: '中和' }]);
eq(mfGone.map(function (s) { return s.employee_id; }).sort(), ['MI-0001', 'MI-0009'], '不在正式名單但有登記者仍保留');
// 空 people／null
eq(S.mergeFormal(mfSums, []), mfSums, 'people 空陣列 → 原樣');
eq(S.mergeFormal(mfSums, null), mfSums, 'people null → 原樣');
eq(S.mergeFormal([], []), [], '全空 → 空');
eq(S.mergeFormal(null, mfPeople).length, 3, 'sums null → 全補入');
eq(S.mergeFormal(mfSums, [{ employee_id: 'MI-0004', store_code: '中和' }, { employee_id: 'MI-0004', display_name: '重複', store_code: '中和' }, null, {}]).length, 2, '重複與壞資料忽略；缺姓名用員編');
eq(S.mergeFormal([], [{ employee_id: 'MI-0004', store_code: '中和' }])[0].name, 'MI-0004', '缺姓名用員編');
// 排序：同 summarize（門市順序、員編）
var mfSorted = S.mergeFormal([], [
  { employee_id: 'MI-0003', display_name: 'c', store_code: '新莊' }, { employee_id: 'MI-0001', display_name: 'a', store_code: '中和' },
  { employee_id: 'MI-0002', display_name: 'b', store_code: '新莊' }]);
eq(mfSorted.map(function (s) { return s.employee_id; }), S.summarize([
  R('s1', 'MI-0003', '新莊', '2026-07-01', '適當'), R('s2', 'MI-0001', '中和', '2026-07-01', '適當'), R('s3', 'MI-0002', '新莊', '2026-07-01', '適當')]).map(function (s) { return s.employee_id; }), '排序與 summarize 一致');
// 零登記摘要能產生季度與年度內容（不除以 0、不 undefined）
var zq = S.buildModel(mf1, { year: 2026, quarter: 3, storeName: '中和店', nowMs: NOW, ctxRows: [], yearRows: null });
eq(zq.records, [], '零登記季度：沒有登記卡片');
ok(JSON.stringify(zq).indexOf('NaN') < 0 && JSON.stringify(zq).indexOf('undefined') < 0, '零登記季度模型沒有 NaN／undefined');
var zy = S.buildModel(mf1, { year: 2026, quarter: 4, storeName: '中和店', nowMs: NOW, ctxRows: [], yearRows: [] });
ok(JSON.stringify(zy).indexOf('NaN') < 0, '零登記年度模型沒有 NaN');

console.log('健檢單 core 測試通過：' + passed + ' 項');
