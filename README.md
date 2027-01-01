# SimpleLedger

A local-first iPhone ledger with AI-powered entry. Built with SwiftUI + SwiftData.

<p align="center"><img src="docs/transactions.png" width="300" alt="The Transactions page for one month: total spending, spending by category and the records of each day"></p>

<p align="center"><em>Demo data.</em></p>

<p align="center">▶️ <a href="https://youtube.com/shorts/0eN0T6LekY4">Watch the 50-second demo on YouTube</a> (recorded in v3.0 with the Classic interface)</p>

Type a note the way you'd text a friend — *"Chicken rice at canteen 5.5 cash"* — and SimpleLedger turns it into a transaction with the amount, category and account filled in. **Nothing is saved until you confirm.**

## Features

- **AI entry from plain-language notes.** Works with OpenAI, DeepSeek, Qwen, Claude or any OpenAI-compatible endpoint. One note can hold several transactions.
- **Or use your own AI chat, no API key needed.** Copy a ready-made prompt with your notes into an assistant such as Gemini or Claude, then paste its answer back to review. If an amount or account is missing, the prompt has the assistant ask you first.
- **You stay in control.** AI results are only suggestions; each one is reviewed and confirmed before it is recorded.
- **Fix a note before converting it.** Edit its text in place; an AI chat answer based on the old text is skipped, not recorded.
- **Chat interface.** Say what you spent; the app asks for one missing detail at a time and records only what you agree to. Tap any record on the confirmation card to edit it or leave it out. The earlier Classic interface is still in *Settings* but no longer updated since v3.14.
- **Correct yourself by replying.** Swipe a message to reply to it: "porridge 3 SGD cash", then "chicken rice", becomes one record.
- **Quick manual entry** for when you'd rather type it yourself.
- **Accounts with multiple currencies** (SGD, JPY, CNY, MYR and TWD), with balance sync and adjustments. Pay in one currency from an account in another; no exchange rates are guessed.
- **Purchases in any other currency** (USD, AUD…) keep their original price and count as spending once you enter what your account was actually charged.
- **Spending by period and category:** today, month, year or a custom range, with a detail view per category.
- **Ledger search** by content, merchant, notes or amount, across all dates.
- **CSV export and import.** Import skips records already in the ledger, and a whole import can be undone.
- **Full backup and restore** in one file. It is checked before anything is replaced, and never contains API keys.
- **Daily reminder** with the number of expenses recorded yesterday.
- **Transport fare reminder** in the evening: type the amount right in the notification to record it, or add a missed day from the home page.
- **English and Chinese** interface.

## Privacy and correctness

- Everything is stored on the iPhone with SwiftData. No account, no server, no sync.
- Note text is sent to the AI service only when you tap *Convert with AI*. API keys are kept in the Keychain (this device only).
- Money is stored as integer minor units (`Int64`) — no floating point anywhere in the money path.
- Balances, summaries and CSV are computed by local, deterministic code, never by the AI.
- Data-model changes use versioned SwiftData migrations with a snapshot taken before upgrading.

## Tech

Swift · SwiftUI · SwiftData · Swift Testing · XCTest UI tests · Keychain · UserNotifications

| Folder | What's inside |
|---|---|
| `SimpleLedger/Features/` | SwiftUI screens |
| `SimpleLedger/Parsing/` | AI prompts, requests and response validation |
| `SimpleLedger/Transcription/` | Note → candidate → confirmed transaction workflow |
| `SimpleLedger/Finance/` | Balances, summaries, date ranges |
| `SimpleLedger/Models/` | SwiftData models, currency and location tables |
| `SimpleLedgerTests/`, `SimpleLedgerUITests/` | Unit and UI tests |
| `scripts/` | Demo-video recording and post-production |

## Running it

1. Open `SimpleLedger.xcodeproj` in Xcode (iOS 27.2 SDK).
2. Choose an iPhone simulator and press ⌘R.
3. To try AI entry, add an API key in *Settings → AI Service*.

The demo video linked above was recorded automatically by a UI test: `scripts/record_demo.sh`.

---

© Niu Yanbo. All rights reserved. The code is shared for viewing; please ask before reusing it.
