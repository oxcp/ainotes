export const CATALOG_URL = "https://api.github.com/repos/Azure/review-checklists/git/trees/main:checklists";
export const CATALOG_SNAPSHOT_URL = new URL("./catalog-snapshot.json", import.meta.url).href;

const names = {
  acr: "Azure Container Registry", adf: "Azure Data Factory", ado: "Azure DevOps",
  adx: "Azure Data Explorer", afd: "Azure Front Door", ai_lz: "AI Landing Zone",
  aks: "Azure Kubernetes Service (AKS)", alz: "Azure Landing Zone",
  apim: "Azure API Management", appsvc: "Azure App Service",
  aro: "Azure Red Hat OpenShift", avd: "Azure Virtual Desktop",
  avs: "Azure VMware Solution — Design", avs_implementation: "Azure VMware Solution — Implementation",
  azfun: "Azure Functions", azure_arc: "Azure Arc", azure_storage: "Azure Storage",
  azurebotservice: "Azure Bot Service", azurespringapps: "Azure Spring Apps",
  blob_storage: "Azure Blob Storage", container_apps: "Azure Container Apps",
  cosmosdb: "Azure Cosmos DB", cost: "Cost Optimization", databricks: "Azure Databricks",
  datasecurity: "Data Security", device_provisioning_service: "IoT Device Provisioning Service",
  device_update: "Device Update for IoT Hub", dns: "Azure DNS", eh: "Azure Event Hubs",
  hci: "Azure Stack HCI", identity: "Identity", iot_hub: "Azure IoT Hub",
  keyvault: "Azure Key Vault", logic_app: "Azure Logic Apps", multitenancy: "Multitenancy",
  mysql: "Azure Database for MySQL", network_appdelivery: "Application Delivery Networking",
  postgreSQL: "Azure Database for PostgreSQL", purview: "Microsoft Purview",
  recoveryservicesvault: "Recovery Services Vault", redis: "Azure Cache for Redis",
  resiliency: "Resiliency", sap: "SAP on Azure", security: "Security (Deprecated)",
  servicebus: "Azure Service Bus", servicefabric: "Azure Service Fabric",
  sql: "SQL Migration", sqldb: "Azure SQL Database Security",
  streamanalytics: "Azure Stream Analytics", synapse: "Azure Synapse Analytics",
  waf: "Well-Architected Framework",
};

export function discoverServices(document) {
  if (!Array.isArray(document?.tree) || document.truncated) {
    throw new SyntaxError("Invalid or truncated GitHub directory");
  }
  const services = new Map();
  for (const entry of document.tree) {
    if (entry.type !== "blob") continue;
    const match = /^([a-zA-Z0-9_]+)_checklist\.([a-z]{2}(?:-[a-zA-Z]+)?)\.json$/.exec(entry.path);
    if (!match) continue;
    const [, id, language] = match;
    if (!services.has(id)) services.set(id, {
      id, label: names[id] || id.replaceAll("_", " "), languages: [],
    });
    const service = services.get(id);
    if (!service.languages.includes(language)) service.languages.push(language);
  }
  if (!services.size) throw new SyntaxError("No service checklists found");
  return [...services.values()].sort((a, b) => a.label.localeCompare(b.label, "en"));
}

export function upstreamLanguage(language) {
  return language === "zh-Hans" ? "zh-Hant" : language;
}

export function supportsLanguage(service, language) {
  return service.languages.includes(upstreamLanguage(language));
}
