import { LANGUAGES, browserLanguage, sourceUrl, normalizeChecklist, reviewFor, filterItems, safeLink } from "./model.mjs";
import { translate } from "./i18n.mjs";
import { CATALOG_URL, CATALOG_SNAPSHOT_URL, discoverServices, supportsLanguage } from "./catalog.mjs";

const $ = (id) => document.getElementById(id);
const STORAGE_KEY = "aks-checklist.reviews.v1";
const CATALOG_STORAGE_KEY = "azure-checklist.catalog.v1";
const initialLanguage = browserLanguage(navigator.languages?.length ? navigator.languages : [navigator.language]);
const state = {
  checklist: null, reviews: new Map(), transient: new Map(), language: initialLanguage,
  controller: null, requestId: 0, requestedLanguage: initialLanguage, storageFailed: false,
  services: [], service: "aks", requestedService: "aks", retryCatalog: false,
  loadedService: null, catalogNotice: null, catalogStorageFailed: false,
  catalogNoticeDismissed: false,
};
const t = (key, values) => translate(state.language, key, values);

try {
  const stored = JSON.parse(localStorage.getItem(STORAGE_KEY) || "{}");
  if (!stored || typeof stored !== "object" || Array.isArray(stored)) throw new Error("Invalid reviews");
  for (const [guid, review] of Object.entries(stored)) {
    if (!review || !Number.isInteger(review.statusIndex) || typeof review.comments !== "string") {
      throw new Error("Invalid review");
    }
    state.reviews.set(guid.includes(":") ? guid : `aks:${guid.toLowerCase()}`, review);
  }
} catch {
  state.storageFailed = true;
}

function element(tag, className, content) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (content !== undefined) node.textContent = content;
  return node;
}

function updateSaveNote() {
  $("save-note").textContent = `${t("translation")} ${t(state.storageFailed ? "storage" : "saved")}`;
}

function updateCatalogNotice() {
  const notices = [];
  if (state.catalogNotice) notices.push(t(state.catalogNotice.key, { reason: state.catalogNotice.reason }));
  if (state.catalogStorageFailed) notices.push(t("catalogStorageFailed"));
  $("catalog-notice").hidden = state.catalogNoticeDismissed || !notices.length;
  $("catalog-message").textContent = notices.join(" ");
}

function applyLanguage() {
  document.documentElement.lang = state.language;
  document.title = t("title");
  document.querySelectorAll("[data-i18n]").forEach((node) => {
    node.textContent = t(node.dataset.i18n);
  });
  $("search").placeholder = t("searchHint");
  $("checklist").setAttribute("aria-label", t("table"));
  document.querySelector(".table-scroll").setAttribute("aria-label", t("table"));
  $("storage-warning").textContent = t("storage");
  $("storage-warning").hidden = !state.storageFailed;
  updateSaveNote();
  updateCatalogNotice();
}

function currentReview(item) {
  return reviewFor(item, state.reviews, state.transient, state.checklist.statuses.length);
}

function saveReview(item, changes) {
  const review = { ...currentReview(item), ...changes };
  if (item.reviewKey) {
    state.reviews.set(item.reviewKey, review);
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(Object.fromEntries(state.reviews)));
    } catch {
      state.storageFailed = true;
      $("storage-warning").hidden = false;
      $("storage-warning").textContent = t("storage");
    }
  } else {
    state.transient.set(item.key, review);
  }
  updateSaveNote();
  renderMetrics();
}

function options(select, values) {
  select.replaceChildren(new Option(t("all"), ""));
  for (const { value, label } of values) select.add(new Option(label, value));
}

function resetFilters() {
  $("filters").reset();
  renderRows();
}

function populateFilters() {
  const items = state.checklist.items;
  for (const field of ["category", "waf", "severity"]) {
    const values = [...new Set(items.map((item) => item[field]).filter(Boolean))];
    options($(`${field}-filter`), values.map((value) => ({ value, label: value })));
  }
  options($("status-filter"), state.checklist.statuses.map((status, index) => ({
    value: String(index), label: status.name,
  })));
  $("search").value = "";
}

