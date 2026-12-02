import { test, expect } from "@playwright/test";
import { CATALOG_URL } from "../catalog.mjs";

const routePattern = "https://raw.githubusercontent.com/Azure/review-checklists/main/checklists/aks_checklist.*.json";
const catalog = {
  tree: [
    ...["aks", "acr"].flatMap((service) => ["en", "zh-Hant", "ja", "ko", "es", "pt"]
      .map((language) => ({ path: `${service}_checklist.${language}.json`, type: "blob" }))),
    { path: "postgreSQL_checklist.en.json", type: "blob" },
    { path: "new_service_checklist.en.json", type: "blob" },
    { path: "template.json", type: "blob" },
  ],
};
const data = (language = "en") => {
  const translated = language !== "en";
  return {
    metadata: { name: "Azure AKS Review", state: "GA", timestamp: "February 20, 2024" },
    status: (translated ? ["未驗證", "打開", "實現", "不需要", "不適用"]
      : ["Not verified", "Open", "Fulfilled", "Not required", "N/A"]).map((name) => ({ name })),
    severities: (translated ? ["高", "中等", "低"] : ["High", "Medium", "Low"]).map((name) => ({ name })),
    items: [
      { id: "01.01.01", guid: "KEEP", category: translated ? "網路" : "Network",
        subcategory: "Ingress", text: translated ? "使用安全網路" : "Use a secure network",
        severity: translated ? "高" : "High", waf: "Security", service: "AKS",
        link: "https://learn.microsoft.com/azure/aks/", graph_success: "resources | count" },
      { id: "01.01.02", guid: "OTHER", category: translated ? "計算" : "Compute",
        text: translated ? "調整節點大小" : "Size your nodes", severity: translated ? "低" : "Low" },
    ],
  };
};

async function mockSources(page) {
  await page.route(CATALOG_URL, (route) => route.fulfill({ json: catalog }));
  await page.route(routePattern, async (route) => {
    const language = /aks_checklist\.(.+)\.json/.exec(route.request().url())[1];
    await route.fulfill({ json: data(language) });
  });
}

test("defaults to AKS and the browser language on initial load and reload", async ({ browser }) => {
  const context = await browser.newContext({ locale: "zh-CN" });
  try {
    const page = await context.newPage();
    await mockSources(page);
    await page.goto("/");
    await expect(page.locator("#checklist-body tr")).toHaveCount(2);
    await expect(page.locator("#service")).toHaveValue("aks");
    await expect(page.locator("#language")).toHaveValue("zh-Hans");
    await expect(page.locator("html")).toHaveAttribute("lang", "zh-Hans");
    await page.locator("#language").selectOption("en");
    await expect(page.locator("html")).toHaveAttribute("lang", "en");
    await page.reload();
    await expect(page.locator("#checklist-body tr")).toHaveCount(2);
    await expect(page.locator("#service")).toHaveValue("aks");
    await expect(page.locator("#language")).toHaveValue("zh-Hans");
    await expect(page.locator("#source-link")).toHaveAttribute("href", /aks_checklist\.zh-Hant\.json$/);
  } finally {
    await context.close();
  }
});

for (const [locale, language] of [["zh-TW", "zh-Hant"], ["pt-BR", "pt"], ["fr-FR", "en"]]) {
  test(`browser locale ${locale} selects ${language}`, async ({ browser }) => {
    const context = await browser.newContext({ locale });
    try {
      const page = await context.newPage();
      await mockSources(page);
      await page.goto("/");
      await expect(page.locator("#checklist-body tr")).toHaveCount(2);
      await expect(page.locator("#language")).toHaveValue(language);
      await expect(page.locator("html")).toHaveAttribute("lang", language);
    } finally {
      await context.close();
    }
  });
}

