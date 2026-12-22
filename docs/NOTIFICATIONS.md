# In-app notifications

Sign in, select the intended workspace and open **Notifications** beside the current module heading. The badge counts unread items. The app checks when opened, when returning to a visible tab and every minute while visible. **Check now** refreshes immediately.

Use **Alert category** or **Unread only** to narrow the displayed items. **Mark read** acknowledges one item. **Mark visible as read** applies only to unread items currently shown by the filters. Opening an item marks it read and takes you to the relevant module. Use its reference or name to find the record. This does not confirm an order, change a payment or record treatment.

Read status belongs to one account in one workspace. A changed order state or replacement forecast gets a new alert. The list shows the current state, not a permanent history. It returns up to 100 items with unread and higher-priority alerts first. Filters operate on that page. The badge counts all unread items.

## Rules

| Category | When it appears |
| --- | --- |
| Orders | Active reservations, confirmed collections, disputes and recent order outcomes. Expired holds disappear. |
| Stock | An eligible offer has five or fewer packs available after reservations. This pilot threshold measures saleable packs, not physical stock. |
| Crops | A recorded planting date falls within seven days including today, or a forecast harvest window overlaps those days. |
| Weather | The latest saved forecast is under 24 hours old, crosses a site threshold and falls within the next seven calendar days including today. Workers see assigned sites only. |
| Animal care | The latest recorded vaccination, treatment or examination of each type has a follow-up due within seven days or overdue for a currently owned animal. |
| Transport | Vehicle bookings and current quote requests or replies. |
| Payments | Simulated payment changes for the buyer and individual shares for each recipient. |
| Disputes | Buyer case status or a pending case for an eligible independent reviewer. |
| Reviews | New feedback for the provider. The inbox excludes private comments. |

Dates use Africa/Maseru. Recent outcomes use a 30-day window. Weather alerts reflect saved thresholds and are not official warnings. Acknowledging in Weather removes the relevant inbox item. Reading the inbox alone leaves the Weather record unchanged. Animal reminders use recorded dates only. They do not recommend medicines or calculate doses.

## Delivery boundary

No SMS, email, WhatsApp or background push is enabled. The existing external outbox stays separate from inbox read state. Before adding an external channel, define per-recipient opt-in, approved contact details and message templates, then use a channel-specific delivery record with a unique event key and independent retries.
