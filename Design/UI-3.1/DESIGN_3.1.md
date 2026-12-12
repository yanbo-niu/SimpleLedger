# SimpleLedger 3.1 — UI design hand-off

For the coding AI. This folder (`Design/UI-3.1/`) describes two features added on top of 3.0:

1. **Transcribe with another AI**: copy untranscribed notes together with a prompt into the user's own AI (ChatGPT, Claude, …), then paste the CSV it returns back into the app.
2. **Several entries from one note**: the "Log from Note" (按原文记账) page can save 2–N transactions from a single note.

Everything follows the 3.0 visual language: close to native iOS, Liquid Glass chrome, dark mode first, light mode supported, system blue for every primary button. Read `../UI-3.0-MultiCurrency/SPEC_3.0.md` first if you have not; this file only covers what is new or changed.

---

## Revision 2026-12-12 — simpler "Other AI" flow (supersedes parts of Feature 1)

The user asked to make Feature 1 shorter. **Where this section and sections 3, 6 (screens 02, 03, 04) disagree, this section wins.** New screens: `screens/06a-copied.png`, `06b-auto-added.png`, `06c-bad-clipboard.png`.

1. **One tap copies.** Tapping "Other AI" (History › Untranscribed, and the same button in Select mode) copies the prompt straight to the clipboard. **No copy-prompt sheet (screen 02 is no longer used), and the prompt is never shown.** The button turns into a check mark + "已复制提示词" (en: "Prompt copied") and returns to "Other AI" after 3 seconds. No hint text. The prompt still contains all untranscribed notes (or only the selected ones) with their ids.
2. **New prompt rule (add to the generated prompt):** if anything is unclear the AI must ask the user first and only then output the CSV.
   ```
   If anything is unclear or you cannot decide (amount, currency, account, category, date, or which note a row belongs to), do NOT guess. Ask me short questions first and wait for my answers. Only after that, output the final CSV. The final message must contain only the CSV.
   ```
   Keep the existing rule "output only the CSV" for that final message. The app should tolerate a code fence around the CSV.
3. **Automatic detection, no trip to the Import page.** After the user taps "Other AI", the app is "waiting for the AI result" for **30 minutes**. Whenever the app comes to the foreground during that time, it reads the clipboard once per clipboard change (`UIPasteboard.changeCount`). Reading triggers the system "Allow Paste" prompt unless the user chose "Allow" in Settings; do not work around it. Outside the 30 minutes the app does not read the clipboard.
4. **Valid CSV → straight into To Approve (待批准), with no popup.** No import preview, no "mark as transcribed?" alert (screens 03 and 04 are not used on this route). All rows go to 待批准, **including rows with problems**, which show the existing "还差 N 项" state so the user finishes them there. Notes that have at least one row are marked transcribed automatically and leave Untranscribed. Show only a bottom toast: "已加入待批准 N 笔，原文已转录" (06b). Switch to the 待批准 tab.
5. **Not valid → toast only (06c):** "剪贴板里的内容不是简记要的格式，没有加入任何记录。" Nothing is added; the notes stay in Untranscribed; the app keeps waiting until the 30 minutes end.
6. **Import page keeps "Paste from clipboard" as a manual fallback**, behaving exactly like step 4.
7. **Resolves open question 1 in section 8:** rows from this route are **not** real transactions until the user approves them in 待批准, so balances change only after approval, same as normal transcription.
8. Light mode and English versions of 06a–06c were not drawn. Check that "Prompt copied" fits next to "Transcribe All (N)" in English.

---

## 0. Files in this package

| Path | What it is |
|---|---|
| `screens/*.png` | One PNG per screen/state, dark (and light where drawn). @3x, 1170 px wide = 390 pt. |
| `screens/en/*.png` | Same screens with English strings, to check long text. |
| `reference-html/*.html` | Static snapshot of each screen (rendered DOM). Open in a browser. Every size is in CSS px = iOS pt; every colour is inline. Links to other screens are kept in `data-goes-to`. |
| `reference-html/en/*.html` | English snapshots. |
| `reference-html/dc-source/*.dc.html` | The original design-canvas source, including the small prototype logic (copy feedback, skip/approve toggle, expand/collapse, save validation). Needs the design tool's runtime to run; read it as reference only. |

