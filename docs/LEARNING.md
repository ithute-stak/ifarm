# Farmer learning and extension pilot

Use fictional data only. The three guides explain iFarm workflows. The Sesotho drafts need local language review before field use. The interface controls are in English.

1. Sign in with a registered account and open **Learn**. Pick English or Sesotho. Search the title or text and save lessons to find them again under **Saved only**.
2. Try **Counting egg trays**. Of 93 eggs collected, three were rejected. Choose three trays of 30. A correct answer completes the lesson in this workspace. Switching languages keeps progress. This exercise makes no stock changes.
3. Open **Ask an extension adviser** when an adviser is available. Pick the adviser, enter a fictional question and check the sharing box. The selected adviser sees the question, lesson, language, ticket identifier and access deadline. Avoid personal details in the message.
4. The adviser opens **Learn** in their home workspace, checks **Adviser inbox** and sends one reply. The farmer uses **Refresh lessons** to see it under **My questions**. There are no external notifications.
5. A reply, withdrawal or 30-day expiry ends inbox access on the next read. Withdrawal cannot recall material already seen. The pilot retains the question and any reply in the author's history. A disabled adviser cannot reply. Withdraw an unavailable question before sending it to someone else.

## Operator setup

Apply migration 015. Use the existing soil provider enrolment process for a dedicated pilot adviser account. Check the person's scope and willingness to answer questions first. From an administrative database session, bind the verified provider UUID as the parameter below. Only active adviser entries are eligible. Existing providers default to disabled for this service.

```sql
UPDATE ifarm.soil_provider SET extension_enabled = true
WHERE id = :provider_id AND role = 'adviser' AND disabled_at IS NULL;
```

Check that exactly one row changed. Set extension_enabled to false to suspend access. Re-enabling restores unexpired pending assignments. Use disposable test accounts and destroy the pilot database after testing. Field rollout still requires reviewed content, adviser coverage, retention rules and support procedures.
