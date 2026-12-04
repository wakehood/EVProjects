# EV Display: Free Trial and Unlock Purchase Test Plan

Tester: ____________________  Date started: ____________

| Item | Value |
|------|-------|
| App version / build | |
| Device and iOS version | |
| Simulator or physical device | |
| Xcode version | |

## 1. Setup

### 1.1 Local testing (Xcode run)

1. Edit Scheme, Run, Info: **Build Configuration = Debug**. The test hooks do not exist in Release.
2. Edit Scheme, Run, Options: **StoreKit Configuration = `com.evdisplay.storekit`**.
3. Edit Scheme, Run, Arguments, Arguments Passed On Launch: use **only the argument a test calls for**. Untick or delete all others, because `-TrialStartDaysAgo` overrides `-ResetTrial`.

### 1.2 Test hooks (Debug builds only)

| Argument | Effect |
|----------|--------|
| `-ResetTrial 1` | Deletes the saved trial start date. The next launch starts a fresh 30-day trial. |
| `-TrialStartDaysAgo N` | Sets the trial start date to N days ago (0 = fresh, 15 = halfway, 29 = last day, 30 or more = expired). |

Arguments only last for that Xcode run. The spelling is exact, with no spaces inside the name: `-TrialStartDaysAgo 31`.

### 1.3 Reset between tests

- [ ] Clear fake purchases: Debug, StoreKit, Manage Transactions, select the transaction, delete it.
- [ ] Set the scheme argument for the next test.
- [ ] Note: deleting the app does **not** reset the trial. The start date is in the Keychain. Use `-ResetTrial 1` (or erase the simulator).

### 1.4 What to look for

- **Banner:** below the MCU card. Scroll down if needed. Reads "Free trial: N days left · Unlock".
- **Trial sheet:** opens from the banner, title "Unlock EV Display", close (X) button in the corner.
- **Expired paywall:** full screen, title "Your free trial has ended", no close button.
- **Restore Purchase:** on both versions of the unlock screen.

## 2. Core tests

### T1. Buy right away

- Setup: `-ResetTrial 1`. No fake purchases.
- Steps:
  1. Launch. Scroll to the banner.
  2. Confirm the banner says 30 days left.
  3. Tap the banner. Confirm the price shows on the Unlock button.
  4. Tap Unlock and confirm the purchase.
- Expected: the sheet closes, the dashboard stays, the banner disappears. After relaunching with no arguments, the banner stays gone.

| Result | Date | Notes |
|--------|------|-------|
| [ ] Pass  [ ] Fail | | |

### T2. Trial expired, delete the app, reinstall: still locked

- Setup: `-TrialStartDaysAgo 31`. No fake purchases.
- Steps:
  1. Launch. Confirm the full-screen paywall with no close button.
  2. Stop the app and delete it from the device.
  3. **Remove the argument** from the scheme.
  4. Run again.
- Expected: the paywall still appears. The trial does not restart.

| Result | Date | Notes |
|--------|------|-------|
| [ ] Pass  [ ] Fail | | |

### T3. Buy halfway through the trial

- Setup: `-TrialStartDaysAgo 15`. No fake purchases.
- Steps: launch, confirm "15 days left", tap the banner, buy.
- Expected: same result as T1. Banner gone, dashboard stays.

| Result | Date | Notes |
|--------|------|-------|
| [ ] Pass  [ ] Fail | | |

### T4. Buy after the trial has expired

- Setup: `-TrialStartDaysAgo 31`. No fake purchases.
- Steps: launch, confirm the paywall, tap Unlock, confirm the purchase.
- Expected: the dashboard appears with no banner. Relaunching with no arguments still shows the dashboard.

| Result | Date | Notes |
|--------|------|-------|
| [ ] Pass  [ ] Fail | | |

### T5. Recover a purchase after deleting and reinstalling

Two parts. Local testing is **not** reliable for this: in an earlier run, the app saw no purchase after a reinstall, even though Manage Transactions still listed one.

- Part A (local, for the record):
  1. Do T4. Delete the app. Remove the argument. Run again. Do not clear transactions.
  2. Record what happens.
  3. If the paywall shows, tap Restore Purchase and record the message.
- Part B (TestFlight, the real check):
  1. Install from TestFlight and make a sandbox purchase (no charge).
  2. Delete the app and reinstall from TestFlight.
- Expected (Part B): the app unlocks on launch, or the paywall appears and Restore Purchase unlocks it. Either one passes.

| Part | Result | Date | Notes |
|------|--------|------|-------|
| A (local) | [ ] Pass  [ ] Fail  [ ] As expected: not recovered | | |
| B (TestFlight) | [ ] Pass  [ ] Fail | | |