| # | Screen | PNG (dark) | Light | English |
|---|---|---|---|---|
| 01a | History › Untranscribed, new "Other AI" button | `01a-history-entry.png` | – | ✓ |
| 01b | History › Untranscribed, Select mode (2 selected) | `01b-history-select.png` | – | ✓ |
| 02 | Copy-prompt sheet | `02-copy-prompt.png`, `02-copy-prompt-copied.png` | ✓ | ✓ |
| 03a | Settings › Import, new "Paste from Clipboard" | `03a-import-entry.png` | – | ✓ |
| 03 | Import preview | `03-import-preview.png` | ✓ | ✓ |
| 04 | Import done, "mark notes as transcribed?" alert | `04-import-done.png` | – | ✓ |
| 05a | Log from Note, one entry (default) | `05a-manual-single.png` | – | – |
| 05b | Log from Note, three entries, #3 expanded | `05b-manual-multi.png` | ✓ | ✓ |
| 05c | Log from Note, save blocked, #2 auto-expanded with errors | `05c-manual-error.png` | – | – |
| 05d | Log from Note, scrolled: note card stays pinned | `05d-manual-scrolled.png` | – | – |

Screens without a light PNG use the same light tokens as the drawn light screens (§7).

---

## 1. Decisions the user has made (final)

- **Entry point for "Transcribe with another AI" = Option B**: a glass secondary button **"Other AI" to the left of the blue "Transcribe All (N)" button** at the bottom of History › Untranscribed. Option A (an item in the top-right "…" menu) was rejected; do **not** add a menu item.
- In **Select mode** the same "Other AI" button sits in the bottom toolbar between Delete and "Transcribe N", and acts only on the selected notes.
- Rows with problems in the import preview offer **"Skip" / "Move to To Approve" (跳过 / 放进待批准)**. "To Approve" is the existing 待批准 section of History; no new section.

## 2. Design trade-offs (why it looks like this)

- **Secondary, not competing**: "Other AI" is a glass pill (same material as the top-bar buttons) with a blue icon and white text; only "Transcribe All" is filled blue. Width is hugging its content; the blue button takes the rest of the row.
- **Prompt preview is a block, not reading text**: monospaced 11.5 pt in an inset, scrollable box with a bottom fade. The user only needs to see that it is "a prompt with my notes in it".
- **Copy feedback in place**: the button itself turns into "✓ Copied" for 1.6 s. No toast, no layout change.
- **Problem rows are calm**: a 3 pt orange bar on the left edge (absolutely positioned, does not move text), the offending field coloured orange, a one-line reason, and a segmented choice. No red, no full orange background.
- **Default for problem rows = Move to To Approve**, so nothing is lost if the user just taps Import.
- **Multi-entry keeps the 1-entry page identical to 3.0**: no "Entry 1" header, no numbering when there is only one entry. Only "+ Add Another" and the footer text are new.
- **Collapsed rows show the number in a badge**, not as text ("第 1 笔 · …" did not fit 236 pt). The badge keeps its place in every state; in an error state only its fill turns red.
- **Delete slot is reserved on entry 1** (an empty 44 pt box) so every collapsed row's text starts and ends at the same x. Rule from 3.0: markers and selection must never shift layout.
- **Amounts stay "SGD 6.50"** (currency code first, 2 decimals), per the 3.0 rule, also in summaries.

---

## 3. Feature 1 — Transcribe with another AI

### Flow