function renderMetrics() {
  const items = state.checklist.items;
  const reviews = items.map(currentReview);
  const reviewed = reviews.filter((review) => review.statusIndex !== 0).length;
  const percent = items.length ? Math.round(reviewed / items.length * 100) : 0;
  $("total-count").textContent = items.length;
  $("reviewed-count").textContent = reviewed;
  $("open-count").textContent = reviews.filter((review) => review.statusIndex === 1).length;
  $("fulfilled-count").textContent = reviews.filter((review) => review.statusIndex === 2).length;
  $("review-progress").value = percent;
  $("review-progress").textContent = `${percent}%`;
  $("progress-value").textContent = `${percent}%`;
  $("review-progress").setAttribute("aria-valuetext", t("complete", { percent }));
}

function appendLink(parent, address, label) {
  const url = safeLink(address);
  if (!url) return;
  const link = element("a", "", label);
  link.href = url;
  link.target = "_blank";
  link.rel = "noopener noreferrer";
  parent.append(link);
}

function technicalDetails(item) {
  const details = element("details");
  details.append(element("summary", "", t("details")));
  const list = element("dl");
  const pairs = [
    [t("guid"), item.guid],
    [t("service"), item.service],
    [t("ammp"), item.ammp],
    [t("weights"), Object.entries(item.modifiers)
      .filter(([, value]) => value !== null).map(([key, value]) => `${key}: ${value}`).join(" / ")],
    [t("origin"), item.source],
  ];
  for (const [name, value] of pairs) {
    if (value) list.append(element("dt", "", name), element("dd", "", value));
  }
  details.append(list);
  if (item.graph) {
    details.append(element("p", "", t("graph")));
    const pre = element("pre");
    pre.append(element("code", "", item.graph));
    details.append(pre);
  }
  return details;
}

function renderRow(item) {
  const review = currentReview(item);
  const tr = element("tr");
  tr.dataset.key = item.key;
  const id = element("th", "", item.id || t("missing"));
  id.scope = "row";
  const area = element("td");
  area.append(element("div", "area-name", item.category || t("missing")));
  if (item.subcategory) area.append(element("div", "subtle", item.subcategory));
  const content = element("td");
  content.append(element("div", "recommendation", item.text || t("missing")));
  if (item.description) content.append(element("p", "description", item.description));
  if (item.link || item.training) {
    const links = element("nav", "reference-links");
    links.setAttribute("aria-label", t("forItem", { label: t("references"), id: item.id }));
    appendLink(links, item.link, `${t("more")} ↗`);
    appendLink(links, item.training, `${t("training")} ↗`);
    content.append(links);
  }
  content.append(technicalDetails(item));
  const pillar = element("td");
  if (item.waf) pillar.append(element("span", "pillar", item.waf));
  if (item.service) pillar.append(element("div", "subtle", item.service));
  const severity = element("td");
  severity.append(element("span", `severity severity-${item.severityIndex}`, item.severity || t("missing")));
  const statusCell = element("td");
  const select = element("select", "row-status");
  select.setAttribute("aria-label", t("forItem", { label: t("status"), id: item.id || item.key }));
  state.checklist.statuses.forEach((status, index) => select.add(new Option(status.name, String(index))));
  select.value = String(review.statusIndex);
  select.title = state.checklist.statuses[review.statusIndex].description;
  select.addEventListener("change", () => {
    saveReview(item, { statusIndex: Number(select.value) });
    renderRows();
    const next = [...$("checklist-body").rows].find((row) => row.dataset.key === item.key);
    if (next) next.querySelector("select").focus();
    else $("status-filter").focus();
  });
  statusCell.append(select);
  const notesCell = element("td");
  const notes = element("textarea", "row-notes");
  notes.value = review.comments;
  notes.rows = 2;
  notes.maxLength = 10000;
  notes.placeholder = t("notePlaceholder");
  notes.setAttribute("aria-label", t("forItem", { label: t("notes"), id: item.id || item.key }));
  notes.addEventListener("input", () => saveReview(item, { comments: notes.value }));
  notesCell.append(notes);
  tr.append(id, area, content, pillar, severity, statusCell, notesCell);
  return tr;
}

function renderRows() {
  if (!state.checklist) return;
  const visible = filterItems(state.checklist.items, {
    query: $("search").value,
    category: $("category-filter").value,
    waf: $("waf-filter").value,
    severity: $("severity-filter").value,
    status: $("status-filter").value,
  }, currentReview);
  $("checklist-body").replaceChildren(...visible.map(renderRow));
  $("empty-state").hidden = visible.length > 0;
  $("row-count").textContent = t("rows", { visible: visible.length, total: state.checklist.items.length });
}