## 3. Additional tests

### T6. Buy while connected

- Setup: `-TrialStartDaysAgo 15`. Connect to the MCU (or start Demo Mode).
- Steps: with data flowing, tap the banner and buy.
- Expected: live data (or Demo Mode) continues with no reconnect or restart. The banner disappears.

| Result | Date | Notes |
|--------|------|-------|
| [ ] Pass  [ ] Fail | | |

### T7. Cancel the purchase

- Setup: `-TrialStartDaysAgo 15` (sheet) and again with `-TrialStartDaysAgo 31` (paywall).
- Steps: tap Unlock, then cancel on the purchase sheet.
- Expected: back on the unlock screen, no error message, Unlock button usable again, nothing purchased.

| Screen | Result | Date | Notes |
|--------|--------|------|-------|
| Trial sheet | [ ] Pass  [ ] Fail | | |
| Expired paywall | [ ] Pass  [ ] Fail | | |

### T8. Offline with the trial expired

- Setup: `-TrialStartDaysAgo 31`. Turn on Airplane Mode before launch (on a physical device).
- Steps: launch and look at the paywall. Then turn Airplane Mode off and see whether the screen recovers without relaunching.
- Expected: the paywall appears. The price may be missing and a message may show. **Record whether a retry is possible.** There is no retry button, so a relaunch may be needed.

| Result | Date | Notes |
|--------|------|-------|
| [ ] Pass  [ ] Fail  [ ] Stuck until relaunch | | |

### T9. First launch with no network

- Setup: `-ResetTrial 1`, Airplane Mode on.
- Steps: launch.
- Expected: the trial starts normally and the banner shows 30 days left.

| Result | Date | Notes |
|--------|------|-------|
| [ ] Pass  [ ] Fail | | |

### T10. Refund

- Setup: complete T4 so a purchase exists.
- Steps: in Debug, StoreKit, Manage Transactions, refund the purchase. Relaunch if the app does not react.
- Expected: access is removed. The app goes back to the trial banner or the paywall, depending on the trial date.

| Result | Date | Notes |
|--------|------|-------|
| [ ] Pass  [ ] Fail | | |

### T11. Day boundaries

| Argument | Expected | Result | Notes |
|----------|----------|--------|-------|
| `-TrialStartDaysAgo 29` | Banner reads "1 day left" | [ ] Pass  [ ] Fail | |
| `-TrialStartDaysAgo 30` | Expired paywall | [ ] Pass  [ ] Fail | |

### T12. Ask to Buy (purchase pending approval)

- Setup: `-TrialStartDaysAgo 31`. Turn on Ask to Buy in the StoreKit configuration file (Editor menu).
- Steps: tap Unlock and confirm. Then approve the pending purchase in Manage Transactions.
- Expected: while pending, the app shows **nothing** (known gap). After approval, the app unlocks. Record what the customer sees while waiting.

| Result | Date | Notes |
|--------|------|-------|
| [ ] Pass  [ ] Fail  [ ] Gap confirmed | | |

### T13. Trial ends while the app is open

- Setup: `-TrialStartDaysAgo 29`. Launch, then leave the app open.
- Steps: change nothing in the app. Move the phone date forward two days, return to the app, then relaunch.
- Expected: the app stays unlocked until it is relaunched (known behavior). After relaunch, the paywall appears. **Set the date back to automatic afterwards.**

| Result | Date | Notes |
|--------|------|-------|
| [ ] As expected  [ ] Different | | |

## 4. Known limits (observe and record, do not fix)

| # | Limit | Observed? | Notes |
|---|-------|-----------|-------|
| L1 | Setting the device clock backward extends the trial. | [ ] Yes  [ ] No | |
| L2 | The trial date is not shared across devices. A second device gets its own 30 days. | [ ] Yes  [ ] No | |
| L3 | A new device or full wipe starts a new trial. | [ ] Yes  [ ] No | |

## 5. Before submitting to App Review

- [ ] T1 through T4 pass.
- [ ] T5 Part B passes on TestFlight.
- [ ] Scheme has **no** launch arguments ticked.
- [ ] Review notes mention the banner and its location (scroll to the bottom of the dashboard).
- [ ] Firmware gate (`minimumFirmware`) is 1.3.8 in `MCUConstants.swift`.
- [ ] Customer-facing name reads "EV Display" everywhere.

## 6. Summary

| Total tests | Passed | Failed | Open issues |
|-------------|--------|--------|-------------|
| | | | |

Notes / follow-ups:

