/* 單據編號純函式測試：node tests/ticket-no-core.test.js */
var assert = require('node:assert');
var T = require('../js/ticket-no-core.js');
var passed = 0;
function eq(a, e, label) { assert.deepStrictEqual(a, e, label + '：預期 ' + JSON.stringify(e) + '，實際 ' + JSON.stringify(a)); passed++; }

eq(T.format(2), '異-0002', 'format 2');
eq(T.format(1234), '異-1234', 'format 4 位');
eq(T.format(12345), '異-12345', 'format 超過 4 位');
eq(T.format('7'), '異-0007', 'format 字串數字');
eq(T.format(null), '—', 'format null');
eq(T.format(undefined), '—', 'format undefined');
eq(T.format(''), '—', 'format 空字串');
eq(T.format(0), '—', 'format 0');
eq(T.format(-3), '—', 'format 負數');
eq(T.format('abc'), '—', 'format 非數字');

eq(T.parseQuery('異-0002'), 2, '異-0002');
eq(T.parseQuery('異0002'), 2, '異0002');
eq(T.parseQuery('0002'), 2, '0002');
eq(T.parseQuery('2'), 2, '2');
eq(T.parseQuery(' 異-0012 '), 12, '前後空白');
eq(T.parseQuery('異－００１２'), 12, '全形連字號與數字');
eq(T.parseQuery('００２'), 2, '全形數字');
eq(T.parseQuery(''), null, '空字串');
eq(T.parseQuery('   '), null, '空白');
eq(T.parseQuery(null), null, 'null');
eq(T.parseQuery('abc'), null, '非數字');
eq(T.parseQuery('異-'), null, '只有前綴');
eq(T.parseQuery('0'), null, '0');
eq(T.parseQuery('0000'), null, '0000');
eq(T.parseQuery('-3'), null, '負數');
eq(T.parseQuery('異--3'), null, '異--3');
eq(T.parseQuery('1.5'), null, '小數');
eq(T.parseQuery('12a'), null, '夾雜文字');

console.log('ticket-no-core：' + passed + ' 項通過');
