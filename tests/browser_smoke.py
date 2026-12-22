"""Local browser test on a disposable development DB with the API & web running."""

from playwright.sync_api import sync_playwright
import os
from api.demo import seed


def run():
    tokens = seed()
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=os.getenv("CHROMIUM_PATH"))

        def login(role, width):
            page = browser.new_page(viewport={"width": width, "height": 850})
            page.set_default_timeout(7000)
            page.goto("http://127.0.0.1:3000")
            page.get_by_text("Demo pass", exact=True).click()
            page.get_by_label("Private demo pass").fill(tokens[role])
            page.get_by_text("Continue").click()
            return page

        seller = login("manager", 1100)
        seller.get_by_text("20 packs offered").wait_for()
        buyer = login("buyer", 390)
        buyer.get_by_text("Search nearby").click()
        buyer.get_by_text("Reserve 15 packs").first.click()
        buyer.get_by_text("15 packs · EGG · M900.00").wait_for()
        assert buyer.evaluate("document.documentElement.scrollWidth <= innerWidth")
        seller.get_by_role("button", name="Orders", exact=True).click()
        seller.get_by_text("Refresh").click()
        seller.on("dialog", lambda d: d.accept())
        seller.get_by_text("Mark confirmed").click()
        seller.get_by_text("Mark collected").click()
        seller.get_by_text("seller · collected").wait_for()
        seller.get_by_role("button", name="Farm", exact=True).click()
        seller.get_by_text("5 packs offered").wait_for()
        browser.close()
        print("PASS web manager and narrow buyer, search to collection")


if __name__ == "__main__":
    run()
