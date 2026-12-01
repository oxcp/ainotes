import { upstreamLanguage } from "./catalog.mjs";
import { Converter } from "./vendor/opencc-t2cn.mjs";

export const simplify = Converter({ from: "tw", to: "cn" });

export const LANGUAGES = Object.freeze([
  { code: "en", label: "English" },
  { code: "zh-Hans", label: "简体中文" },
  { code: "zh-Hant", label: "繁體中文" },
  { code: "ja", label: "日本語" },
  { code: "ko", label: "한국어" },
  { code: "es", label: "Español" },
  { code: "pt", label: "Português" },
]);

export function browserLanguage(languages) {
  for (const language of languages) {
    const locale = language.toLowerCase();
    const base = locale.split("-")[0];
    if (base === "zh") {
      if (/-hans(?:-|$)/.test(locale)) return "zh-Hans";
      return /-(hant|tw|hk|mo)(?:-|$)/.test(locale) ? "zh-Hant" : "zh-Hans";
    }
    if (LANGUAGES.some(({ code }) => code === base)) return base;
  }
  return "en";
}

export function sourceUrl(language, service = "aks") {
  if (!LANGUAGES.some(({ code }) => code === language)) {
    throw new Error("Unsupported checklist language");
  }
  if (!/^[a-zA-Z0-9_]+$/.test(service)) throw new Error("Invalid checklist service");
  return `https://raw.githubusercontent.com/Azure/review-checklists/main/checklists/${service}_checklist.${upstreamLanguage(language)}.json`;
}

function isObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

export function entries(value, name) {
  let result;
  if (Array.isArray(value)) {
    result = value;
  } else if (isObject(value)) {
    result = Object.keys(value).map((_, index) => {
      if (!Object.hasOwn(value, String(index))) {
        throw new Error(`${name}: expected consecutive keys starting at 0`);
      }
      return value[String(index)];
    });
  } else {
    throw new Error(`${name}: expected an array or numbered object`);
  }
  if (result.some((entry) => !isObject(entry))) {
    throw new Error(`${name}: expected object entries`);
  }
  return result;
}

export function text(value) {
  return typeof value === "string" && !value.endsWith("nbsp") ? value : "";
}

export function safeLink(value) {
  try {
    const url = new URL(text(value));
    return ["https:", "http:"].includes(url.protocol) ? url.href : "";
  } catch {
    return "";
  }
}

function modifier(value) {
  if (!["string", "number"].includes(typeof value) || String(value).trim() === "") return null;
  const number = Number(value);
  return Number.isFinite(number) ? number : null;
}

export function normalizeChecklist(document, language, service = "aks") {
  const url = sourceUrl(language, service);
  const display = (value) => language === "zh-Hans" ? simplify(text(value)) : text(value);
  if (!isObject(document) || !Object.hasOwn(document, "items")) {
    throw new Error("The JSON must contain an items collection");
  }
  const list = (name) =>
    Object.hasOwn(document, name) ? entries(document[name], name) : [];
  const statuses = list("status").map((status) => ({
    name: display(status.name),
    description: display(status.description),
  }));
  if (statuses.some((status) => !status.name)) throw new Error("Invalid status name");
  if (!statuses.length) statuses.push({ name: "Not verified", description: "" });
  const severities = list("severities").map((entry) => display(entry.name)).filter(Boolean);
  const yesno = list("yesno").map((entry) => display(entry.name));
  const items = entries(document.items, "items").map((item, index) => {
    const initialStatus = display(isObject(item.status) ? item.status.name : item.status);
    const statusIndex = statuses.findIndex((status) => status.name === initialStatus);
    const guid = text(item.guid);
    return {
      key: `${service}:${language}:${index}`,
      guid,
      reviewKey: guid ? `${service}:${guid.toLowerCase()}` : null,
      id: text(item.id),
      category: display(item.category),
      subcategory: display(item.subcategory),
      waf: display(item.waf),
      service: display(item.service),
      text: display(item.text),
      description: display(item.description),
      severity: display(item.severity),
      severityIndex: severities.indexOf(display(item.severity)),
      link: safeLink(item.link),
      training: safeLink(item.training),
      graph: text(item.graph) || text(item.graph_success),
      source: text(item.checklist) || text(item.source) || url,
      ammp: typeof item.ammp === "boolean" ? (item.ammp ? yesno[0] || "Yes" : yesno[1] || "No") : "",
      modifiers: Object.fromEntries(
        ["security", "cost", "scale", "simple", "ha"].map((key) => [key, modifier(item[key])]),
      ),
      initialReview: {
        statusIndex: Math.max(0, statusIndex),
        comments: display(item.comments),
      },
    };
  });
  return {
    language,
    service,
    source: url,
    metadata: {
      name: display(document.metadata?.name) || `${service} Review`,
      state: display(document.metadata?.state),
      timestamp: display(document.metadata?.timestamp),
      waf: display(document.metadata?.waf),
    },
    statuses,
    severities,
    items,
  };
}

export function reviewFor(item, reviews, transient, statusCount) {
  const saved = item.reviewKey ? reviews.get(item.reviewKey) : transient.get(item.key);
  if (!saved) return item.initialReview;
  return {
    statusIndex:
      Number.isInteger(saved.statusIndex) && saved.statusIndex >= 0 && saved.statusIndex < statusCount
        ? saved.statusIndex
        : item.initialReview.statusIndex,
    comments: typeof saved.comments === "string" ? saved.comments : item.initialReview.comments,
  };
}

export function filterItems(items, filters, getReview) {
  const query = filters.query.trim().toLocaleLowerCase();
  return items.filter((item) => {
    if (filters.category && item.category !== filters.category) return false;
    if (filters.waf && item.waf !== filters.waf) return false;
    if (filters.severity && item.severity !== filters.severity) return false;
    if (filters.status !== "" && String(getReview(item).statusIndex) !== filters.status) return false;
    return !query || [
      item.id, item.category, item.subcategory, item.service,
      item.text, item.description, item.guid, getReview(item).comments,
    ].some((value) => value.toLocaleLowerCase().includes(query));
  });
}
