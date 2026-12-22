"""Exercise local sign-up, farm creation and a private worker invitation."""

import os
from secrets import token_urlsafe
from uuid import uuid4
from playwright.sync_api import sync_playwright


def module(page, name):
    toggle = page.get_by_role("button", name="Modules", exact=True)
    if page.viewport_size["width"] <= 900:
        toggle.click()
    page.get_by_role("navigation").get_by_role("button", name=name, exact=True).click()


def run():
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=os.getenv("CHROMIUM_PATH"))

        def create(role, width):
            page = browser.new_page(viewport={"width": width, "height": 850})
            page.set_default_timeout(7000)
            page.goto("http://127.0.0.1:3000")
            page.get_by_role("button", name="Create account").click()
            page.get_by_label("Your name").fill(role + " Test")
            page.get_by_label("Start as").select_option(role)
            page.get_by_label("Workspace name").fill(role + " account")
            mail = str(uuid4()) + "@example.org"
            secret = token_urlsafe(24)
            page.get_by_label("Email", exact=True).fill(mail)
            page.get_by_label("New password").fill(secret)
            page.get_by_role("button", name="Create account").click()
            page.get_by_text("I saved the code").click()
            page.get_by_role("button", name="Account", exact=True).wait_for()
            return page, mail, secret

        owner, mail, password = create("farmer", 1180)
        owner.get_by_role("searchbox", name="Find a module").fill("tractor")
        assert owner.get_by_role("navigation").get_by_role("button").count() == 1
        owner.get_by_role("button", name="Machinery", exact=True).click()
        owner.get_by_text("Register a farm first.").wait_for()
        module(owner, "Overview")
        owner.get_by_text("Set up a farm").click()
        owner.get_by_text("Register a farm").click()
        for label, value in [
            ("Farm name", "Highland"),
            ("Village", "Peka"),
            ("Private longitude", "28"),
            ("Private latitude", "-29"),
            ("Public pickup area", "Square"),
            ("Pickup longitude", "27.9"),
            ("Pickup latitude", "-28.8"),
        ]:
            owner.get_by_label(label, exact=True).fill(value)
        owner.get_by_text("Save farm").click()
        owner.get_by_text("Add a stock lot").wait_for()
        owner.get_by_text("Pickup map privacy").click()
        owner.once("dialog", lambda dialog: dialog.accept())
        owner.get_by_text("Publish pickup pin").click()
        owner.get_by_text("Hide pickup pin").click()
        owner.get_by_text("Publish pickup pin").wait_for()
        # Land workspace
        module(owner, "Land")
        owner.locator(".plotMap").wait_for()
        owner.locator(".plotMap").click(position={"x": 130, "y": 140})
        owner.get_by_text("Undo point").click()
        for x, y in [(28, -29), (28.001, -29), (28.001, -29.001), (28, -29.001)]:
            owner.get_by_label("Corner longitude").fill(str(x))
            owner.get_by_label("Corner latitude").fill(str(y))
            owner.get_by_text("Add corner", exact=True).click()
        owner.get_by_label("Field name").fill("West")
        owner.get_by_text("Save boundary").click()
        owner.get_by_text("Field journal").wait_for()
        owner.get_by_label("Activity date").fill("2026-01-01")
        owner.get_by_label("Soil pH").fill("6.4")
        owner.get_by_label("Notes").fill("Soil sample")
        owner.get_by_text("Save activity").click()
        owner.get_by_text("Soil sample", exact=False).wait_for()
        owner.get_by_text("Private land documents").click()
        owner.get_by_label("Document title").fill("Lease record")
        owner.locator("input[type=file]").set_input_files(
            {
                "name": "test.pdf",
                "mimeType": "application/pdf",
                "buffer": b"%PDF-1.4\n% sample\n%%EOF",
            }
        )
        owner.get_by_text("Store PDF").click()
        with owner.expect_download() as saved:
            owner.get_by_text("Download PDF").click()
        assert saved.value.path().read_bytes() == b"%PDF-1.4\n% sample\n%%EOF"
        owner.set_viewport_size({"width": 390, "height": 850})
        assert owner.evaluate("document.documentElement.scrollWidth <= innerWidth")
        owner.set_viewport_size({"width": 1180, "height": 850})
        staff, reviewer_email, _ = create("buyer", 390)
        for page in (owner, staff):
            page.get_by_role("button", name="Account", exact=True).click()
        account = staff.locator("code").first.inner_text()
        owner.get_by_label("Recipient account ID").fill(account)
        owner.get_by_text("Create invitation").click()
        owner.get_by_text("Hide code").wait_for()
        code = owner.locator("code").last.inner_text()
        staff.get_by_label("Private invitation code").fill(code)
        staff.get_by_text("Join workspace").click()
        staff.get_by_text("Switch workspace", exact=True).click()
        staff.get_by_text("No lots at your assigned site yet.").wait_for()
        assert staff.evaluate("document.documentElement.scrollWidth <= innerWidth")
        assert staff.get_by_text("Register a farm").count() == 0
        module(owner, "Production")
        owner.get_by_text("Register a flock or herd").click()
        owner.get_by_label("Group name").fill("Highland layers")
        owner.get_by_label("Opening headcount").fill("100")
        owner.get_by_label("Opening laying hens").fill("80")
        owner.get_by_text("Register group", exact=True).click()
        owner.get_by_text("Daily animal production").wait_for()
        module(staff, "Production")
        staff.get_by_label("Feed used (kg)").fill("10")
        staff.get_by_label("Gross eggs").fill("93")
        staff.get_by_label("Rejected eggs").fill("3")
        staff.get_by_text("Save daily record").click()
        staff.get_by_text("90 each usable").wait_for()
        assert staff.get_by_text("Farm cash summary").count() == 0
        assert staff.get_by_text("Review and offer for sale").count() == 0
        assert staff.evaluate("document.documentElement.scrollWidth <= innerWidth")
        owner.get_by_text("Refresh", exact=True).click()
        owner.get_by_text("Review and offer for sale").click()
        owner.get_by_label("Pack name").fill("Tray")
        owner.get_by_label("Price per pack (lisente)").fill("6000")
        owner.get_by_label("Offer ends (device time)").fill("2099-01-01T12:00")
        owner.get_by_text("Publish offer").click()
        owner.get_by_text("Offer published.").wait_for()
        owner.get_by_text("Record income or an expense").click()
        owner.get_by_label("Category").fill("Feed")
        owner.get_by_label("Amount (lisente)").fill("5000")
        owner.get_by_text("Save cash entry").click()
        owner.get_by_text("Costs M50.00").wait_for()
        module(owner, "Farm")
        owner.get_by_text("3 packs offered").wait_for()
        owner.get_by_text("Sign out").click()
        owner.get_by_label("Email", exact=True).fill(mail)
        owner.get_by_label("Password", exact=True).fill(password)
        owner.get_by_role("button", name="Sign in").click()
        owner.get_by_text("Add a stock lot").wait_for()
        owner.set_viewport_size({"width": 375, "height": 800})
        module(owner, "Livestock")
        owner.get_by_text("Register an animal", exact=True).click()
        tag = str(uuid4())
        for label, value in [
            ("Breed", "Highland"),
            ("Birth date", "2021-01-01"),
            ("Markings", "White nose"),
            ("Proof reference", "Example"),
            ("Tag issuer", "Pilot"),
            ("Tag number", tag),
        ]:
            owner.get_by_label(label, exact=True).first.fill(value)
        owner.get_by_text("Create passport", exact=True).click()
        owner.get_by_alt_text("Download passport QR code").wait_for()
        owner.get_by_text("Record weight or breeding").click()
        owner.get_by_label("weight date").fill("2025-01-01")
        owner.get_by_label("Weight (kg)", exact=True).fill("205")
        owner.get_by_text("Save weight", exact=True).click()
        owner.get_by_text("2025-01-01 · 205 kg").wait_for()
        assert owner.evaluate("document.documentElement.scrollWidth <= innerWidth")
        from sqlalchemy import create_engine, text

        vet, _, _ = create("buyer", 390)
        module(vet, "Animal health")
        vet.get_by_text("Register as a veterinary provider").click()
        licence = str(uuid4())
        for label, val in [
            ("Practice name", "Sample Leribe"),
            ("Licensing body", "Example"),
            ("Licence number", licence),
            ("Licence valid until", "2099-01-01"),
            ("Credential reference", "test"),
        ]:
            vet.get_by_label(label, exact=True).fill(val)
        vet.get_by_label("Service area").select_option("Leribe")
        vet.get_by_text("Submit application").click()
        vet.get_by_text("Pending verification", exact=False).wait_for()
        with create_engine(os.environ["MIGRATION_URL"]).begin() as db:
            db.execute(
                text(
                    "select ifarm.verify_vet(p.id,l.person) from ifarm.professional p, ifarm.login_profile l where p.licence=upper(:licence) and l.email=:email"
                ),
                dict(licence=licence, email=reviewer_email),
            )
        module(owner, "Animal health")
        owner.get_by_label("Service district").select_option("Leribe")
        owner.get_by_label("Verified provider").select_option(
            label="Sample Leribe · Leribe · cattle"
        )
        owner.get_by_label("Symptoms and when").fill("Pilot observation")
        owner.get_by_label("I agree to share").check()
        owner.get_by_text("Send referral", exact=True).click()
        owner.get_by_text("Withdraw consent").wait_for()
        vet.get_by_text("Refresh health records").click()
        vet.get_by_text("Pilot observation", exact=True).wait_for()
        vet.get_by_label("Private assessment").fill("Example report")
        vet.get_by_label("Visit type").select_option("vaccination")
        vet.get_by_label("Follow-up date").fill("2098-01-01")
        vet.get_by_label("Passport entry shared").fill("Example vaccination")
        vet.get_by_text("Save visit and close referral").click()
        vet.get_by_text("Saved.", exact=True).wait_for()
        owner.get_by_text("Refresh health records").click()
        owner.get_by_text("Follow-up schedule").wait_for()
        owner.get_by_text("Upcoming · 2098-01-01").wait_for()
        owner.get_by_label("Verified provider").select_option(
            label="Sample Leribe · Leribe · cattle"
        )
        owner.get_by_label("Symptoms and when").fill("Clinic visit")
        owner.get_by_label("I agree to share").check()
        owner.get_by_text("Send referral", exact=True).click()
        owner.get_by_text("Withdraw consent").wait_for()
        vet.get_by_text("Refresh health records").click()
        vet.get_by_text("Clinic visit", exact=True).wait_for()
        vet.get_by_text("Receive stock", exact=True).click()
        vet.get_by_label("Supplier", exact=True).fill("Test supplier")
        vet.get_by_label("Batch code", exact=True).fill("LOT7")
        vet.get_by_label("Expiry date", exact=True).fill("2099-01-01")
        vet.get_by_label("Packs received").fill("2")
        vet.get_by_text("Save batch", exact=True).click()
        vet.get_by_text("2 of 2 packs", exact=False).wait_for()
        vet.get_by_text("Authorise clinic stock").click()
        vet.get_by_label("Available batch").select_option(index=1)
        vet.get_by_label("Packs to authorise").fill("1")
        vet.get_by_text("Authorise packs", exact=True).click()
        vet.get_by_label("Private visit assessment").fill("Test visit")
        vet.get_by_text("Dispense and close referral", exact=True).click()
        vet.get_by_text("1 of 2 packs", exact=False).wait_for()
        owner.get_by_text("Refresh health records").click()
        owner.get_by_text("batch LOT7", exact=False).wait_for()
        print("PASS clinic receipt, authorisation, dispensing and owner record")
        for page in (owner, vet):
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        print("PASS provider application, referral, visit and schedule")
        module(owner, "Insights")
        owner.get_by_text("Research sharing is off.").wait_for()
        owner.get_by_text("Highland layers", exact=True).wait_for()
        owner.get_by_label("I agree to include").check()
        owner.get_by_text("Join research pilot", exact=True).click()
        owner.get_by_text("Withdraw research consent").click()
        owner.get_by_text("Research sharing is off.").wait_for()
        assert owner.evaluate("document.documentElement.scrollWidth <= innerWidth")
        print("PASS insights, explicit research consent and withdrawal")
        lab, lab_email, _ = create("buyer", 390)
        adviser, adviser_email, _ = create("buyer", 390)
        with create_engine(os.environ["MIGRATION_URL"]).begin() as db:
            for email, role, title in [
                (lab_email, "lab", "Demo Soil Lab"),
                (adviser_email, "adviser", "Demo Adviser"),
            ]:
                db.execute(
                    text(
                        "insert into ifarm.soil_provider(person,role,title,valid_to,evidence) select person,:role,:title,current_date+60,'test' from ifarm.login_profile where email=:email"
                    ),
                    {"role": role, "title": title, "email": email},
                )
        module(owner, "Soil tests")
        owner.get_by_label("Farm field").select_option(index=1)
        owner.get_by_role("combobox", name="Laboratory").select_option(
            label="Demo Soil Lab"
        )
        owner.get_by_role("combobox", name="Field adviser").select_option(
            label="Demo Adviser"
        )
        owner.get_by_label("I agree to share this sample").check()
        owner.get_by_text("Request test", exact=True).click()
        owner.get_by_text("Mark collected", exact=True).click()
        owner.get_by_text("Collected", exact=True).wait_for()
        module(lab, "Soil tests")
        lab.get_by_text("Confirm receipt").click()
        lab.get_by_text("Record laboratory results").click()
        lab.get_by_label("Method reference").fill("Pilot A")
        lab.get_by_label("Reported pH").fill("6.5")
        lab.get_by_text("Submit report", exact=True).click()
        lab.get_by_text("pH 6.5", exact=True).wait_for()
        module(adviser, "Soil tests")
        adviser.get_by_label("Feedback for farmer").fill("Pilot feedback")
        adviser.get_by_label("Review on").fill("2099-02-01")
        adviser.get_by_text("Send advice").click()
        adviser.get_by_text("Pilot feedback", exact=True).wait_for()
        owner.get_by_text("Refresh soil tests").click()
        owner.get_by_text("Pilot feedback", exact=True).wait_for()
        for page in (owner, lab, adviser):
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        owner.once("dialog", lambda d: d.accept())
        owner.get_by_text("Withdraw sample consent").click()
        owner.get_by_text("Consent withdrawn", exact=True).wait_for()
        lab.get_by_text("Refresh soil tests").click()
        lab.get_by_text("No assigned samples yet.").wait_for()
        print("PASS field request, lab receipt, result, expert review and withdrawal")
        member, _, _ = create("farmer", 390)
        buyer, _, _ = create("buyer", 390)
        title = "Leribe pilot " + str(uuid4())[:8]
        module(owner, "Cooperatives")
        owner.get_by_text("Start a cooperative").click()
        owner.get_by_label("Public cooperative name").fill(title)
        owner.get_by_text("Create cooperative", exact=True).click()
        owner.get_by_text("Share my produce", exact=True).click()
        owner.get_by_text("Share offer", exact=True).click()
        owner.get_by_text("Stop sharing", exact=True).wait_for()
        for page in (member, buyer):
            module(page, "Cooperatives")
            page.locator("select").filter(
                has=page.locator("option", has_text=title)
            ).select_option(label=title)
        member.get_by_text("Request membership").click()
        member.get_by_text("Cancel application").wait_for()
        owner.get_by_text("Refresh cooperatives").click()
        owner.get_by_text("Accept member").click()
        owner.get_by_text("Participating workspaces · 2").wait_for()
        owner.get_by_text("Open a purchasing round").click()
        owner.get_by_label("Supply item").fill("Feed")
        owner.get_by_label("Order unit").fill("Bag")
        owner.get_by_label("Last day in Lesotho").fill("2099-01-01")
        owner.get_by_text("Open round", exact=True).click()
        owner.get_by_text("Feed · 0 × Bag").wait_for()
        member.get_by_text("Refresh cooperatives").click()
        member.get_by_label("My quantity").fill("5")
        member.get_by_text("Save quantity").click()
        member.get_by_text("Feed · 5 × Bag").wait_for()
        buyer.get_by_label("Packs needed").fill("2")
        buyer.get_by_text("Reserve 2 packs · M120.00").click()
        buyer.get_by_text("My cooperative orders").wait_for()
        for page in (owner, member, buyer):
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        print("PASS membership, shared stock, purchasing rounds and checkout")
        module(owner, "Logistics")
        owner.get_by_text("List a vehicle or equipment").click()
        tractor = "Tractor " + str(uuid4())[:8]
        owner.get_by_label("Listing name").fill(tractor)
        owner.get_by_label("Hourly rate (lisente)").fill("5500")
        owner.get_by_text("Publish listing", exact=True).click()
        owner.get_by_text(tractor, exact=True).wait_for()
        module(buyer, "Logistics")
        service = buyer.locator("article").filter(has_text=tractor)
        service.get_by_text("Request equipment").click()
        service.get_by_label("Start time").fill("2098-02-01T08:00")
        service.get_by_label("End time").fill("2098-02-01T09:30")
        service.get_by_text("Estimated charge · 2 h · M110.00").wait_for()
        service.get_by_text("Send booking request").click()
        buyer.get_by_text("Hiring · requested").wait_for()
        owner.get_by_role("button", name="Refresh logistics", exact=True).click()
        owner.get_by_text("Accept booking").click()
        owner.get_by_text("Providing · accepted").wait_for()
        buyer.get_by_role("button", name="Refresh logistics", exact=True).click()
        buyer.get_by_text("Hiring · accepted").wait_for()
        for page in (owner, buyer):
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        print("PASS equipment listing, quote and provider acceptance")
        reviewer, finance_email, _ = create("buyer", 390)
        with create_engine(os.environ["MIGRATION_URL"]).begin() as db:
            db.execute(
                text(
                    "insert into ifarm.finance_partner(person,title,kind,valid_to) select person,'Pilot lender','loan',current_date+60 from ifarm.login_profile where email=:email"
                ),
                {"email": finance_email},
            )
        owner.get_by_role("button", name="Refresh", exact=True).click()
        module(owner, "Orders")
        for action in ["confirmed", "collected"]:
            owner.once("dialog", lambda d: d.accept())
            owner.get_by_text("Mark " + action, exact=True).click()
        owner.get_by_text("seller · collected", exact=True).wait_for()
        module(owner, "Finance")
        owner.locator('select[name="partner"]').select_option(label="Pilot lender")
        owner.get_by_label("Loan amount").fill("1500.25")
        owner.get_by_label("I agree to share this request").check()
        owner.get_by_text("Submit enquiry", exact=True).click()
        owner.get_by_text("Withdraw enquiry").wait_for()
        module(reviewer, "Finance")
        reviewer.get_by_text("Start review", exact=True).click()
        reviewer.get_by_text("Close without decision").click()
        reviewer.get_by_text("Saved in the pilot.").wait_for()
        module(buyer, "Finance")
        buyer.locator('select[name="scenario"]').select_option("mismatch")
        buyer.get_by_text("Simulate M120.00", exact=True).click()
        buyer.get_by_text("Unresolved discrepancy").wait_for()
        owner.get_by_text("Refresh finance", exact=True).click()
        owner.get_by_text("Review complete. No credit or cover issued.").wait_for()
        owner.get_by_text("Mark comparison reviewed").click()
        owner.get_by_text("Reviewed ", exact=False).wait_for()
        owner.get_by_text("Unresolved discrepancy").wait_for()
        for page in (owner, buyer, reviewer):
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        print("PASS synthetic finance review and discrepancy tracking")
        module(owner, "Weather")
        owner.get_by_text("Enter a daily forecast").click()
        for label, value in [
            ("Minimum (°C)", "-2"),
            ("Maximum (°C)", "20"),
            ("Daily precipitation (mm)", "0"),
            ("Maximum wind (km/h)", "12"),
        ]:
            owner.get_by_label(label, exact=True).fill(value)
        owner.get_by_text("Save forecast", exact=True).click()
        owner.get_by_text("Low temperature", exact=True).wait_for()
        owner.get_by_text("Mark alert read").click()
        owner.get_by_text("Read by you").wait_for()
        module(staff, "Weather")
        staff.get_by_text("Mark alert read").wait_for()
        assert staff.get_by_text("Enter a daily forecast").count() == 0
        for page in (owner, staff):
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        print("PASS manual forecast and independent worker alerts")
        with create_engine(os.environ["MIGRATION_URL"]).begin() as db:
            db.execute(
                text(
                    "UPDATE ifarm.soil_provider SET extension_enabled=true WHERE title='Demo Adviser'"
                )
            )
        owner.set_viewport_size({"width": 375, "height": 850})
        module(owner, "Learn")
        owner.get_by_label("Lesson language").select_option("st")
        owner.get_by_text("Ho bala literei tsa mahe").wait_for()
        owner.get_by_label("Lesson language").select_option("en")
        owner.get_by_label("Search lessons").fill("egg trays")
        owner.get_by_text("Save lesson", exact=True).click()
        owner.get_by_text("Remove bookmark").wait_for()
        owner.get_by_role("button", name="3", exact=True).click()
        owner.get_by_text("Lesson completed", exact=True).wait_for()
        owner.get_by_text("Ask an extension adviser").click()
        owner.get_by_role("combobox", name="Extension adviser").select_option(
            label="Demo Adviser"
        )
        owner.get_by_label("Your question").fill("What about loose eggs?")
        owner.get_by_label("Share my question").check()
        owner.get_by_text("Send question", exact=True).click()
        owner.get_by_text("Withdraw question").wait_for()
        module(adviser, "Learn")
        adviser.get_by_label("Adviser reply").fill("Count them separately.")
        adviser.get_by_text("Send reply", exact=True).click()
        adviser.get_by_text("Saved.", exact=True).wait_for()
        owner.get_by_text("Refresh lessons").click()
        owner.get_by_text("Reply — Count them separately.").wait_for()
        for page in (owner, adviser):
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        print("PASS bilingual lesson, progress and private adviser reply")
        for page in (owner, adviser):
            module(page, "Districts")
            page.get_by_role("button", name="Mafeteng").click()
            page.get_by_role("heading", name="Mafeteng · Chicken eggs").wait_for()
            page.get_by_label("District product").select_option("MAIZE")
            page.get_by_label("Week starting").select_option("1")
            page.get_by_text("Select the latest week to report.").wait_for()
            page.get_by_label("Week starting").select_option("0")
            if page == owner:
                page.get_by_label("Map measure").select_option("usable")
                page.get_by_label("Quantity offered").fill("300")
                page.get_by_label("Asking price").fill("5.20")
            else:
                page.get_by_label("Quantity requested").fill("450")
                assert not page.get_by_label("Asking price").count()
            page.get_by_label("Include this report").check()
            page.get_by_text("Submit weekly report").click()
            page.get_by_text("Withdraw report", exact=True).click()
            page.get_by_text("Sharing ended", exact=True).wait_for()
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        print("PASS district selection and voluntary seller and buyer surveys")
        from test_districts import report as district_report
        from test_insights import query, week
        from test_production import client as market_client
        from test_health import actor as market_actor

        reporters = [market_client() for _ in range(5)]
        for person in reporters:
            assert district_report(person, district="Quthing", price_minor=200).is_success
            assert district_report(market_client("buyer"), district="Quthing", amount=90).is_success
        assert query("select ifarm.district_publish(v.district_id,v.product_id,v.week_start,:p,v.reports) "
                     "from ifarm.district_candidates v join ifarm.district d on d.id=v.district_id "
                     "join ifarm.product p on p.id=v.product_id where v.week_start=:w "
                     "and d.name='Quthing' and p.code='EGG'", w=week, p=market_actor(market_client()))
        for page in (owner, adviser):
            module(page, "Market intelligence")
            page.get_by_text("Market to check · Quthing").wait_for()
            page.get_by_text("150 eggs more requested", exact=True).wait_for()
            page.get_by_label("Price series").select_option(label="Quthing")
            page.get_by_role("heading", name="M2.00 / egg").wait_for()
            assert page.locator(".intelStats").get_by_text("Usable output").count() == int(page == owner)
            page.locator(".weekBars button").first.click()
            page.get_by_text("No reviewed price", exact=True).wait_for()
            page.get_by_label("Survey product").select_option("MAIZE")
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        print("PASS mobile market intelligence, reviewed prices, missing weeks and restricted output")
        module(owner, "Production planner")
        owner.get_by_text("Quthing · 150 eggs more requested", exact=False).wait_for()
        for label, value in [
            ("Scenario name", "Weekly trays"), ("Period in days", "7"),
            ("Sales target", "150"), ("Gross yield per laying hen", "6"),
            ("Expected loss", "10"), ("Selling price per egg", "2"),
            ("Input cost per laying hen", "5"), ("Fixed costs", "50"), ("Transport costs", "10"),
        ]:
            owner.get_by_label(label).fill(value)
        owner.get_by_text("Calculate scenario", exact=True).click()
        owner.get_by_text("28 laying hens", exact=True).wait_for()
        owner.get_by_text("Downside profit · M16.00", exact=True).wait_for()
        owner.get_by_text("Save scenario", exact=True).click()
        owner.get_by_text("Scenario saved.", exact=True).wait_for()
        owner.get_by_role("button", name="Refresh", exact=True).click()
        owner.locator(".planner summary").filter(has_text="profit M100.00").click()
        owner.get_by_text("Use assumptions in a new scenario").click()
        assert owner.get_by_label("Sales target").input_value() == "150"
        owner.get_by_label("Plan product").select_option("MAIZE")
        owner.get_by_label("Gross yield per hectare").wait_for()
        assert owner.get_by_label("Sales target").input_value() == ""
        assert owner.evaluate("document.documentElement.scrollWidth <= innerWidth")
        print("PASS mobile production planner, saved scenario, downside and crop switch")
        owner.get_by_label("Source scenario").select_option(index=1)
        for label, value in [
            ("Business objective", "Five trays weekly"),
            ("Buyers and delivery plan", "Deliver to a local shop"),
            ("Use of funds", "Feed and transport"),
            ("Risks and mitigation", "Keep reserve feed"),
            ("Farm contribution (M)", "50"),
        ]:
            owner.get_by_label(label, exact=True).fill(value)
        owner.get_by_text("Funding requested M150.00", exact=False).wait_for()
        owner.get_by_role("button", name="Save business plan").click()
        owner.get_by_text("Business plan saved.", exact=True).wait_for()
        owner.get_by_role("button", name="Refresh", exact=True).click()
        owner.get_by_label("Saved business plans").select_option(index=1)
        document = owner.locator(".businessPrint")
        document.get_by_text("Five trays weekly", exact=True).wait_for()
        document.get_by_text("M150.00", exact=True).wait_for()
        document.get_by_text("M16.00", exact=True).wait_for()
        assert owner.evaluate("document.documentElement.scrollWidth <= innerWidth")
        owner.emulate_media(media="print")
        assert document.is_visible() and not owner.locator(".banner").first.is_visible()
        assert not owner.get_by_label("Source scenario").is_visible()
        assert owner.pdf(format="A4").startswith(b"%PDF-")
        owner.emulate_media(media="screen")
        print("PASS mobile business plan, saved funding proposal and isolated PDF print")
        module(owner, "Accounting")
        owner.get_by_label("Reporting month").fill("2025-03")
        owner.get_by_text("Cash profit and loss · 2025-03").wait_for()
        owner.get_by_label("Cash category").fill("Wages")
        owner.get_by_label("Allocate to product").select_option("EGG")
        owner.get_by_label("Cash amount").fill("120.50")
        owner.get_by_text("Record transaction", exact=True).click()
        owner.get_by_text("Net cash −M120.50", exact=True).wait_for()
        owner.get_by_label("Opening balance").fill("250")
        owner.get_by_label("Expected receipts").fill("500")
        owner.get_by_label("Expense budget").fill("100")
        owner.get_by_text("Save monthly plan", exact=True).click()
        for expected in [
            "Planned closing M650.00",
            "Recorded balance M129.50",
            "Over budget M20.50",
        ]:
            owner.get_by_text(expected, exact=True).wait_for()
        owner.get_by_label("Reporting month").fill("2025-04")
        owner.get_by_text("Cash profit and loss · 2025-04").wait_for()
        owner.get_by_text("Net cash M0.00", exact=True).wait_for()
        owner.get_by_label("Reporting month").fill("2025-03")
        owner.get_by_text("Over budget M20.50", exact=True).wait_for()
        assert owner.evaluate("document.documentElement.scrollWidth <= innerWidth")
        staff.get_by_role("button", name="Modules", exact=True).click()
        assert not staff.get_by_role("button", name="Accounting", exact=True).count()
        assert not staff.get_by_role("button", name="Workforce", exact=True).count()
        staff.keyboard.press("Escape")
        staff.get_by_role("dialog").wait_for(state="hidden")
        print("PASS monthly cash, budget, period switching and worker isolation")
        module(owner, "Workforce")
        owner.get_by_text("Register employee", exact=True).click()
        for label, value in [
            ("Staff number", "P-001"),
            ("Employee name", "Pilot Worker"),
            ("Job title", "Egg packer"),
            ("Contract start", "2025-05-01"),
            ("Base rate (M)", "20"),
            ("Overtime hourly rate (M)", "30"),
        ]:
            owner.get_by_label(label, exact=True).fill(value)
        owner.get_by_text("Save contract", exact=True).click()
        owner.get_by_label("Work date", exact=True).fill("2025-05-10")
        owner.get_by_label("Regular minutes").fill("480")
        owner.get_by_label("Overtime minutes").fill("90")
        owner.get_by_text("Save attendance", exact=True).click()
        owner.get_by_text("Gross M205.00", exact=True).wait_for()
        owner.get_by_label("Task description").fill("Inspect packing area")
        owner.get_by_label("Task due").fill("2025-05-11")
        owner.get_by_text("Assign task", exact=True).click()
        owner.get_by_text("Complete task", exact=True).click()
        owner.get_by_text("Tasks · 1 of 1 complete", exact=True).wait_for()
        owner.get_by_label("I reviewed the hours").check()
        owner.get_by_text("Issue payslip", exact=True).click()
        owner.get_by_text("Print payslip", exact=True).wait_for()
        owner.emulate_media(media="print")
        assert owner.get_by_text("Gross M205.00", exact=True).is_visible()
        assert not owner.get_by_text("Register employee", exact=True).is_visible()
        assert not owner.get_by_text("Inspect packing area", exact=False).is_visible()
        assert owner.pdf(format="A4").startswith(b"%PDF")
        owner.emulate_media(media="screen")
        owner.get_by_label("I paid the full gross amount").check()
        owner.get_by_text("Post wages to cashbook", exact=True).click()
        owner.get_by_text("Payment recorded", exact=False).wait_for()
        assert owner.evaluate("document.documentElement.scrollWidth <= innerWidth")
        module(owner, "Accounting")
        owner.get_by_text("In M0.00 · Out M205.00", exact=True).wait_for()
        assert not staff.get_by_role("button", name="Workforce", exact=True).count()
        print("PASS employee, attendance, tasks, printable payslip and wages")
        module(owner, "Machinery")
        owner.get_by_text("Register machinery", exact=True).click()
        owner.get_by_label("Equipment source").select_option(index=1)
        for label, value in [
            ("Asset tag", "TR-01"),
            ("Acquisition date", "2020-01-01"),
            ("Acquisition cost (M)", "12000"),
            ("Residual value (M)", "2000"),
            ("Useful life in months", "12"),
            ("First service due", "2021-01-01"),
        ]:
            owner.get_by_label(label, exact=True).fill(value)
        owner.get_by_text("Save machinery", exact=True).click()
        owner.get_by_text("Estimated value M2,000.00", exact=True).wait_for()
        owner.get_by_label("Activity note").fill("Field work")
        owner.get_by_label("Operating minutes").fill("90")
        owner.get_by_label("Fuel used (litres)").fill("6")
        owner.get_by_label("Record a paid cost").check()
        owner.get_by_label("Amount paid (M)").fill("120")
        owner.get_by_label("I paid this cost").check()
        owner.get_by_text("Save usage", exact=True).click()
        owner.get_by_text("4.00 L per hour", exact=False).wait_for()
        owner.get_by_label("Activity type").select_option("service")
        owner.get_by_label("Activity note").fill("Oil change")
        owner.get_by_label("Next service date").fill("2099-01-01")
        owner.get_by_text("Save service", exact=True).click()
        owner.get_by_text("Next service · 2099-01-01", exact=True).wait_for()
        owner.get_by_label("Activity type").select_option("breakdown")
        owner.get_by_label("Activity note").fill("Stopped")
        owner.get_by_text("Mark out of service", exact=True).click()
        owner.get_by_text("Out of service", exact=True).wait_for()
        module(buyer, "Logistics")
        buyer.get_by_text("Hiring · accepted").wait_for()
        listing = buyer.get_by_role("heading", name=tractor, exact=True)
        assert not listing.count()
        owner.get_by_label("Activity note").fill("Repair complete")
        owner.get_by_text("Confirm repair", exact=True).click()
        owner.get_by_text("Operational", exact=True).wait_for()
        buyer.get_by_role("button", name="Refresh logistics", exact=True).click()
        listing.wait_for()
        assert owner.evaluate("document.documentElement.scrollWidth <= innerWidth")
        module(owner, "Accounting")
        owner.get_by_text("In M0.00 · Out M120.00", exact=True).wait_for()
        module(owner, "Overview")
        owner.get_by_text("Latest stock lots").wait_for()
        assert owner.evaluate("document.documentElement.scrollWidth <= innerWidth")
        module(buyer, "Market")
        buyer.get_by_label("Packs", exact=True).fill("99999")
        buyer.get_by_text("Search nearby", exact=True).click()
        buyer.get_by_text("Check cooperative offers").click()
        buyer.get_by_label("Choose cooperative").select_option(label=title)
        buyer.get_by_text("My cooperative orders").wait_for()
        print("PASS overview, module search and cooperative fallback")
        print("PASS machinery valuation, fuel, cost, service and rental suspension")
        # Keep the test radius separate from the other synthetic markets.
        from test_nearby import offer, workspace
        from test_routes import publish

        pack = "Tray " + str(uuid4())[:8]
        north, _ = offer(pack, 8, 28.401, area="North pickup")
        south, _ = offer(pack, 7, 28.406, area="South pickup")
        publish(north)
        publish(south)
        module(buyer, "Market")
        buyer.get_by_label("Longitude", exact=True).fill("28.4")
        buyer.get_by_label("Radius (metres)").fill("1500")
        buyer.get_by_label("Packs", exact=True).fill("15")
        buyer.get_by_text("Search nearby", exact=True).click()
        buyer.get_by_text("8 packs × M60.00", exact=True).wait_for()
        buyer.get_by_text("7 packs × M60.00", exact=True).wait_for()
        buyer.get_by_text("Show pickup map").click()
        buyer.locator(".pickupPlot.leaflet-container").wait_for()
        buyer.get_by_text("Plan pickup route").click()
        buyer.get_by_text("2 pickup stops").wait_for()
        buyer.get_by_text("1.17 km · Round trip").wait_for()
        buyer.get_by_label("Transport quote").fill("50")
        buyer.get_by_text("Produce plus hired transport · M950.00", exact=False).wait_for()
        buyer.get_by_text("Produce plus fuel · M902.34", exact=False).wait_for()
        assert buyer.evaluate("document.documentElement.scrollWidth <= innerWidth")
        buyer.get_by_text("Reserve all 15 packs · M900.00", exact=True).click()
        buyer.get_by_text("Pickup at North pickup", exact=False).wait_for()
        buyer.get_by_text("Pickup at South pickup", exact=False).wait_for()
        assert buyer.get_by_text("Combined checkout", exact=False).count() == 2
        assert buyer.get_by_role("link", name="Open North pickup in Google Maps").count() == 0
        order = workspace(north)["orders"][0]["id"]
        assert north.post("/v1/orders/" + order + "/confirmed").is_success
        buyer.get_by_role("button", name="Refresh", exact=True).click()
        link = buyer.get_by_role("link", name="Open North pickup in Google Maps")
        assert "destination=-28.9,28.401" in link.get_attribute("href")
        print("PASS pickup privacy, mobile route, trip costs and confirmed navigation")
        print("PASS private independent farms, split review and two pickups")
        second_order = workspace(south)["orders"][0]["id"]
        assert south.post("/v1/orders/" + second_order + "/confirmed").is_success
        module(owner, "Logistics")
        owner.get_by_text("List a vehicle or equipment").click()
        vehicle = "Bakkie " + str(uuid4())[:8]
        owner.get_by_label("Service type").select_option("vehicle")
        owner.get_by_label("Listing name").fill(vehicle)
        owner.get_by_label("Hourly rate (lisente)").fill("5500")
        owner.get_by_label("Maximum packs").fill("20")
        owner.get_by_text("Publish listing", exact=True).click()
        owner.get_by_text(vehicle, exact=True).wait_for()
        module(buyer, "Logistics")
        buyer.get_by_text("Compare carrier prices").click()
        buyer.get_by_label("Order for quotes").select_option(order)
        buyer.get_by_role("button", name="Add South pickup").click()
        buyer.get_by_text("Pickup sequence · 15 packs").wait_for()
        buyer.get_by_label("Destination district").select_option(label="Leribe")
        buyer.get_by_label("Collection from").fill("2098-02-02T08:00")
        buyer.get_by_label("Delivery by").fill("2098-02-02T09:30")
        buyer.get_by_role("checkbox", name=vehicle).check()
        buyer.get_by_text("Request fixed quotes").click()
        buyer.get_by_text("Awaiting price", exact=True).wait_for()
        owner.get_by_role("button", name="Refresh logistics", exact=True).click()
        owner.get_by_label("All-in delivery price (M)").fill("50")
        owner.get_by_text("Submit fixed quote").click()
        owner.get_by_text("M50.00 all in").wait_for()
        buyer.get_by_role("button", name="Refresh logistics", exact=True).click()
        buyer.once("dialog", lambda dialog: dialog.accept())
        buyer.get_by_text("Book for M50.00").click()
        buyer.get_by_text(vehicle + " · M50.00").wait_for()
        panel = buyer.get_by_role("region", name="Simulated trip payment")
        panel.get_by_text("M480.00", exact=True).wait_for()
        panel.get_by_text("M420.00", exact=True).wait_for()
        panel.get_by_text("M50.00", exact=True).wait_for()
        buyer.once("dialog", lambda dialog: dialog.accept())
        panel.get_by_text("Simulate holding M950.00").click()
        panel.get_by_text("Simulation · Held until delivery").wait_for()
        assert buyer.evaluate("document.documentElement.scrollWidth <= innerWidth")
        buyer.get_by_text("Tracking reference LS-", exact=False).first.wait_for()
        for page in (owner, buyer):
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        from test_health import sql

        sql("UPDATE ifarm.booking SET starts_at=now()-interval '1 minute', "
            "ends_at=now()+interval '1 hour' WHERE sale_id=:k", k=order)
        assert north.post(f"/v1/orders/{order}/collected").is_success
        owner.get_by_role("button", name="Refresh logistics", exact=True).click()
        owner.get_by_text("1 of 2 pickups confirmed").wait_for()
        owner.get_by_text("My simulated allocations").wait_for()
        assert owner.get_by_role("region", name="Simulated trip payment").count() == 0
        assert owner.get_by_role("button", name="Dispatch order").count() == 0
        assert south.post(f"/v1/orders/{second_order}/collected").is_success
        owner.get_by_role("button", name="Refresh logistics", exact=True).click()
        owner.get_by_role("button", name="Dispatch order").click()
        owner.get_by_text("Providing · In transit").wait_for()
        buyer.get_by_role("button", name="Refresh logistics", exact=True).click()
        from io import BytesIO
        from PIL import Image

        proof = BytesIO()
        Image.new("RGB", (24, 24), "blue").save(proof, "PNG")
        marker = "Damaged tray " + uuid4().hex[:8]
        panel.get_by_text("Report a delivery problem").click()
        panel.get_by_label("Problem type").select_option("damage")
        panel.get_by_label("What happened?").fill(marker)
        panel.get_by_label("Optional evidence photo").set_input_files({
            "name": "sample.png", "mimeType": "image/png", "buffer": proof.getvalue()
        })
        panel.get_by_text("Submit dispute").click()
        panel.get_by_text("Simulation · Under review").wait_for()
        buyer.get_by_role("button", name="Confirm delivery").click()
        buyer.get_by_text("My dispute · completed").wait_for()
        panel.get_by_text("Simulation · Under review").wait_for()
        sql("insert into ifarm.dispute_reviewer select p.person,m.org_id,current_date+1 "
            "from ifarm.login_profile p join ifarm.membership m on m.account_id=p.person "
            "where p.email=:email", email=finance_email)
        module(reviewer, "Logistics")
        case = reviewer.locator(".caseFile").filter(has_text=marker)
        case.get_by_text("View evidence").click()
        case.get_by_alt_text("Delivery evidence").wait_for()
        case.get_by_label("Refund (M) · North pickup").fill("60")
        case.get_by_label("Refund (M) · South pickup").fill("0")
        case.get_by_label("Refund (M) · Transport").fill("0")
        case.get_by_label("Decision shared with buyer").fill("Refund one damaged tray")
        reviewer.once("dialog", lambda dialog: dialog.accept())
        case.get_by_text("Finalize simulation").click()
        case.wait_for(state="detached")
        buyer.get_by_role("button", name="Refresh logistics", exact=True).click()
        buyer.get_by_text("Refunded M60.00 · Released M890.00").wait_for()
        print("PASS mobile dispute, evidence and independent M60 refund")
        with buyer.expect_download() as download:
            buyer.get_by_text("Download combined delivery receipt").click()
        receipt = download.value.path().read_text()
        assert order in receipt and second_order in receipt
        assert receipt.index("North pickup") < receipt.index("South pickup")
        assert "Total packs 15" in receipt and "Agreed transport M50.00" in receipt
        assert buyer.evaluate("document.documentElement.scrollWidth <= innerWidth")
        print("PASS mobile multi-farm trip, quote, handovers and delivery receipt")
        module(buyer, "Orders")
        buyer.get_by_text("View and write reviews").click()
        farm_review = buyer.locator(".tradeReviews details").filter(has_text="North pickup")
        farm_review.locator("summary").click()
        farm_review.get_by_label("Farm reliability").select_option("4")
        farm_review.get_by_label("Product quality").select_option("3")
        farm_review.get_by_label("Private feedback").fill("Protect the top layer")
        farm_review.get_by_text("Submit review").click()
        buyer.get_by_text("Protect the top layer", exact=True).wait_for()
        service_review = buyer.locator(".tradeReviews details").filter(has_text=vehicle)
        service_review.locator("summary").click()
        service_review.get_by_label("Carrier service").select_option("5")
        service_review.get_by_label("Private feedback").fill("Good communication")
        service_review.get_by_text("Submit review").click()
        buyer.get_by_text("Good communication", exact=True).wait_for()
        module(owner, "Orders")
        owner.get_by_text("View and write reviews").click()
        owner.get_by_text("Good communication", exact=True).wait_for()
        assert not owner.get_by_text("Protect the top layer", exact=True).count()
        module(buyer, "Logistics")
        listing = buyer.locator("article").filter(has=buyer.get_by_role("heading", name=vehicle, exact=True))
        listing.get_by_text("5.0/5 carrier service", exact=False).wait_for()
        for page in (owner,buyer):
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
        print("PASS verified farm and carrier feedback, privacy and listing score")
        owner.get_by_role("button", name="Notifications").click()
        panel = owner.get_by_role("region", name="Notification centre")
        note = panel.locator("article").filter(has_text="New carrier review").filter(has_text="Unread").first
        note.wait_for()
        panel.get_by_label("Alert category").select_option(label="Reviews")
        panel.get_by_role("button", name="Mark visible as read").click()
        panel.get_by_text("Reviews · Read", exact=True).first.wait_for()
        assert owner.evaluate("document.documentElement.scrollWidth <= innerWidth")
        owner.get_by_role("button", name="Refresh", exact=True).click()
        owner.get_by_role("button", name="Notifications").click()
        reviewed = panel.locator("article").filter(has_text="Reviews · Read").first
        reviewed.get_by_role("button", name="Open Orders").click()
        owner.get_by_role("heading", name="Orders", exact=True).wait_for()
        panel.wait_for(state="hidden")
        print("PASS notification filter, read persistence and module navigation")
        browser.close()
        print("PASS registration, worker invitation, workspace switching and login")


if __name__ == "__main__":
    run()
