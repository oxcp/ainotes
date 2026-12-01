import test from "node:test";
import assert from "node:assert/strict";
import {
  LANGUAGES, browserLanguage, sourceUrl, entries, normalizeChecklist, reviewFor, filterItems, safeLink,
} from "../model.mjs";
import { translate } from "../i18n.mjs";
import { discoverServices, supportsLanguage } from "../catalog.mjs";

const sample = () => ({
  metadata: { name: "AKS test", state: "GA", timestamp: "2026-11-30" },
  statuses: [],
  status: [{ name: "Not verified" }, { name: "Open" }, { name: "Fulfilled" }],
  severities: [{ name: "High" }, { name: "Medium" }, { name: "Low" }],
  yesno: [{ name: "Yes" }, { name: "No" }],
  items: [{
    id: "001", category: "Network", subcategory: "Ingress", text: "=1+1",
    guid: "ABC", waf: "Security", service: "AKS", severity: "High",
    status: { name: "Open" }, comments: "Original", description: "& nbsp",
    graph_success: "resources | count", ammp: true, security: 1.5, cost: "2", ha: false,
    link: "javascript:alert(1)", training: "https://learn.microsoft.com/",
  }],
});

test("browser preferences select supported languages and distinguish Chinese scripts", () => {
  for (const [preferences, expected] of [
    [["zh-CN"], "zh-Hans"], [["zh-SG"], "zh-Hans"], [["zh"], "zh-Hans"],
    [["zh-TW"], "zh-Hant"], [["zh-HK"], "zh-Hant"], [["zh-MO"], "zh-Hant"],
    [["zh-Hant-CN"], "zh-Hant"], [["zh-Hans-HK"], "zh-Hans"],
    [["JA-jp", "en-US"], "ja"], [["ko-KR"], "ko"], [["es-MX"], "es"], [["pt-BR"], "pt"],
    [["de-DE", "pt-PT", "en"], "pt"], [["en-GB", "zh-CN"], "en"],
    [["fr-FR"], "en"], [[], "en"],
  ]) {
    assert.equal(browserLanguage(preferences), expected, preferences.join(", "));
  }
});

test("service URLs preserve case and Simplified Chinese uses Traditional Chinese upstream", () => {
  for (const { code } of LANGUAGES) {
    const upstream = code === "zh-Hans" ? "zh-Hant" : code;
    assert.equal(sourceUrl(code), `https://raw.githubusercontent.com/Azure/review-checklists/main/checklists/aks_checklist.${upstream}.json`);
    assert.notEqual(translate(code, "language"), "language");
  }
  assert.throws(() => sourceUrl("zh-CN"));
  assert.throws(() => sourceUrl("../secrets"));
  assert.throws(() => sourceUrl("en", "../secrets"));
  assert.match(sourceUrl("en", "postgreSQL"), /postgreSQL_checklist.en.json$/);
});

test("normalizes the Excel mappings, including numeric/boolean values and legacy queries", () => {
  const checklist = normalizeChecklist(sample(), "en");
  const item = checklist.items[0];
  assert.equal(checklist.metadata.name, "AKS test");
  assert.equal(item.id, "001");
  assert.equal(item.text, "=1+1");
  assert.equal(item.description, "");
  assert.equal(item.reviewKey, "aks:abc");
  assert.equal(item.graph, "resources | count");
  assert.equal(item.ammp, "Yes");
  assert.deepEqual(item.modifiers, { security: 1.5, cost: 2, scale: null, simple: null, ha: null });
  assert.deepEqual(item.initialReview, { statusIndex: 1, comments: "Original" });
  assert.equal(item.link, "");
  assert.equal(item.training, "https://learn.microsoft.com/");
  assert.equal(item.source, sourceUrl("en"));
  assert.equal(item.severityIndex, 0);
});

test("accepts numbered translated objects and rejects gaps or malformed collections", () => {
  const data = sample();
  data.items = { 0: data.items[0] };
  data.status = Object.fromEntries(data.status.map((status, index) => [index, status]));
  assert.equal(normalizeChecklist(data, "ja").items.length, 1);
  assert.deepEqual(entries({}, "items"), []);
  assert.throws(() => entries({ 1: {} }, "items"));
  assert.throws(() => entries([null], "items"));
  assert.throws(() => normalizeChecklist({ categories: [] }, "en"));
  assert.throws(() => normalizeChecklist({ items: "bad" }, "en"));
  assert.throws(() => normalizeChecklist({ items: [], status: [{ name: "" }] }, "en"));
});