test("loads JSON, filters recommendations, shows details and keeps reviews across language/reload", async ({ page }) => {
  const errors = [];
  page.on("pageerror", (error) => errors.push(error.message));
  await mockSources(page);
  await page.goto("/");
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  await expect(page.locator("#source-link")).toHaveAttribute("href", /aks_checklist\.en\.json$/);
  await page.locator("#search").fill("secure");
  await expect(page.locator("#checklist-body tr")).toHaveCount(1);
  await page.locator("summary").click();
  await expect(page.locator("pre")).toHaveText("resources | count");
  await page.locator(".row-notes").fill("Keep this design decision");
  await page.locator(".row-status").selectOption("2");
  await expect(page.locator("#fulfilled-count")).toHaveText("1");
  await page.locator("#language").selectOption("zh-Hant");
  await expect(page.locator("html")).toHaveAttribute("lang", "zh-Hant");
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  await expect(page.locator(".recommendation").first()).toHaveText("使用安全網路");
  await expect(page.locator(".row-notes").first()).toHaveValue("Keep this design decision");
  await expect(page.locator(".row-status").first()).toHaveValue("2");
  await expect(page.locator(".row-status").first().locator("option:checked")).toHaveText("實現");
  await page.reload();
  await expect(page.locator(".row-notes").first()).toHaveValue("Keep this design decision");
  await expect(page.locator(".row-status").first()).toHaveValue("2");
  await page.locator("#status-filter").selectOption("1");
  await expect(page.locator("#checklist-body tr")).toHaveCount(0);
  await expect(page.locator("#empty-state")).toBeVisible();
  await page.locator("#reset-filters").click();
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  expect(errors).toEqual([]);
});

test("a failed translation or invalid JSON keeps the previous checklist and can be retried", async ({ page }) => {
  await mockSources(page);
  await page.goto("/");
  await expect(page.locator("#total-count")).toHaveText("2");
  await page.route("**/aks_checklist.ja.json", (route) => route.fulfill({ status: 404, body: "Missing" }));
  await page.locator("#language").selectOption("ja");
  await expect(page.locator("#load-error")).toContainText("404");
  await expect(page.locator("#language")).toHaveValue("en");
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  await page.unroute("**/aks_checklist.ja.json");
  await page.locator("#retry").click();
  await expect(page.locator("html")).toHaveAttribute("lang", "ja");
  await page.route("**/aks_checklist.ko.json", (route) => route.fulfill({ json: { bad: "data" } }));
  await page.locator("#language").selectOption("ko");
  await expect(page.locator("#load-error")).toBeVisible();
  await expect(page.locator("#language")).toHaveValue("ja");
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
});

test("the newest language selection wins when earlier downloads finish late", async ({ page }) => {
  let release;
  const waiting = new Promise((resolve) => { release = resolve; });
  await mockSources(page);
  await page.route("**/aks_checklist.ja.json", async (route) => {
    await waiting;
    await route.fulfill({ json: data("ja") }).catch(() => {});
  });
  await page.goto("/");
  await expect(page.locator("#total-count")).toHaveText("2");
  await page.locator("#language").selectOption("ja");
  await page.locator("#language").selectOption("pt");
  await expect(page.locator("html")).toHaveAttribute("lang", "pt");
  release();
  await expect(page.locator("#source-link")).toHaveAttribute("href", /aks_checklist\.pt\.json$/);
  await expect(page.locator("#language")).toHaveValue("pt");
});

test("service identity and metrics share a compact desktop row and wrap on mobile", async ({ page }) => {
  await mockSources(page);
  await page.goto("/");
  await expect(page.locator("#total-count")).toHaveText("2");
  for (const width of [1440, 1280]) {
    await page.setViewportSize({ width, height: 1000 });
    const identity = await page.locator(".checklist-identity").boundingBox();
    const metrics = await page.locator(".metrics").boundingBox();
    const actions = await page.locator(".source-actions").boundingBox();
    expect(Math.max(identity.y, metrics.y, actions.y)).toBeLessThan(
      Math.min(identity.y + identity.height, metrics.y + metrics.height, actions.y + actions.height),
    );
    expect((await page.locator(".overview").boundingBox()).height).toBeLessThan(140);
  }
  await page.setViewportSize({ width: 390, height: 844 });
  await page.locator("#language").selectOption("zh-Hans");
  await expect(page.locator("html")).toHaveAttribute("lang", "zh-Hans");
  for (const selector of [".checklist-identity", ".metrics", ".source-actions"]) {
    const box = await page.locator(selector).boundingBox();
    expect(box.x).toBeGreaterThanOrEqual(0);
    expect(box.x + box.width).toBeLessThanOrEqual(390);
  }
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
});

