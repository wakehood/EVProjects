# Trial and Purchase Test Plan: Changes to Make

Running list of edits to `TrialPurchaseTestPlan.docx`. Keep testing with the current document and make these changes in one batch afterwards, then regenerate and bump the version.

Format: `D#` = document change, `C#` = code follow-up found while testing (not a document edit).

## Document changes

| # | Where | Change | Found |
|---|-------|--------|-------|
| D7 | Setup, test hooks table and every Argument line | Say explicitly that the argument starts with a hyphen and is typed as one line, for example `-TrialStartDaysAgo 29`. T13 first failed on 7 Dec 2026 because the scheme had `TrialStartDaysAgo 29` without the hyphen, so the app ignored it. Also add "turn Ask to Buy off again" as a checklist item after T12. | 7 Dec 2026 |

| D8 | T13 | Step 2 says "move the date forward two days" and the time was changed instead. Spell it out: change the calendar **date** (for example from 7 Dec to 9 Dec), not the time of day. Move step 5 (Set Automatically back on) so it says "only after you have seen the paywall". | 7 Dec 2026 |

## Code follow-ups

| # | Related test | Issue | Status |
|---|--------------|-------|--------|
| C1 | T8 | No retry for loading the price. After an offline launch, the price may stay missing until the app is relaunched. | Open. T8 run locally 4 Dec 2026 showed the price offline because Xcode's StoreKit file supplies it, so this was NOT tested. Needs a build that fetches the price from Apple (TestFlight) |
| C2 | T12 | No message from the app while an Ask to Buy purchase is pending. | Partly tested 7 Dec 2026. Apple's own dialog tells the customer "A request to buy 'Full Unlock' will be sent to your parent or guardian.", which softens the gap. Still to record: what the unlock screen shows after tapping Ask, and whether the app unlocks by itself after approval. |
| C3 | T1, T3, T4 | After a verified purchase, `currentEntitlements` came back empty on a physical device, so the sheet stayed open and the banner stayed. Fixed 4 Dec 2026: the purchase now sets the status directly from the verified transaction. Temporary `[TEMP-DIAG]` logging was removed 7 Dec 2026. | T1 verified on device 4 Dec 2026 (sheet closes, banner gone, stays gone after relaunch). Re-check in T3 and T4. |
| C4 | T4 | After a purchase in the expired state, stop and run again: `currentEntitlements` returned nothing at launch (log showed only `checking entitlements`) even though Manage Transactions listed the purchase, so the paywall came back. 4 Dec 2026: added a fallback that also checks the latest transaction for the product. | T4 verified on device 4 Dec 2026: relaunch recognises the purchase via the fallback (currentEntitlements was empty, latest transaction found it). Keep the fallback in shipping code. Re-run T5 Part A to see whether it also recovers after a reinstall. |

## Done

| # | Where | Change | Status |
|---|-------|--------|--------|
| D1 | T1 to T13, "Setup" line | Split the argument from the precondition. Write "Argument: `-ResetTrial 1`" and, separately, "Before the test: clear fake purchases (Debug, StoreKit, Manage Transactions)". At the moment they share one line, which reads as if "no fake purchases" is part of the argument. | Applied in v1.1 (7 Dec 2026) |
| D2 | T5 Part A | State what actually happens. Xcode local testing deletes the app's test purchases when the app is deleted (confirmed 4 Dec 2026: the transaction vanished from Manage Transactions), so Part A is expected to show the paywall. Part A cannot test recovery; only Part B (TestFlight sandbox) can. Consider marking Part A "informational". | Applied in v1.1 (7 Dec 2026) |
| D3 | T7 | Setup line is unclear ("-TrialStartDaysAgo with 15 (sheet), then again with 31 (paywall)"). Split into two labelled variants, each with its own argument line, numbered steps and expected result. | Applied in v1.1 (7 Dec 2026) |
| D4 | T8 | Add a note that with the StoreKit configuration selected the price loads from the local file, so offline behaviour cannot be tested in an Xcode run. Mark T8 as TestFlight only, or change the expected result accordingly. | Applied in v1.1 (7 Dec 2026) |
| D5 | T13 | The relaunch must be done with the `-TrialStartDaysAgo 29` argument removed. If it stays in the scheme, the app rewrites the start date to 29 days before the (moved) clock on every launch, so the trial never expires. Add "Stop, remove the argument, run again" before the relaunch step. | Applied in v1.1 (7 Dec 2026) |
| D6 | T12 | Fix the Ask to Buy setup. In Xcode, open the StoreKit configuration file, select Configuration Settings in the left pane, and enable Ask to Buy under Purchase Options (not the Editor menu). In the app, choose Ask on the permission dialog. In Manage Transactions, Control-click the pending transaction and choose Approve. Turn Ask to Buy off afterwards. | Applied in v1.1 (7 Dec 2026) |