test("restores reviews by GUID without depending on language, row order or status label", () => {
  const data = sample();
  data.status = [{ name: "未驗證" }, { name: "打開" }, { name: "實現" }];
  const item = normalizeChecklist(data, "zh-Hant").items[0];
  const saved = new Map([["aks:abc", { statusIndex: 2, comments: "Keep my decision" }]]);
  assert.deepEqual(reviewFor(item, saved, new Map(), 3), {
    statusIndex: 2, comments: "Keep my decision",
  });
  assert.equal(reviewFor(item, new Map([["aks:abc", { statusIndex: 100, comments: "Keep" }]]), new Map(), 3).statusIndex, 0);
  const otherServiceItem = normalizeChecklist(data, "zh-Hant", "acr").items[0];
  assert.equal(reviewFor(otherServiceItem, saved, new Map(), 3).comments, "Original");
  delete data.items[0].guid;
  const missing = normalizeChecklist(data, "zh-Hant").items[0];
  assert.equal(missing.reviewKey, null);
  assert.equal(reviewFor(missing, saved, new Map(), 3).comments, "Original");
});

test("discovers all service prefixes and actual languages without including helper files", () => {
  const paths = [
    "aks_checklist.en.json", "aks_checklist.zh-Hant.json", "postgreSQL_checklist.en.json",
    "future_service_checklist.ja.json", "blob_storage_checklist.zh-Hant.json",
    "checklist.en.master.json", "checklist.schema.json", "template.json", "README.md",
  ];
  const catalog = discoverServices({ tree: paths.map((path) => ({ path, type: "blob" })) });
  assert.equal(catalog.length, 4);
  const aks = catalog.find(({ id }) => id === "aks");
  assert.deepEqual(aks.languages, ["en", "zh-Hant"]);
  assert.equal(supportsLanguage(aks, "zh-Hans"), true);
  assert.equal(supportsLanguage(aks, "ko"), false);
  assert.equal(catalog.find(({ id }) => id === "future_service").label, "future service");
  assert.throws(() => discoverServices({ tree: [], truncated: true }));
  assert.throws(() => discoverServices({ tree: [] }));
});

test("converts display fields but preserves identities, hyperlinks, source and Graph queries", () => {
  const document = sample();
  document.metadata.name = "容器登錄檢查清單";
  document.status = [{ name: "未驗證", description: "檢查狀態" }, { name: "實現" }];
  document.severities = [{ name: "嚴重" }];
  Object.assign(document.items[0], {
    category: "應用程式部署", subcategory: "連線", text: "檢查節點與儲存體",
    description: "請記錄資訊", severity: "嚴重", waf: "營運", service: "容器服務",
    status: { name: "實現" }, comments: "原始備註", guid: "GUID-驗證",
    link: "https://example.com/驗證", checklist: "來源/驗證.json", graph: "resources | where name == '驗證'",
  });
  const checklist = normalizeChecklist(document, "zh-Hans", "acr");
  const item = checklist.items[0];
  assert.equal(checklist.metadata.name, "容器登录检查清单");
  assert.equal(item.category, "应用程式部署");
  assert.equal(item.text, "检查节点与储存体");
  assert.equal(item.description, "请记录资讯");
  assert.equal(item.severity, "严重");
  assert.equal(item.severityIndex, 0);
  assert.equal(checklist.statuses[0].description, "检查状态");
  assert.deepEqual(item.initialReview, { statusIndex: 1, comments: "原始备注" });
  assert.equal(item.guid, "GUID-驗證");
  assert.equal(decodeURI(item.link), "https://example.com/驗證");
  assert.equal(item.source, "來源/驗證.json");
  assert.equal(item.graph, "resources | where name == '驗證'");
  assert.equal(translate("zh-Hans", "notes"), "备注");
});

test("combines text and dropdown filters and handles empty checklists", () => {
  const checklist = normalizeChecklist(sample(), "en");
  const filters = { query: "", category: "", waf: "", severity: "", status: "" };
  const getReview = (item) => item.initialReview;
  assert.equal(filterItems(checklist.items, { ...filters, query: "ORIGINAL", category: "Network", status: "1" }, getReview).length, 1);
  assert.equal(filterItems(checklist.items, { ...filters, query: "AKS", waf: "Security" }, getReview).length, 1);
  assert.equal(filterItems(checklist.items, { ...filters, severity: "Low" }, getReview).length, 0);
  assert.equal(filterItems(checklist.items, { ...filters, status: "2" }, getReview).length, 0);
  assert.deepEqual(normalizeChecklist({ items: [] }, "en").items, []);
});

test("only absolute HTTP(S) links are rendered", () => {
  for (const url of ["javascript:alert(1)", "data:text/html,test", "file:///C:/test", "/relative"]) {
    assert.equal(safeLink(url), "");
  }
  assert.equal(safeLink("https://example.com/doc#anchor"), "https://example.com/doc#anchor");
});
