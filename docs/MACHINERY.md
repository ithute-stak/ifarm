# Farm machinery · Phase 18

Use fictional equipment in a disposable pilot. **Machinery** is available to registered owners and managers. A record associates an asset with an existing farm site. It does not establish legal ownership.

## Register a tractor

1. Owners open **Register machinery**. If the tractor is already in Logistics, select it under Equipment source. Its resource ID, hourly rate and reservations stay intact. Otherwise select New private equipment and choose the site. Transport vehicles remain in Logistics.
2. Enter a workspace-unique tag, acquisition date, cost, residual value, useful life in months and service due date. Check the figures before saving. Asset terms are fixed in this pilot.
3. To make private equipment available for rent, use **Offer for hire**. To remove it, resolve open bookings and unlist it in Logistics.

## Record use and costs

Enter activities in date order. For example, 90 minutes and 6 litres give 4 litres per hour. If M120 was paid for that use, select **Record a paid cost**, confirm it has not been entered elsewhere and save. This posts M120 to the farm cashbook on the activity date. A retry of the same request does not create another expense. Do not add a separate manual cash entry.

Totals include all recorded activity. Paid cost per operating hour includes recorded service and repairs. Fuel consumption uses reported litres and minutes. Logistics bookings do not automatically imply actual running time, payment or fuel consumption. The activity list displays the latest 50 events.

## Service and downtime

- The service reminder appears on or after the due date. Log completed service with a later due date. Reminders alone do not block rentals.
- Report a breakdown to remove the equipment from available rentals and block requests, acceptance and handover. Existing bookings remain visible. Contact affected renters separately. Cancellations and returns still work.
- Owners record a completed repair to clear the breakdown. A suspended listing resumes automatically. Repair does not move the scheduled service date.
- Managers may record usage, service and breakdowns, including confirmed costs. Only owners can register, publish or restore equipment. There is no automatic notification or money transfer.

## Value estimate

The pilot spreads acquisition cost less residual value over the entered useful life. It uses completed months from PostgreSQL age on the Lesotho reporting date, rounds cumulative depreciation to lisente and caps the estimate at the residual floor. For example, M12,000 cost less M2,000 residual over 100 months gives M100 per completed month. Acquisition and depreciation are informational and do not create cash entries. This estimate excludes revaluations, disposals and statutory accounting adjustments.
