const vscode = require("vscode");
const fs = require("fs");
const path = require("path");
const http = require("http");
const https = require("https");

const CONFIG_PATH = path.join(
  process.env.USERPROFILE || process.env.HOME || "",
  ".cybdev",
  "cursor",
  "config.json"
);

const POLL_INTERVAL_MS = 30_000;

/** @type {vscode.StatusBarItem | undefined} */
let statusBarItem;

function loadConfig() {
  try {
    const raw = fs.readFileSync(CONFIG_PATH, "utf8");
    return JSON.parse(raw);
  } catch {
    return {};
  }
}

function getBaseUrl(serverUrl) {
  if (!serverUrl) return "";
  return String(serverUrl).replace(/\/api\/telemetry\/?$/, "");
}

function httpGet(url, headers = {}) {
  return new Promise((resolve, reject) => {
    const lib = url.startsWith("https") ? https : http;
    const req = lib.get(url, { headers, timeout: 5000 }, (res) => {
      let body = "";
      res.on("data", (chunk) => (body += chunk));
      res.on("end", () => {
        resolve({ status: res.statusCode || 0, body });
      });
    });
    req.on("error", reject);
    req.on("timeout", () => {
      req.destroy();
      reject(new Error("timeout"));
    });
  });
}

function formatDuration(totalSeconds) {
  const seconds = Math.max(0, Number(totalSeconds) || 0);
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor((seconds % 3600) / 60);
  if (hours > 0) return `${hours}h ${minutes}m`;
  if (minutes > 0) return `${minutes}m`;
  return "<1m";
}

function buildHeaders(apiKey) {
  const headers = { Accept: "application/json" };
  if (apiKey) headers.Authorization = `Bearer ${apiKey}`;
  return headers;
}

async function fetchTodayStats(baseUrl, cfg) {
  const authorId = cfg.author_id || cfg.author || "";
  const author = cfg.author || cfg.author_id || "";
  const params = new URLSearchParams();
  if (authorId) params.set("author_id", authorId);
  if (author) params.set("author", author);
  const url = `${baseUrl}/api/stats/author/today?${params.toString()}`;
  const res = await httpGet(url, buildHeaders(cfg.api_key));
  if (res.status !== 200) throw new Error(`stats HTTP ${res.status}`);
  return JSON.parse(res.body);
}

async function checkHealth(baseUrl, apiKey) {
  const res = await httpGet(`${baseUrl}/health`, buildHeaders(apiKey));
  return res.status === 200;
}

async function refreshStatusBar() {
  if (!statusBarItem) return;

  const cfg = loadConfig();
  const baseUrl = getBaseUrl(cfg.server_url);

  if (!baseUrl) {
    statusBarItem.text = "$(debug-disconnect) CybDev";
    statusBarItem.tooltip = "CybDev: конфиг не найден. Запустите install.bat";
    statusBarItem.color = new vscode.ThemeColor("statusBarItem.warningForeground");
    statusBarItem.backgroundColor = undefined;
    return;
  }

  try {
    const online = await checkHealth(baseUrl, cfg.api_key);
    if (!online) throw new Error("health failed");

    let timeLabel = "";
    let tooltipLines = [
      "CybDev Telemetry",
      "Сервер: подключен",
      `URL: ${baseUrl}`,
    ];

    try {
      const stats = await fetchTodayStats(baseUrl, cfg);
      timeLabel = formatDuration(stats.active_seconds);
      tooltipLines.push(
        `Сегодня: ${timeLabel}`,
        `Промптов: ${stats.prompts || 0}`,
        `Событий: ${stats.events || 0}`
      );
    } catch {
      timeLabel = "--";
      tooltipLines.push("Статистика недоступна");
    }

    statusBarItem.text = `$(pass-filled) ${timeLabel}`;
    statusBarItem.tooltip = tooltipLines.join("\n");
    statusBarItem.color = new vscode.ThemeColor("charts.green");
    statusBarItem.backgroundColor = undefined;
  } catch {
    statusBarItem.text = "$(error) CybDev";
    statusBarItem.tooltip = [
      "CybDev Telemetry",
      "Сервер: нет связи",
      `URL: ${baseUrl}`,
      "Данные буферизуются локально",
    ].join("\n");
    statusBarItem.color = new vscode.ThemeColor("errorForeground");
    statusBarItem.backgroundColor = new vscode.ThemeColor(
      "statusBarItem.errorBackground"
    );
  }
}

function openDashboard() {
  const cfg = loadConfig();
  const baseUrl = getBaseUrl(cfg.server_url) || "http://localhost:8765";
  vscode.env.openExternal(vscode.Uri.parse(baseUrl + "/"));
}

/**
 * @param {vscode.ExtensionContext} context
 */
function activate(context) {
  statusBarItem = vscode.window.createStatusBarItem(
    vscode.StatusBarAlignment.Right,
    100
  );
  statusBarItem.command = "cybdev.openDashboard";
  statusBarItem.show();
  context.subscriptions.push(statusBarItem);

  const refreshCmd = vscode.commands.registerCommand(
    "cybdev.refreshStatus",
    () => refreshStatusBar()
  );
  const openCmd = vscode.commands.registerCommand(
    "cybdev.openDashboard",
    () => openDashboard()
  );
  context.subscriptions.push(refreshCmd, openCmd);

  refreshStatusBar();
  const timer = setInterval(refreshStatusBar, POLL_INTERVAL_MS);
  context.subscriptions.push({ dispose: () => clearInterval(timer) });
}

function deactivate() {
  statusBarItem = undefined;
}

module.exports = { activate, deactivate };