```
History › Untranscribed ──[Other AI]──────────────▶ 02 Copy-prompt sheet (all untranscribed notes)
History › Untranscribed › Select ──[Other AI]─────▶ 02 Copy-prompt sheet (selected notes only)
02 ──[Copy Prompt]──▶ clipboard, button shows "Copied" 1.6 s, sheet stays open
02 ──[Already have the result? Paste to Import]──▶ 03 Import preview (reads clipboard now)
Settings › Data › Import ──[Paste from Clipboard]──▶ 03 Import preview
03 ──[Import X]──▶ saves, dismisses sheet ──▶ 04 alert on top of the screen underneath
04 ──[Mark]──▶ matching notes move to Logged (已入账) │ [Not Now] ──▶ nothing changes
```

### 01a · History › Untranscribed (changed)

Reuses the 3.0 page unchanged (top bar glass "Select · …" cluster, large title, segmented Untranscribed/To Approve, note cards, hint text). Only the bottom bar changes:

- Bottom bar: `left 16, right 16, bottom 34`, `HStack(spacing: 10)`.
  - **Other AI** — glass capsule, height 54, horizontal padding 18, icon `square.and.arrow.up`-style "arrow out of box" 18 pt in **blue**, label 16 pt medium in primary text colour. Hugs content, never shrinks.
  - **Transcribe All (N)** — existing blue primary capsule, height 54, now `flex: 1` (fills remaining width), padding 16, sparkle icon + 17 pt semibold. Truncate never needed (checked with English: "Transcribe All (4)" fits).
- When the Untranscribed list is empty, the 3.0 empty state is shown and **neither** button appears.
- Tap Other AI → present sheet 02 with every untranscribed note (including ones whose AI transcription failed).

### 01b · Select mode (changed)

Reuses 3.0 select mode (fixed 24 pt check circle slot at the left of each card, "2 of 4 selected · Select All" line, "Done" glass button top-right). Bottom toolbar: `[Delete circle 54×54 glass, red icon] [Other AI] [Transcribe N (blue, fills)]`, spacing 10.
- Other AI and Transcribe are disabled (40 % opacity) with 0 selected.
- Other AI → sheet 02 with only the selected notes; the chip reads "Includes 2 notes".

### 02 · Copy-prompt sheet (new)

Presented as a large sheet (grabber, `.presentationDetents([.large])`).

- Top bar (height 48): **Close** glass capsule left; title "Use Another AI" 17 pt semibold centred; a 76 pt spacer right (no right button).
- Description, 15 pt, line-height 1.5, primary text colour, 18 pt below the bar.
- Row (16 pt below): caption "Prompt preview" 13 pt secondary on the left; chip on the right: height 26, radius 13, card colour, bookmark icon 13 pt + "Includes N notes" 13 pt medium.
- **Prompt box** (8 pt below, fills remaining height): background `mono` token, 0.5 pt border `separator`, radius 22. Inside: monospaced 11.5 pt / line-height 1.55, `monoText` colour, padding 14/16, extra 40 bottom padding, scrollable, selectable text. A 40 pt gradient fade from transparent to the box colour over the bottom edge (non-interactive).
- **Copy Prompt** (16 pt below the box): full-width blue capsule, height 54, copy icon + 17 pt semibold.
  - On tap: write the full prompt to `UIPasteboard.general.string`, light success haptic, label/icon switch to "✓ Copied" for **1.6 s**, then back. Same size and colour in both states.
- Link button "Already have the result? Paste to Import", 15 pt blue, min height 44, centred, 6 pt below.

**Prompt content** — generate it at runtime from the user's real data; the text in the PNG is an example. Structure (English, because AI models follow it best):
1. Role + "output only CSV, no explanation, no code fence".
2. Exact header: `source_id,type,amount,currency,category,account,date,content,merchant,note`.
3. Rules: allowed `type` values (expense | income | transfer); amount positive with 2 decimals; allowed currencies (the 5 from 3.0; default = current location currency); **the user's exact account names**; **the user's exact category names**; date format `YYYY-MM-DD HH:MM`, defaulting to the note's own time; one note may produce several rows sharing one `source_id`; leave a field empty when unsure, never invent accounts or categories.
4. Notes, each as `[N<k>] <saved time>` + newline + note text. `source_id` = `N<k>`; keep the mapping `N<k> → note id` in memory for screens 03/04.

