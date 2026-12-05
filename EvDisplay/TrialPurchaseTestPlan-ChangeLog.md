# Trial and Purchase Test Plan: Changes to Make

Running list of edits to `TrialPurchaseTestPlan.docx`. Keep testing with the current document and make these changes in one batch afterwards, then regenerate and bump the version.

Format: `D#` = document change, `C#` = code follow-up found while testing (not a document edit).

## Document changes

| # | Where | Change | Found |
|---|-------|--------|-------|
| D1 | T1 to T13, "Setup" line | Split the argument from the precondition. Write "Argument: `-ResetTrial 1`" and, separately, "Before the test: clear fake purchases (Debug, StoreKit, Manage Transactions)". At the moment they share one line, which reads as if "no fake purchases" is part of the argument. | 4 Dec 2026 |

## Code follow-ups

| # | Related test | Issue | Status |
|---|--------------|-------|--------|
| C1 | T8 | No retry for loading the price. After an offline launch, the price may stay missing until the app is relaunched. | Open, not yet confirmed by testing |
| C2 | T12 | No message while an Ask to Buy purchase is pending. | Open, not yet confirmed by testing |

## Done

(Move items here after they are applied.)