test("renders JSON as text, handles unavailable storage and stays usable on mobile", async ({ page }) => {
  await mockSources(page);
  await page.addInitScript(() => {
    Storage.prototype.setItem = () => { throw new Error("Unavailable"); };
  });
  const unsafe = data();
  unsafe.items[0].text = "<img src=x onerror=alert(1)>";
  unsafe.items[0].link = "javascript:alert(1)";
  await page.route(routePattern, (route) => route.fulfill({ json: unsafe }));
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto("/");
  await expect(page.locator(".recommendation").first()).toHaveText("<img src=x onerror=alert(1)>");
  await expect(page.locator("#checklist-body img")).toHaveCount(0);
  await expect(page.locator("#checklist-body a")).toHaveCount(0);
  await page.locator(".row-notes").first().fill("Still editable");
  await expect(page.locator("#storage-warning")).toBeVisible();
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
  const scroll = page.locator(".table-scroll");
  expect(await scroll.evaluate((node) => node.scrollWidth > node.clientWidth)).toBe(true);
});

test("downloads each real upstream language and displays its own published item count", async ({ page }) => {
  test.setTimeout(180000);
  await page.goto("/");
  for (const language of ["en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "pt"]) {
    if (language !== "en") await page.locator("#language").selectOption(language);
    await expect(page.locator("#checklist")).toHaveAttribute("aria-busy", "false", { timeout: 30000 });
    await expect(page.locator("#load-error")).toBeHidden();
    await expect(page.locator("html")).toHaveAttribute("lang", language);
    const count = Number(await page.locator("#total-count").textContent());
    expect(count).toBeGreaterThan(100);
    await expect(page.locator("#checklist-body tr")).toHaveCount(count);
    const upstream = language === "zh-Hans" ? "zh-Hant" : language;
    await expect(page.locator("#source-link")).toHaveAttribute("href", new RegExp(`aks_checklist\\.${upstream}\\.json$`));
  }
  expect(await page.locator("#service option").count()).toBeGreaterThan(45);
  await page.locator("#service").selectOption("acr");
  await expect(page.locator("#source-link")).toHaveAttribute("href", /acr_checklist\.pt\.json$/);
  await page.locator("#language").selectOption("zh-Hans");
  await expect(page.locator("html")).toHaveAttribute("lang", "zh-Hans");
  await expect(page.locator("#source-link")).toHaveAttribute("href", /acr_checklist\.zh-Hant\.json$/);
  await expect(page.locator("#load-error")).toBeHidden();
  await page.screenshot({ path: "test-results/azure-review-desktop.png", fullPage: true });
});

test("discovers services, isolates reviews and converts Traditional Chinese text for the selected service", async ({ page }) => {
  await mockSources(page);
  await page.route("**/postgreSQL_checklist.en.json", (route) => route.fulfill({ json: data() }));
  const traditional = data("zh-Hant");
  traditional.metadata.name = "容器登錄檢查清單";
  traditional.items[0].text = "檢查儲存體與節點";
  traditional.items[0].description = "檢查應用程式資訊";
  await page.route("**/acr_checklist.*.json", (route) => route.fulfill({ json: traditional }));
  await page.goto("/");
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  await expect(page.locator("#service option")).toHaveCount(4);
  await page.locator(".row-notes").first().fill("AKS only 備註");
  await page.locator(".row-status").first().selectOption("2");
  await page.locator("#service").selectOption("acr");
  await expect(page.locator("#source-link")).toHaveAttribute("href", /acr_checklist\.en\.json$/);
  await expect(page.locator(".row-notes").first()).toHaveValue("");
  await page.locator("#language").selectOption("zh-Hans");
  await expect(page.locator("#checklist-title")).toHaveText("容器登录检查清单");
  await expect(page.locator("#language-notice")).toBeHidden();
  await expect(page.locator(".page-footer")).toHaveCount(0);
  await expect(page.locator(".footnote")).toHaveCount(0);
  await expect(page.locator("#save-note")).toHaveText("服务及可用语言从 GitHub 自动发现。 状态与备注会自动储存在此浏览器，不会上传至GitHub");
  await expect(page.locator(".recommendation").first()).toHaveText("检查储存体与节点");
  await expect(page.locator(".description").first()).toHaveText("检查应用程式资讯");
  await expect(page.locator(".row-status").first().locator("option:checked")).toHaveText("未验证");
  await expect(page.locator("#source-link")).toHaveAttribute("href", /acr_checklist\.zh-Hant\.json$/);
  await page.locator("#category-filter").selectOption("网路");
  await expect(page.locator("#checklist-body tr")).toHaveCount(1);
  await page.locator(".row-notes").fill("ACR only 備註");
  await expect(page.locator("#save-note")).toHaveText("服务及可用语言从 GitHub 自动发现。 状态与备注会自动储存在此浏览器，不会上传至GitHub");
  await page.locator("#service").selectOption("aks");
  await expect(page.locator(".row-notes").first()).toHaveValue("AKS only 備註");
  await expect(page.locator(".row-status").first()).toHaveValue("2");
  await page.locator("#service").selectOption("acr");
  await expect(page.locator(".row-notes").first()).toHaveValue("ACR only 備註");
  await page.locator("#service").selectOption("postgreSQL");
  await expect(page.locator("#language")).toHaveValue("en");
  await expect(page.locator("#language option[value=zh-Hans]")).toBeDisabled();
  await expect(page.locator("#language-notice")).toBeVisible();
  await expect(page.locator("#source-link")).toHaveAttribute("href", /postgreSQL_checklist\.en\.json$/);
  await expect(page.locator("#load-error")).toBeHidden();
});

test("migrates existing AKS review records without leaking them into other services", async ({ page }) => {
  await mockSources(page);
  await page.addInitScript(() => localStorage.setItem("aks-checklist.reviews.v1", JSON.stringify({
    keep: { statusIndex: 2, comments: "Existing AKS review" },
  })));
  await page.goto("/");
  await expect(page.locator(".row-notes").first()).toHaveValue("Existing AKS review");
  await expect(page.locator(".row-status").first()).toHaveValue("2");
});

test("directory errors are retryable and refreshing discovers new services", async ({ page }) => {
  await mockSources(page);
  await page.route(CATALOG_URL, (route) => route.fulfill({ status: 503, body: "Unavailable" }));
  await page.route("**/catalog-snapshot.json", (route) => route.fulfill({ status: 503 }));
  await page.goto("/");
  await expect(page.locator("#load-error")).toContainText("503");
  await expect(page.locator("#service")).toBeDisabled();
  await page.unroute(CATALOG_URL);
  await page.route(CATALOG_URL, (route) => route.fulfill({ json: catalog }));
  await page.locator("#retry").click();
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  await page.route(CATALOG_URL, (route) => route.fulfill({
    json: { tree: [...catalog.tree, { path: "future_checklist.en.json", type: "blob" }] },
  }));
  await page.locator("#reload").click();
  await expect(page.locator("#service option")).toHaveCount(5);
});

test("successful directory refreshes update the browser cache and later failures preserve it", async ({ page }) => {
  await mockSources(page);
  await page.goto("/");
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  const updated = { tree: [...catalog.tree, { path: "future_checklist.en.json", type: "blob" }] };
  await page.route(CATALOG_URL, (route) => route.fulfill({ json: updated }));
  await page.locator("#reload").click();
  await expect(page.locator("#service option")).toHaveCount(5);
  expect(await page.evaluate(() => JSON.parse(localStorage.getItem("azure-checklist.catalog.v1")))).toEqual(updated);
  await page.route("**/catalog-snapshot.json", (route) => route.fulfill({ status: 500 }));
  await page.route(CATALOG_URL, (route) => route.fulfill({ status: 503 }));
  await page.reload();
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  await expect(page.locator("#service option")).toHaveCount(5);
  await expect(page.locator("#catalog-notice")).toContainText("cached browser directory");
  await expect(page.locator("#catalog-notice")).toContainText("503");
  await page.route(CATALOG_URL, (route) => route.fulfill({ json: { tree: [], truncated: true } }));
  await page.locator("#reload").click();
  await expect(page.locator("#catalog-notice")).not.toContainText("503");
  await expect(page.locator("#catalog-notice")).toContainText("cached browser directory");
  expect(await page.evaluate(() => JSON.parse(localStorage.getItem("azure-checklist.catalog.v1")))).toEqual(updated);
});

test("network failure uses the bundled directory when the browser cache is corrupt", async ({ page }) => {
  await mockSources(page);
  await page.addInitScript(() => localStorage.setItem("azure-checklist.catalog.v1", "invalid-json"));
  await page.route(CATALOG_URL, (route) => route.abort("failed"));
  await page.route("**/catalog-snapshot.json", (route) => route.fulfill({ json: catalog }));
  await page.goto("/");
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  await expect(page.locator("#catalog-notice")).toContainText("bundled");
  await expect(page.locator("#catalog-notice")).toContainText("unavailable or invalid");
});

test("blocked directory storage does not prevent live results or bundled fallback", async ({ page }) => {
  await mockSources(page);
  await page.addInitScript(() => {
    const setItem = Storage.prototype.setItem;
    Storage.prototype.setItem = function (key, value) {
      if (key === "azure-checklist.catalog.v1") throw new Error("Quota exceeded");
      return setItem.call(this, key, value);
    };
  });
  await page.goto("/");
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  await expect(page.locator("#catalog-notice")).toContainText("could not be read or updated");
  await page.route(CATALOG_URL, (route) => route.fulfill({ status: 503 }));
  await page.route("**/catalog-snapshot.json", (route) => route.fulfill({ json: catalog }));
  await page.reload();
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  await expect(page.locator("#catalog-notice")).toContainText("bundled");
});

test("a directory timeout uses a fresh request to load the bundled snapshot", async ({ page }) => {
  await mockSources(page);
  await page.clock.install();
  await page.route(CATALOG_URL, () => {});
  await page.route("**/catalog-snapshot.json", (route) => route.fulfill({ json: catalog }));
  await page.goto("/");
  await expect(page.locator("#load-status")).toContainText("Discovering");
  await page.clock.fastForward(20001);
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  await expect(page.locator("#catalog-notice")).toContainText("timed out");
  await expect(page.locator("#catalog-notice")).toContainText("bundled");
});

for (const viewport of [{ width: 1440, height: 900 }, { width: 390, height: 844 }]) {
  test(`cached directory notice is dismissible above the content at ${viewport.width}px`, async ({ page }) => {
    await page.setViewportSize(viewport);
    await mockSources(page);
    await page.goto("/");
    await expect(page.locator("#checklist-body tr")).toHaveCount(2);
    await page.locator(".row-notes").first().fill("Keep this review");
    await page.route(CATALOG_URL, (route) => route.fulfill({ status: 403 }));
    await page.locator("#reload").click();
    const notice = page.locator("#catalog-notice");
    await expect(notice).toContainText("HTTP 403");
    await expect(notice).toContainText("cached browser directory");
    await expect(page.locator("#reload")).toBeEnabled();
    const noticeBox = await notice.boundingBox();
    const mainBox = await page.locator("main").boundingBox();
    expect(noticeBox.y + noticeBox.height).toBeLessThanOrEqual(mainBox.y);
    const dismiss = page.getByRole("button", { name: "Dismiss notice" });
    const buttonBox = await dismiss.boundingBox();
    expect(buttonBox.x).toBeGreaterThanOrEqual(0);
    expect(buttonBox.x + buttonBox.width).toBeLessThanOrEqual(viewport.width);
    await dismiss.focus();
    await page.keyboard.press("Enter");
    await expect(notice).toBeHidden();
    await expect(page.locator("#reload")).toBeFocused();
    await page.locator("#language").selectOption("zh-Hans");
    await expect(page.locator("html")).toHaveAttribute("lang", "zh-Hans");
    await expect(notice).toBeHidden();
    await expect(page.locator(".row-notes").first()).toHaveValue("Keep this review");
    await page.locator("#reload").click();
    await expect(notice).toBeVisible();
    await expect(page.getByRole("button", { name: "关闭提示" })).toBeVisible();
    await expect(page.locator("#reload")).toBeEnabled();
    await page.getByRole("button", { name: "关闭提示" }).click();
    await page.reload();
    await expect(notice).toBeVisible();
    await expect(page.locator("#checklist-body tr")).toHaveCount(2);
    await page.unroute(CATALOG_URL);
    await page.route(CATALOG_URL, (route) => route.fulfill({ json: catalog }));
    await page.locator("#reload").click();
    await expect(notice).toBeHidden();
    await expect(page.locator(".row-notes").first()).toHaveValue("Keep this review");
  });
}

for (const status of [403, 429]) {
  test(`HTTP ${status} uses the bundled directory with a visible notice and recovers on refresh`, async ({ page }) => {
    await mockSources(page);
    await page.route(CATALOG_URL, (route) => route.fulfill({ status, body: "Rate limit" }));
    if (status === 429) {
      await page.route("**/catalog-snapshot.json", (route) => route.fulfill({ json: catalog }));
    }
    await page.goto("/");
    await expect(page.locator("#checklist-body tr")).toHaveCount(2);
    await expect(page.locator("#load-error")).toBeHidden();
    await expect(page.locator("#catalog-notice")).toContainText(`HTTP ${status}`);
    await expect(page.locator("#catalog-notice")).toContainText("bundled");
    if (status === 403) expect(await page.locator("#service option").count()).toBeGreaterThan(45);
    await expect(page.locator("#source-link")).toHaveAttribute("href", /aks_checklist\.en\.json$/);
    await page.unroute(CATALOG_URL);
    await page.route(CATALOG_URL, (route) => route.fulfill({ json: catalog }));
    await page.locator("#reload").click();
    await expect(page.locator("#catalog-notice")).toBeHidden();
    await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  });
}

test("a rate-limited directory still loads real upstream AKS data", async ({ page }) => {
  await page.route(CATALOG_URL, (route) => route.fulfill({ status: 403 }));
  await page.goto("/");
  await expect(page.locator("#catalog-notice")).toContainText("HTTP 403");
  await expect(page.locator("#checklist-body tr").first()).toBeVisible({ timeout: 30000 });
  await expect(page.locator("#load-error")).toBeHidden();
  const count = Number(await page.locator("#total-count").textContent());
  expect(count).toBeGreaterThan(100);
  await expect(page.locator("#checklist-body tr")).toHaveCount(count);
  await expect(page.locator("#source-link")).toHaveAttribute("href", /aks_checklist\.en\.json$/);
});

test("an unavailable bundled directory reports an error instead of loading an empty list", async ({ page }) => {
  await mockSources(page);
  await page.route(CATALOG_URL, (route) => route.fulfill({ status: 403 }));
  await page.route("**/catalog-snapshot.json", (route) => route.fulfill({ status: 404 }));
  await page.goto("/");
  await expect(page.locator("#load-error")).toContainText("404");
  await expect(page.locator("#service")).toBeDisabled();
  await expect(page.locator("#checklist-body tr")).toHaveCount(0);
});

test("a service download failure preserves the previous service and its review", async ({ page }) => {
  await mockSources(page);
  await page.route("**/acr_checklist.en.json", (route) => route.fulfill({ status: 503 }));
  await page.goto("/");
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  await page.locator(".row-notes").first().fill("Still here");
  await page.locator("#service").selectOption("acr");
  await expect(page.locator("#load-error")).toContainText("503");
  await expect(page.locator("#service")).toHaveValue("aks");
  await expect(page.locator(".row-notes").first()).toHaveValue("Still here");
  await expect(page.locator("#source-link")).toHaveAttribute("href", /aks_checklist\.en\.json$/);
});

test("a slower earlier service response cannot overwrite a later service selection", async ({ page }) => {
  await mockSources(page);
  let release;
  const waiting = new Promise((resolve) => { release = resolve; });
  await page.route("**/acr_checklist.en.json", async (route) => {
    await waiting;
    await route.fulfill({ json: data() }).catch(() => {});
  });
  await page.goto("/");
  await expect(page.locator("#checklist-body tr")).toHaveCount(2);
  await page.locator("#service").selectOption("acr");
  await page.locator("#service").selectOption("aks");
  await expect(page.locator("#checklist")).toHaveAttribute("aria-busy", "false");
  release();
  await expect(page.locator("#service")).toHaveValue("aks");
  await expect(page.locator("#source-link")).toHaveAttribute("href", /aks_checklist\.en\.json$/);
});
