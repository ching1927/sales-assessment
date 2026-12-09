/* 回填輔導分頁摘要純函式測試：node tests/coach-summary-core.test.js */
var assert = require('node:assert');
var C = require('../js/coach-summary-core.js');
var passed = 0;
function eq(a, e, label) { assert.deepStrictEqual(a, e, label + '：預期 ' + JSON.stringify(e) + '，實際 ' + JSON.stringify(a)); passed++; }

var rows = [
  { store_code: 'TN', yellow_month: 1 },
  { store_code: 'TN', yellow_month: '2' },
  { store_code: 'KH', yellow_month: 3 }
];

// 店長：本店，不看門市篩選
var m = C.summarize(rows.slice(0, 2), { isMgr: true });
eq(m.text, '本月本店新增 3 張異常回覆', '店長');
eq(m.count, 3, '店長 count');
eq(C.summarize(rows.slice(0, 2), { isMgr: true, storeCode: 'KH', storeName: '高雄' }).scope, '本店', '店長忽略門市');

// 全公司
var a = C.summarize(rows, { isMgr: false, storeCode: '' });
eq(a.text, '本月全公司新增 6 張異常回覆', '全公司');
eq(a.prefix + '|' + a.suffix, '本月全公司新增 | 張異常回覆', '全公司拆段');

// 選門市：顯示門市名稱，只算該店
var s = C.summarize(rows, { storeCode: 'TN', storeName: '台南' });
eq(s.text, '本月台南新增 3 張異常回覆', '選門市');
eq(C.summarize(rows, { storeCode: 'KH' }).scope, 'KH', '沒給名稱用代碼');

// 0 張
eq(C.summarize([{ store_code: 'TN', yellow_month: 0 }], { isMgr: true }).text, '本月本店沒有新增異常回覆', '店長 0 張');
eq(C.summarize(rows, { storeCode: 'XX', storeName: '無此店' }).text, '本月無此店沒有新增異常回覆', '選門市 0 張');
eq(C.summarize([], {}).text, '本月全公司沒有新增異常回覆', '空陣列');

// 非數字／壞資料
eq(C.summarize([{ store_code: 'TN', yellow_month: 'abc' }, { store_code: 'TN', yellow_month: null }, { store_code: 'TN' }, null, { store_code: 'TN', yellow_month: -2 }, { store_code: 'TN', yellow_month: 2 }], {}).count, 2, '非數字當 0');
eq(C.summarize(null, {}).text, '本月全公司沒有新增異常回覆', 'rows=null');
eq(C.summarize('x', undefined).count, 0, 'rows 非陣列、opts 未給');

console.log('coach-summary-core：' + passed + ' 項通過');