### 03a · Settings › Data › Import (changed)

Replaces 3.0's single "Choose CSV file" button with two equal tiles in a 2-column grid (gap 10):

| Tile | Icon (40×40, radius 12, blue tint bg, blue glyph) | Title 16 semibold | Subtitle 13 secondary | Goes to |
|---|---|---|---|---|
| Import from File | document | 从文件导入 | 选择 CSV 文件 | existing 3.0 file-import flow (unchanged) |
| Paste from Clipboard | clipboard | 从剪贴板粘贴 | 粘贴 AI 生成的 CSV | 03 Import preview |

Tiles: card colour, radius 26, padding 16, vertical stack gap 10, titles may wrap to 2 lines (English does). The note under them is updated (see strings). The 3.0 "AI conversion prompt" block below is unchanged.

### 03 · Import preview (new)

Sheet with grabber. Top bar: **Cancel** glass capsule left; title "Import Preview"; 76 pt spacer right.

1. **Summary card** (card, radius 26, padding 16, gap 10): source line 13 pt secondary with clipboard icon ("From clipboard · 4 notes" — when opened from Settings with no known notes, show just "From clipboard"); total "5 rows" 28 pt bold; two status pills (height 30, radius 15, wrap): green-tint pill with 8 pt green dot "3 ready to import", orange-tint pill with orange dot "2 need attention". Hide the orange pill when there are no problems.
2. **Rows** (gap 10), in the order the CSV gives them. Each row is a card (radius 22, padding 14/16):
   - Line 1: content (16 semibold, 1 line, truncate) ··· amount `SGD 16.00` (16 medium, tabular, never truncated). Income shows `+SGD …` in green as in 3.0.
   - Line 2 (13 pt secondary, 1 line): `type · category · account · date`.
   - **Problem row** additionally:
     - 3 pt orange bar, absolute, left edge, inset 14 top/bottom.
     - The failing field on line 2 in orange semibold.
     - Reason line (6 pt below): warning-triangle 14 pt + reason, 13 pt orange.
     - Segmented control (8 pt below): track `segbg`, radius 18, padding 3; two equal segments height 30, radius 15, 13 pt: **Skip** | **Move to To Approve**. Selected segment = `segsel` + shadow, semibold. Default = Move to To Approve.
     - When Skip is selected, the row's line 1 and 2 drop to 55 % opacity (bar, reason and control stay full).
3. Explanatory footnote, 13 pt secondary.
4. Footer (20 pt below): status line 13 pt secondary centred "1 to To Approve · 1 skipped" (omit parts that are 0; omit the line when both are 0), then **Import X** blue capsule height 54 full width. X = rows without problems. Counts update live when the user toggles.
   - Disabled when X = 0 and nothing is moved to To Approve.

**Validation** (row-level; the row is a problem row if any check fails; show the first reason):
- account not in the user's accounts (exact match) → "Account “OCBC” not found"
- category not in the user's categories → "Category “Drinks” doesn't exist"
- missing/invalid amount, unknown currency, unknown type, unreadable date → see strings §6 (not drawn; same row style).
- If the clipboard has no CSV at all or the header is wrong → reuse the 3.0 import "format problem" error page (Import3C pattern) instead of the preview.

**What Import does**
- Rows without problems are saved as normal transactions (same as saving from Log from Note), so account balances change. ⚠️ This differs from 3.0 *file* import, which is history-only — see Open questions.
- "Move to To Approve" rows become To Approve items (the same kind of item AI transcription creates), pre-filled with what the CSV had, problem fields empty.
- Skipped rows are dropped.

### 04 · Import done alert (new)

