# 異常回覆單：單據編號、待討論、區經理紅點與清單

> ⚠️ SQL **尚未在 Supabase 執行**，待老闆同意後才執行。
> 異常回覆單＝`spot_tickets` 裡 `kind = '黃'` 的單。

## 做了什麼

| 項目 | 內容 |
|---|---|
| 單據編號 | `spot_tickets.ticket_no`（可為空、唯一）。新單自動從 1 開始遞增；**舊單維持 null，不補號、不占號**；作廢的單保留原編號 |
| 待討論開關 | `spot_tickets.needs_discuss`（預設 false，舊單全 false）＋函式 `spot_set_discuss(單據 id, true/false)` |
| 區經理對應表 | `area_managers(email, store_code)`，只有客戶關係部門（cs_admin）可讀寫 |
| 紅點 | `spot_badge()` 新增區經理分支；cs_admin、店長的算法不變 |
| 區經理清單 | `area_discuss_rows()`：id、ticket_no、employee_id、employee_label、store_code、issued_on、reason |

## 規則細節

**編號**
- 加欄位與設預設值分兩步，所以不會回填舊單。
- 紅單功能已停用；預設值掛在欄位上，若還有紅單新增也會取號，沒有影響。
- 編號可能跳號（Postgres 的 sequence 不會因 rollback 倒退），屬正常現象。

**`spot_set_discuss`**
- cs_admin：任何一張單。店長：只能自己門市的單（別店或找不到，都回同一句「找不到這張單據或沒有權限」）。其他角色（總公司主管、未開通帳號、未登入）：「沒有權限」。
- 只能對「有效的黃單」操作：作廢單回「作廢的單不能設為待討論」；紅單回「只有異常回覆單（黃單）可以設為待討論」。
- **已回填輔導的單也允許切換**，切換時只改 `needs_discuss`，輔導日期、備註、填寫人、時間、輔導版本都不動（驗證腳本逐欄比對過）。
- 不寫任何輔導欄位。

**紅點 `spot_badge()`**
- cs_admin、店長：維持「有效、未回填輔導、人員在職且納入考核」的黃單張數（與待討論無關）。
- 總公司主管（hq_viewer）且 email 在 `area_managers`：自己轄區門市、黃單、有效、待討論、未回填輔導，且人員在職並納入考核（離職或不納入考核者的單不計）的張數。
- 總公司主管但不在對應表：0。其他角色：「沒有權限」。

**`area_discuss_rows()`**：條件同上；區經理只看到自己轄區，cs_admin 看全部符合條件的單，總公司主管不在對應表回空，其他角色「沒有權限」。排序：門市、開單日、編號。

## 區經理種子（11 筆，email 皆小寫）

- dale_yang@2motor.tw：中和、新莊、樹林、**桃園中壢**、新竹
- sandy_huang@2motor.tw：旗艦、南台中、太平、台南、高雄、花蓮

老闆說的「桃園」，資料庫的門市代碼是「桃園中壢」（`js/checkup-core.js` 的 STORE_ORDER、`supabase/import/gen_line_import.js` 的 STORE_FIX、`checkup_schema.sql` 皆如此）。其餘名稱與代碼相同。種子用一般 insert：門市代碼不存在會整份失敗回復，不會默默少資料。

## 執行方式

1. 前提：roster、accounts、spotcheck、todo_reminder（`spot_badge` 的前版）等已執行。缺什麼會用中文訊息擋下。
2. Supabase SQL Editor → New query → 貼上 `ticket_discuss_schema.sql` 整份 → Run。**只新增欄位／資料表／函式，不動既有資料，故不需要備份表。**
3. 看最後的結果表（8 列，「通過」欄全為「通過」）：ticket_no 欄位、預設值取自 sequence、needs_discuss 欄位、三個函式存在、area_managers 筆數＝11、RLS 已開。
4. （可選）貼 `ticket_discuss_verify_fake.sql` 跑完整行為驗證，全程 rollback；第一列「總結」顯示 N/M 項通過。腳本結尾會把編號 sequence 設回原位，不會讓真實編號跳號。
5. 可重複執行：欄位 if not exists、函式 create or replace、policy 先 drop 再建、種子 on conflict do nothing；重跑不會消耗編號、不會重複種子。

## 還原

- 欄位、資料表、新函式不影響既有流程，可留著不用。
- 若要把 `spot_badge()` 還原成舊版：用 `todo_reminder_schema.sql` 裡的 `spot_badge` 定義重跑。

## 驗證紀錄（開發機）

在 PGlite 用**真實 schema 檔**依序載入 roster → assess → bank → accounts → notes_visible → backoffice → spotcheck → url_patch → weak_suggest → exam_request → phase1 → coached_reminder → badge_lifecycle → todo_reminder → spot_coach_history（pg_net、storage、auth.jwt 為假）。先預塞 2 張舊單（含 1 張作廢），再套 schema 3 次，再跑驗證腳本：驗證腳本 87/87 通過，另有 13 項外部檢查（舊單仍 null、重跑不耗編號、種子不重複、驗證腳本可重跑等）通過。**不能取代在真實 Supabase 跑一次。**