function populateLanguages(service, language) {
  for (const option of $("language").options) {
    const supported = supportsLanguage(service, option.value);
    option.disabled = !supported;
    const label = LANGUAGES.find(({ code }) => code === option.value).label;
    option.textContent = supported ? label : `${label} (${t("unavailable")})`;
  }
  $("language").value = language;
}

function preferredLanguage(service, requested) {
  if (supportsLanguage(service, requested)) return requested;
  return LANGUAGES.find(({ code }) => code === "en" && supportsLanguage(service, code))?.code
    || LANGUAGES.find(({ code }) => supportsLanguage(service, code))?.code;
}

async function fetchJson(url, signal) {
  const response = await fetch(url, { signal, cache: "no-store" });
  if (!response.ok) {
    const error = new Error("HTTP error");
    error.status = response.status;
    throw error;
  }
  return response.json();
}

function errorReason(error, timedOut) {
  return timedOut ? t("timeout")
    : error.status ? t("http", { code: error.status })
      : error instanceof SyntaxError ? t("invalid") : t("network");
}

function catalogServices(catalog) {
  const services = discoverServices(catalog)
    .filter((service) => LANGUAGES.some(({ code }) => supportsLanguage(service, code)));
  if (!services.length) throw new SyntaxError("No supported checklist languages");
  return services;
}

async function refreshCatalog() {
  state.controller?.abort();
  let controller = new AbortController();
  state.controller = controller;
  const requestId = ++state.requestId;
  let timeout = setTimeout(() => controller.abort(), 20000);
  $("service").disabled = true;
  $("language").disabled = true;
  $("reload").disabled = true;
  $("load-error").hidden = true;
  $("load-status").classList.add("loading");
  $("load-status").textContent = t("discovering");
  try {
    let services;
    let notice = null;
    let storageFailed = false;
    try {
      const catalog = await fetchJson(CATALOG_URL, controller.signal);
      services = catalogServices(catalog);
      if (requestId !== state.requestId) return;
      try {
        localStorage.setItem(CATALOG_STORAGE_KEY, JSON.stringify(catalog));
      } catch {
        storageFailed = true;
      }
    } catch (error) {
      if (requestId !== state.requestId) return;
      const reason = errorReason(error, controller.signal.aborted);
      clearTimeout(timeout);
      try {
        const cached = localStorage.getItem(CATALOG_STORAGE_KEY);
        if (cached !== null) services = catalogServices(JSON.parse(cached));
      } catch {
        storageFailed = true;
      }
      if (services) {
        notice = { key: "catalogCached", reason };
      } else {
        controller = new AbortController();
        state.controller = controller;
        timeout = setTimeout(() => controller.abort(), 20000);
        const catalog = await fetchJson(CATALOG_SNAPSHOT_URL, controller.signal);
        services = catalogServices(catalog);
        notice = { key: "catalogSnapshot", reason };
      }
    }
    if (requestId !== state.requestId) return;
    state.services = services;
    state.catalogNotice = notice;
    state.catalogStorageFailed = storageFailed;
    state.catalogNoticeDismissed = false;
    updateCatalogNotice();
    $("service").replaceChildren(...services.map((service) =>
      new Option(`${service.label} (${service.id})`, service.id)));
    const service = services.find(({ id }) => id === state.service) || services[0];
    $("service").value = service.id;
    const language = preferredLanguage(service, state.language);
    populateLanguages(service, language);
    clearTimeout(timeout);
    $("service").disabled = false;
    $("language").disabled = false;
    await loadChecklist(language, service.id, state.language);
  } catch (error) {
    if (requestId !== state.requestId) return;
    state.retryCatalog = true;
    $("error-message").textContent = t("catalogFailed", {
      reason: errorReason(error, controller.signal.aborted),
    });
    $("load-error").hidden = false;
    $("load-status").textContent = "";
  } finally {
    clearTimeout(timeout);
    if (requestId === state.requestId) {
      $("load-status").classList.remove("loading");
      $("service").disabled = !state.services.length;
      $("language").disabled = !state.services.length;
      $("reload").disabled = false;
    }
  }
}

