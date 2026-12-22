# Finance pilot · Phase 12

Use a disposable installation at revision 013 and fictional values. This pilot records enquiries and local payment comparisons. It cannot decide a loan, issue a policy, disburse funds, debit an account or contact an outside provider.

## Set up a test reviewer

Create a farmer and a separate test reviewer in different browser profiles. Use a buyer account for the reviewer's isolated workspace. The database operator enrols a dedicated reviewer after checking the account. In psql, set reviewer_email to the synthetic email and run the following as the migration owner.

```sql
INSERT INTO ifarm.finance_partner(person,title,kind,valid_to)
SELECT person,'Example lending desk','loan',current_date+60
FROM ifarm.login_profile WHERE email=lower(:'reviewer_email');

INSERT INTO ifarm.finance_partner(person,title,kind,valid_to)
SELECT person,'Example cover desk','insurance',current_date+60
FROM ifarm.login_profile WHERE email=lower(:'reviewer_email');
```

Each insert should create one row. Set disabled_at to now() to suspend that enrolment. Only the enrolled account in its home workspace can review its assigned enquiries.

## Request a review

1. Open **Finance** as a farm owner. Select a loan enquiry or insurance quote, choose a test reviewer, purpose and requested amount in maloti. For insurance this means desired cover. The API stores whole lisente.
2. Agree to share the request. The reviewer sees the request ID, type, purpose, amount, status and expiry. No location, passport, financial history, identity document, phone number or bank details are included.
3. In the reviewer's profile, refresh Finance and start the review. Refresh the owner workspace to see the new status. The owner can withdraw at any point before closure.
4. Close without a decision in the reviewer workspace. Closure, withdrawal or expiry after 720 hours removes the enquiry from the inbox. Refresh to see changes. Previously viewed information cannot be recalled. The owner retains the enquiry history.

## Exercise the iPay simulation

Use a separate buyer and a farmer seller. Reserve produce and let the seller confirm and record a simulated collection in Orders. Each collected seller order is tested separately, including split purchases.

Open Finance as the buyer. The server recomputes the original LSL total from order lines and checks it against the displayed amount. Try a decline first, then an exact match or a one-sente discrepancy. A decline permits a fresh attempt. An exact match or discrepancy stops additional attempts for that sale. Repeating an identical request with its original key returns the original reference.

Refresh Finance as the seller. Review the comparison. Acknowledging a discrepancy leaves it unresolved. All references are synthetic and use the TEST- prefix. Neither the sale state, cash ledger nor inventory is changed. No verified provider event is generated. Exclude the ipay-simulation provider from any future real payment reporting.

## Before connecting external services

The local simulator tests iFarm behaviour only. It has no network client, provider sandbox certification, application keys or webhook route. A future integration needs merchant and application mapping, authenticated test requests, independently verified provider events, settlement reconciliation, dispute and refund handling, and approval before live activation. LoanHub and insurance integrations also need separately agreed access, retention and decision workflows.