After Import X succeeds: dismiss the preview sheet, then show a native-style alert (Liquid Glass, width 290, radius 28) over the screen underneath (History in the drawing, the dimmed background is that screen):
- Green check circle 44 pt, title "Imported 3 rows" 17 semibold, message 14 pt.
- Buttons (2 equal, separated by hairlines): **Not Now** (regular, blue) | **Mark** (semibold, blue).
- **N (notes to mark)** = notes whose `source_id` had at least one row imported or moved to To Approve. Notes whose rows were all skipped stay Untranscribed and are not counted.
- If N = 0 (e.g. CSV had no `source_id`, or it came from Settings without matching notes) skip the alert and show nothing extra.
- Mark → those notes leave Untranscribed and move to Logged (已入账), exactly like a note saved via Log from Note. Not Now → nothing changes.

---

## 4. Feature 2 — Several entries from one note (Log from Note, 05a–05d)

Base: the 3.0 "Log from Note" sheet (`InboxFromRecord` in the canvas), reached from an untranscribed note (swipe "Fill in" / "Fill in" link).

### Layout (top to bottom)

1. Grabber; top bar: **Cancel** glass capsule | title "Log from Note" (1 line, truncate) | **Save** blue capsule (height 48, padding 18). With ≥ 2 entries the label is **"保存（3 笔）" / "Save (3)"**.
2. **Pinned note card** — `position: sticky` at the top of the scroll area, i.e. it never scrolls away. Implementation hint: put the card outside the `ScrollView` (or use `safeAreaInset(edge: .top)`), page-background coloured band with 14 pt top / 12 pt bottom padding, card with 0.5 pt border and a soft shadow so content visibly passes under it (05d).
   - Header: bookmark icon + "Note · Today 12:31" 13 pt secondary; right: text button **More / Less (全文 / 收起)** 14 pt blue.
   - Body 17 pt, line-height 1.45, **max 3 lines** with ellipsis; More expands to the full text (card grows, still pinned); Less collapses. Hide the More button when the text fits in 3 lines.
3. **Entries** (gap 10).
4. **+ Add Another** — full width, height 50, radius 25, blue-tint background, blue plus icon + 16 semibold blue label, 12 pt below the entries.
5. Footer text 13 pt secondary (updated copy, §6).

### One entry (05a, default)

Exactly the 3.0 form, no header, no badge: type segmented (Expense / Income / Exchange·Transfer) → amount card (label, 40 pt bold amount, currency glass pill) → grouped list (Category, Date, Content, Merchant/Place, Note) → "Paid with" chips → "Account change" row → Add Another → footer.

"Account change" is a read-only preview row: `<account>` ··· `SGD −14.30`; before an account and amount are chosen it reads "Shown after you pick how you paid".

### Several entries (05b)

- Only **one** entry is expanded at a time; the others are **collapsed rows**.
- **Collapsed row**: card, radius 22, height 52. `[badge 26×26 circle, field colour, number 13 semibold] 10 pt [summary 15 pt, 1 line, truncate] [chevron-down 12 pt] [delete 44×44, red trash 18 pt]`.
  - Summary: `Expense SGD 6.50 · Meals · DBS Card` (type + amount · category · account; account part omitted if not chosen).
  - Entry 1 has **no delete**; its 44×44 slot stays empty so text aligns across rows.
  - Tap anywhere except delete → this entry expands, the previously expanded one collapses (animate height, keep scroll so the tapped row stays in view).