async function loadChecklist(language, serviceId = state.service, requestedLanguage = language) {
  state.controller?.abort();
  const controller = new AbortController();
  state.controller = controller;
  state.requestedLanguage = language;
  state.requestedService = serviceId;
  state.retryCatalog = false;
  const requestId = ++state.requestId;
  let timedOut = false;
  const timeout = setTimeout(() => { timedOut = true; controller.abort(); }, 20000);
  $("reload").disabled = true;
  $("load-error").hidden = true;
  $("checklist").setAttribute("aria-busy", "true");
  $("load-status").classList.add("loading");
  const languageLabel = LANGUAGES.find(({ code }) => code === language).label;
  $("load-status").textContent = t("loading", { language: languageLabel });
  try {
    const service = state.services.find(({ id }) => id === serviceId);
    if (!service || !supportsLanguage(service, language)) throw new SyntaxError("Unsupported language");
    const data = await fetchJson(sourceUrl(language, serviceId), controller.signal);
    let checklist;
    try {
      checklist = normalizeChecklist(data, language, serviceId);
    } catch {
      throw new SyntaxError("Invalid checklist");
    }
    if (requestId !== state.requestId) return;
    state.checklist = checklist;
    state.language = language;
    state.service = serviceId;
    state.loadedService = service;
    state.transient.clear();
    $("service").value = serviceId;
    applyLanguage();
    populateLanguages(service, language);
    $("product-tag").textContent = serviceId.replaceAll("_", " ").toUpperCase();
    const notices = [];
    if (requestedLanguage !== language) {
      notices.push(t("languageFallback", {
        service: service.label,
        requested: LANGUAGES.find(({ code }) => code === requestedLanguage)?.label || requestedLanguage,
        actual: languageLabel,
      }));
    }
    $("language-notice").textContent = notices.join(" ");
    $("language-notice").hidden = !notices.length;
    $("checklist-title").textContent = checklist.metadata.name;
    $("release-state").textContent = checklist.metadata.state;
    $("release-state").hidden = !checklist.metadata.state;
    $("updated-at").textContent = checklist.metadata.timestamp || t("missing");
    $("source-link").href = checklist.source;
    populateFilters();
    renderMetrics();
    renderRows();
    document.querySelector(".table-scroll").scrollTop = 0;
    $("load-status").textContent = t("loaded", { count: checklist.items.length });
  } catch (error) {
    if (requestId !== state.requestId) return;
    const reason = errorReason(error, timedOut);
    $("load-status").textContent = "";
    $("error-message").textContent = t("failed", { language: languageLabel, reason });
    $("load-error").hidden = false;
    if (state.checklist) {
      if (![...$("service").options].some((option) => option.value === state.service)) {
        $("service").add(new Option(state.loadedService.label, state.service));
      }
      $("service").value = state.service;
      populateLanguages(state.loadedService, state.language);
    }
  } finally {
    clearTimeout(timeout);
    if (requestId === state.requestId) {
      $("reload").disabled = false;
      $("load-status").classList.remove("loading");
      $("checklist").setAttribute("aria-busy", "false");
    }
  }
}

$("service").addEventListener("change", () => {
  const service = state.services.find(({ id }) => id === $("service").value);
  const requested = $("language").value;
  const language = preferredLanguage(service, requested);
  populateLanguages(service, language);
  loadChecklist(language, service.id, requested);
});
$("language").addEventListener("change", (event) => loadChecklist(event.target.value, $("service").value));
$("reload").addEventListener("click", refreshCatalog);
$("dismiss-catalog-notice").addEventListener("click", () => {
  state.catalogNoticeDismissed = true;
  updateCatalogNotice();
  $("reload").focus();
});
$("retry").addEventListener("click", () => state.retryCatalog
  ? refreshCatalog() : loadChecklist(state.requestedLanguage, state.requestedService));
$("filters").addEventListener("submit", (event) => event.preventDefault());
$("search").addEventListener("input", renderRows);
for (const name of ["category", "waf", "severity", "status"]) {
  $(`${name}-filter`).addEventListener("change", renderRows);
}
$("reset-filters").addEventListener("click", resetFilters);
$("language").value = state.language;
applyLanguage();
refreshCatalog();
