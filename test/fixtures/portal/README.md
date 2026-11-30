# Portal fixtures (Phase 3)

Sanitized HTML fixtures for `test/adapter/cullinan/phase3_regression_test.dart`.
They pin behaviour that already works; they are not a live capture drop-in.

Each file is UTF-8 and contains only the markup the parser or auth flow reads.
No cookies, `Set-Cookie` headers, session IDs, account names, student numbers,
national IDs, RSA keys, or authorization tokens are checked in.

## `epay_list_sakad.html`

**Source:** `scratch/portal_live/out/live_2026-11-30/50_epay_list.html`
(live portal 8.11.4.0, 1405/09/09), paid row at lines 239-247.

**What was kept:** one paid row with the real column order: row number,
`Accept16.png` status icon, `1405/09/09 12:34:06`, `200000`,
disabled `imgbtnVerify` (`disabled="disabled"` + `aspNetDisabled`),
`charged` message, `-` bank, and the trailing `-` cell.

**Replacements:**

| Original | Fixture |
|---|---|
| invoice `<redacted>` | `10000000001` |
| tracking `<redacted>` | `TEST-10000000001-1000001` |
| ASP.NET `__VIEWSTATE` / `__VIEWSTATEGENERATOR` | `VS-EPAY` / `GEN-EPAY` |

Original live identifiers are intentionally not recorded in this repository;
only the synthetic replacements above are checked in.

The abandoned probe row (`Cancel16.png`, message `نامعتبر`), all other list
rows, scripts, headers, footers, and page chrome were removed. The visible
English values (`charged`, `-`) are unchanged.

## `transactions_7col.html`

**Source:** `scratch/portal_live/out/now1129/11_transactions.html`
(captured 2026-11-29, live portal 8.11.2.0; main grid starts at line 471;
first detail grid at line 485).

**Shape:** three main rows (`pnlOrders_0`, `pnlOrders_1`, `pnlOrders_2`) and
two nested detail grids (`grdDetail_0`, `grdDetail_2`). Every detail grid has
exactly seven headers: `نوع تراکنش`, `غذا`, `وعده`, `روز`, `تاریخ`, `تعداد`,
`مبلغ`, and exactly seven cells per data row.

The fixture is a hand-assembled excerpt, not a contiguous byte-for-byte slice.
Row values come from the captured page (for example `رزرو غذا` /
`چلو اکبرجوجه` / `ناهار` / `یکشنبه` / `1405/09/08` / `1` / `500000`,
`انصراف از رزرو غذا` / `خوراک سالاد الویه` / `شام`, and the
`افزایش اعتبار اینترنتی` main row). The `imgDetail_2` id is intentionally kept
so the ids stay non-contiguous like the live grid.

**What proves the parser reads the sub-grids:** the `افزایش اعتبار اینترنتی`
row exists only in the main grid and has an empty `pnlOrders_1`, so it must not
appear in `parseTransactions` output. The two detail rows are the only
transactions the parser should return.

**Sanitization:** all unrelated rows, scripts, and page chrome removed;
`__VIEWSTATE` / `__VIEWSTATEGENERATOR` replaced with `VS-TXN` / `GEN-TXN`.
The duplicate `src=""` attribute on the plus images is present in the live
markup and is kept as-is.

## `reservation_logout.html`

**Source:** `scratch/portal_live/out/live_2026-11-30/50_epay_list.html`
(shared portal header/footer): logout link at line 141, logout modal at
lines 491-509.

**What was kept:** the real logout link
(`href="javascript:__doPostBack(&#39;ctl00$logout&#39;,&#39;&#39;)"`), the
`logoutModal` markup, the checked `chkLogoutSSO` checkbox, and the hidden
`ctl00$hfLogoutSSO` field with `value="true"`.

**Replacements:** `__VIEWSTATE` / `__VIEWSTATEGENERATOR` replaced with
`VS-LOGOUT` / `GEN-LOGOUT`. Everything else on the page was removed.

The test proves that `CullinanAuth.logout` posts only `__VIEWSTATE`,
`__VIEWSTATEGENERATOR`, `__EVENTTARGET` (`ctl00$logout`), and
`__EVENTARGUMENT`; the SSO checkbox and `hfLogoutSSO` must never be posted.

## Re-capturing

1. Capture the page from the portal, strip it to the relevant grid/modal, and
   replace every value in the tables above.
2. Remove cookies, headers, account identifiers, and any hidden field other
   than the synthetic view-state pair.
3. Run `flutter test test/adapter/cullinan/phase3_regression_test.dart`.

If a fixture fails, first check whether the parser or auth contract changed.
These tests describe current, working behaviour; they are not a place to
update expectations casually.