- **Expanded entry** (multi only): wrapped in a 0.5 pt outline container, radius 30, padding 6/10/14. Header row (height 48): badge + "Entry 3" 15 semibold + delete (entries ≥ 2). Then the same form as the single case.
- **Add Another** appends an empty entry (type Expense, currency = location currency, date = note time, everything else empty), collapses the current one and expands the new one.
- **Delete** (collapsed or expanded, entries ≥ 2 only): removes immediately, no confirmation: the entry is unsaved form data, not a saved record (3.0's "confirm before delete" rule is for saved data). Entry numbers renumber. If one entry remains, the page returns to the single-entry look.
- Swipe-left-to-delete on collapsed rows is optional; the visible trash button is the designed affordance.

### Errors (05c)

Required per entry: **amount, category, paid with** (for Expense/Income; Exchange/Transfer uses its 3.0 rules).
On **Save**:
- If all entries are complete → save all entries as separate transactions in one go (one undo/haptic), the note moves to Logged, sheet closes.
- Otherwise → nothing is saved; the **first** incomplete entry expands and scrolls into view; every incomplete entry shows the error look:
  - Badge fill red (number stays), summary text red, missing parts read e.g. "No category".
  - Inside the expanded entry: red line under the header "⚠ Still needed: category, paid with".
  - Missing category row: 1 pt red inner outline on that row, placeholder "Choose" in red.
  - Missing "Paid with": section caption red, every chip gets a 1 pt red inner outline.
  - Errors clear field by field as soon as the user fixes them.
- Before the first Save attempt, no error styling is shown.

---

## 5. Mapping to existing 3.0 components

| Used in 3.1 | Status | 3.0 source (canvas artboard) |
|---|---|---|
| Glass circle / capsule buttons (Back, Close, Cancel, Select·… cluster, Done) | **Reuse** | all 3.0 pages |
| Blue primary capsule (54 h bottom, 48 h top-bar Save) | **Reuse** | InboxUntranscribed, Entry3 |
| Large title + Untranscribed/To Approve segmented | **Reuse** | InboxUntranscribed |
| Note card / select-mode check slot | **Reuse** | InboxUntranscribed, InboxSelect |
| Bottom action bar with delete circle | **Reuse, extended** (adds Other AI) | InboxSelect |
| "Other AI" glass capsule with icon + label | **New** (variant of glass capsule) | – |
| Sheet with grabber + Cancel/Close + centred title | **Reuse** | InboxFromRecord |
| Prompt preview box (monospaced, fade) | **New** | – (3.0 Import has a proportional-font prompt card, different) |
| Copy button with temporary "Copied" state | **New state** of blue primary button | – |
| Import tiles (2-up grid) | **New** | replaces Import3A's single button |
| Summary card with status pills | **New** | – |
| Preview row card | **New**, built from note-card + pending-card typography | InboxPending |
| Left 3 pt marker bar | **Reuse pattern** (orange instead of 3.0 colour) | Marker3B |
| Small segmented (Skip / Move to To Approve) | **Reuse** 3.0 segmented at 30 pt height | Entry3 type switch |
| Alert with two buttons | **Reuse** system `alert` styling (Liquid Glass) | – |
| Log from Note form (type switch, amount card, grouped list, chips) | **Reuse** | InboxFromRecord, Pending3Edit |
| Merchant/Place, Note rows | **Reuse** | Pending3Edit |
| Account change row | **New** (read-only preview row) | – |
| Pinned note card | **Reuse card, new behaviour** (sticky + 3-line clamp + More/Less) | InboxFromRecord |
| Collapsed entry row with number badge | **New** | – |
| Expanded-entry outline container + header | **New** | – |
| Add Another tinted button | **New** (blue-tint full-width) | – |
| Field error outlines / red caption | **New** | – |

---

## 6. Strings (new or changed)

Keys are suggestions. English text marked † is a draft: align it with the existing 3.0 English strings where a term already exists (e.g. what 3.0 calls 已入账, 待批准, 按原文记账, 兑换/转账).

### History (01a, 01b)
| Key | 中文 | English |
|---|---|---|
| history.otherAI | 其他 AI | Other AI |
| history.transcribeAll | 全部转录（%d） | Transcribe All (%d) |
| history.transcribeSelected | 转录 %d 条 | Transcribe %d |
| history.selectedCount | 已选 %d / 共 %d 条 | %d of %d selected |

### Copy-prompt sheet (02)
| Key | 中文 | English |
|---|---|---|
| aiPrompt.title | 用其他 AI 转录 | Use Another AI |
| aiPrompt.close | 关闭 | Close |
| aiPrompt.desc | 复制后发给你自己的 AI（ChatGPT、Claude 等），让它生成 CSV，再回到这里粘贴导入。 | Copy this and send it to your own AI (ChatGPT, Claude, etc.). It will return a CSV — then come back here and paste it to import. |
| aiPrompt.previewLabel | 提示词预览 | Prompt preview |
| aiPrompt.includes | 包含 %d 条原文 | Includes %d notes |
| aiPrompt.copy | 复制提示词 | Copy Prompt |
| aiPrompt.copied | 已复制 | Copied |
| aiPrompt.pasteLink | 已经拿到结果？粘贴导入 | Already have the result? Paste to Import |

### Import entry (03a)
| Key | 中文 | English |
|---|---|---|
| import.fromFile | 从文件导入 | Import from File |
| import.fromFileSub | 选择 CSV 文件 | Choose a CSV file |
| import.fromClipboard | 从剪贴板粘贴 | Paste from Clipboard |
| import.fromClipboardSub | 粘贴 AI 生成的 CSV | Paste the CSV your AI made |
| import.note | 只能导入本 App 的固定格式。从文件导入的记录只作历史；从剪贴板粘贴的会先给你预览。 | Only this app’s CSV format can be imported. Files are imported as history; pasted CSV opens a preview first. |

### Import preview (03)
| Key | 中文 | English |
|---|---|---|
| preview.title | 导入预览 | Import Preview |
| preview.cancel | 取消 | Cancel |
| preview.source | 来自剪贴板 · %d 条原文 | From clipboard · %d notes |
| preview.sourceNoNotes | 来自剪贴板 | From clipboard |
| preview.total | 共 %d 条 | %d rows |
| preview.ready | %d 条可以导入 | %d ready to import |
| preview.problems | %d 条有问题 | %d need attention |
| preview.skip | 跳过 | Skip |
| preview.toApprove | 放进待批准 | Move to To Approve |
| preview.err.account | 找不到账户「%@」 | Account “%@” not found |
| preview.err.category | 分类「%@」不存在 | Category “%@” doesn’t exist |
| preview.err.amount † (not drawn) | 金额缺失或格式不对 | Amount is missing or invalid |
| preview.err.currency † (not drawn) | 不支持的币种「%@」 | Unsupported currency “%@” |
| preview.err.type † (not drawn) | 类型「%@」无法识别 | Unknown type “%@” |
| preview.err.date † (not drawn) | 日期「%@」无法识别 | Can’t read date “%@” |
| preview.footnote | 有问题的行可以跳过，或放进「待批准」以后再改。跳过的行，对应原文会留在未转录。 | Rows with problems can be skipped, or moved to To Approve to fix later. Notes whose rows are all skipped stay in Untranscribed. |
| preview.status | %d 条放进待批准 · %d 条跳过 | %d to To Approve · %d skipped |
| preview.import | 导入 %d 条 | Import %d |

### Import done (04)
| Key | 中文 | English |
|---|---|---|
| done.title | 已导入 %d 条 | Imported %d rows |
| done.message | 另有 %d 条放进了待批准。是否把对应的 %d 条原文标记为已转录？标记后它们不再出现在未转录里。 | %d more row(s) went to To Approve. Mark the %d matching notes as transcribed? They will leave Untranscribed. |
| done.messageNoPending | 是否把对应的 %d 条原文标记为已转录？标记后它们不再出现在未转录里。 | Mark the %d matching notes as transcribed? They will leave Untranscribed. |
| done.notNow | 暂不 | Not Now |
| done.mark | 标记 | Mark |

### Log from Note, multi-entry (05)
| Key | 中文 | English |
|---|---|---|
| fromNote.title | 按原文记账 | Log from Note † |
| fromNote.save | 保存 | Save |
| fromNote.saveN | 保存（%d 笔） | Save (%d) |
| fromNote.noteHeader | 原文 · %@ | Note · %@ |
| fromNote.more | 全文 | More |
| fromNote.less | 收起 | Less |
| fromNote.type.transfer | 兑换 / 转账 | Transfer † (“Exchange / Transfer” does not fit the 3-way switch) |
| fromNote.amountLabel | 实际个人支出 | My actual spend † |
| fromNote.merchant | 商家/地点 | Merchant / Place |
| fromNote.optional | 可选 | Optional |
| fromNote.accountChange | 账户变化 | Account change |
| fromNote.accountChangeEmpty | 选好支付方式后显示 | Shown after you pick how you paid |
| fromNote.entryN | 第 %d 笔 | Entry %d |
| fromNote.deleteEntry (a11y) | 删除第 %d 笔 | Delete entry %d |
| fromNote.addAnother | 再加一笔 | Add Another |
| fromNote.stillNeeded | 还差：%@ | Still needed: %@ |
| fromNote.field.amount | 金额 | amount |
| fromNote.field.category | 分类 | category |
| fromNote.field.paidWith | 支付方式 | paid with |
| fromNote.listSeparator | 、 | , |
| fromNote.noCategory | 未选分类 | No category |
| fromNote.choose | 请选择 | Choose |
| fromNote.footer | 一条原文里有几笔收支，就点「再加一笔」分开记，最后一起保存。日期沿用这条记录的保存时间，币种跟所在地。保存后这条原文移到「已入账」。 | If one note holds several transactions, tap Add Another to log each one, then save them together. The date follows the note’s time and the currency follows your location. After saving, the note moves to Logged. |

Long-English check done for every drawn screen (see `screens/en/`). Known truncation: in English the collapsed-entry summary truncates the account name ("… · DB…"); acceptable, the row expands on tap.

---

## 7. Tokens used

Sizes are pt. Fonts: SF Pro (system); prompt box uses SF Mono.

| Token | Dark | Light |
|---|---|---|
| background | #000000 | #F2F2F7 |
| card | #1C1C1E | #FFFFFF |
| text | #F5F5F7 | #000000 |
| secondary text | #98989F | #6C6C70 |
| separator | #38383A | #C6C6C8 |
| segmented track / selected | #232325 / #5A5A5E | #E3E3E8 / #FFFFFF |
| field (date pill, badge) | #2C2C2E | #F2F2F7 |
| blue (primary, links) | #0A84FF | #0A66D8 |
| red | #FF453A | #D70015 |
| orange (problem rows) | #FF9F0A | #C93400 |
| green | #30D158 | #248A3D |
| blue tint (Add Another, tiles) | rgba(10,132,255,.18) | rgba(10,102,216,.12) |
| orange tint / green tint (pills) | rgba(255,159,10,.12) / rgba(48,209,88,.18) | rgba(201,52,0,.07) / rgba(36,138,61,.12) |
| prompt box bg / text | #111113 / #C7C7CC | #F7F7FA / #3A3A3C |
| glass | rgba(58,58,60,.55) + blur 24 + 0.5 pt white 14 % border | rgba(255,255,255,.62) + blur 24 + 0.5 pt black 8 % border |

Radii: note/row cards 22, grouped lists & big cards 26, bottom buttons 27 (h 54), top-bar buttons 24 (h 48), segmented 20/17 (h 40), small segmented 18/15 (h 30), chips 18 (h 36), alert 28, multi-entry outline 30. Page side padding 16; vertical gaps 10 between cards, 16 between blocks.

---

## 8. Open questions for the user (not decided by the design)

1. Pasted-CSV rows that import cleanly: the design assumes they become **real transactions that change balances** (like transcription), unlike 3.0 file import (history only). Confirm before implementing.
2. English terms marked † should be matched to the strings 3.0 already ships.
3. Error states for "clipboard empty / not CSV" reuse the 3.0 import format-error page; no new screen was drawn.
