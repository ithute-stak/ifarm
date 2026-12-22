"""Exercise local sign-up, farm creation and a private worker invitation."""

import os
from secrets import token_urlsafe
from uuid import uuid4
from playwright.sync_api import sync_playwright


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
        staff, _, _ = create("buyer", 390)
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
        owner.get_by_text("Sign out").click()
        owner.get_by_label("Email", exact=True).fill(mail)
        owner.get_by_label("Password", exact=True).fill(password)
        owner.get_by_role("button", name="Sign in").click()
        owner.get_by_text("Add a stock lot").wait_for()
        browser.close()
        print("PASS registration, worker invitation, workspace switching and login")


if __name__ == "__main__":
    run()
