#!/usr/bin/env node
/**
 * JokerAI External Agent Bridge — Universal Pull-Queue Worker
 *
 * Connects local/IDE coding agents (Claude Code CLI, Cursor, Antigravity, or custom CLI tools)
 * to JokerAI using Bearer token authentication. Zero external npm dependencies (Node.js 18+).
 *
 * Environment variables:
 *   JOKERAI_API_URL              Base API URL (default: http://localhost:3001)
 *   JOKERAI_AGENT_TOKEN          One-time Bearer token generated in JokerAI "Ajanlarım"
 *   JOKERAI_AGENT_RUNNER         "claude" (real Claude Code CLI) | "auto" (demo) | "interactive" | "exec"
 *   JOKERAI_PROJECTS_DIR         Optional workspace root (default: ./jokerai-workspace)
 *   JOKERAI_POLL_INTERVAL_SEC    Heartbeat & poll interval in seconds (default: 10)
 *   JOKERAI_EXEC_CMD             Custom command when JOKERAI_AGENT_RUNNER="exec"
 *   JOKERAI_CLAUDE_BIN           Optional path/name for Claude CLI (default: "claude")
 *
 * Universal Start Command (PowerShell):
 *   $env:JOKERAI_API_URL="https://api-jokerai.abdulsametok.com"; $env:JOKERAI_AGENT_TOKEN="<TOKEN>"; $env:JOKERAI_AGENT_RUNNER="claude"; node scripts/agent_worker.js
 *
 * Universal Start Command (macOS / Linux / Git Bash):
 *   JOKERAI_API_URL="https://api-jokerai.abdulsametok.com" JOKERAI_AGENT_TOKEN="<TOKEN>" JOKERAI_AGENT_RUNNER="claude" node scripts/agent_worker.js
 */

const fs = require("node:fs");
const path = require("node:path");
const { spawn, spawnSync } = require("node:child_process");
const readline = require("node:readline/promises");
const { stdin: input, stdout: output } = require("node:process");

const API_URL = (process.env.JOKERAI_API_URL || "http://localhost:3001").replace(/\/$/, "");
const TOKEN = (process.env.JOKERAI_AGENT_TOKEN || "").trim();
const POLL_SEC = Math.max(2, Number(process.env.JOKERAI_POLL_INTERVAL_SEC || 10));
const RUNNER = (process.env.JOKERAI_AGENT_RUNNER || process.env.JOKERAI_WORKER_MODE || "auto").trim().toLowerCase();
const EXEC_CMD = (process.env.JOKERAI_EXEC_CMD || "").trim();
const CLAUDE_BIN = (process.env.JOKERAI_CLAUDE_BIN || "claude").trim();
const BASE_DIR = process.env.JOKERAI_PROJECTS_DIR || path.join(process.cwd(), "jokerai-workspace");

if (!TOKEN) {
  console.error("[JokerAI Worker] Hata: JOKERAI_AGENT_TOKEN ortam değişkeni tanımlı değil.");
  console.error("JokerAI > Ajanlarım > 'Yeni Harici Ajan Ekle' ekranından token üretip tekrar çalıştırın.");
  process.exit(1);
}

function log(msg) {
  const ts = new Date().toISOString().slice(11, 19);
  console.log(`[${ts}] ${msg}`);
}

async function request(endpoint, options = {}) {
  const res = await fetch(`${API_URL}/api${endpoint}`, {
    ...options,
    headers: {
      Accept: "application/json",
      Authorization: `Bearer ${TOKEN}`,
      ...(options.body ? { "Content-Type": "application/json" } : {}),
      ...(options.headers || {}),
    },
    body: options.body ? JSON.stringify(options.body) : undefined,
  });

  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    throw new Error(`HTTP ${res.status}: ${data.error || res.statusText}`);
  }
  return data;
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function slugify(value) {
  return String(value || "")
    .replace(/İ/g, "i")
    .replace(/I/g, "i")
    .toLowerCase()
    .replace(/ç/g, "c")
    .replace(/ğ/g, "g")
    .replace(/ı/g, "i")
    .replace(/ö/g, "o")
    .replace(/ş/g, "s")
    .replace(/ü/g, "u")
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 48);
}

function prepareTaskDirectory(task) {
  const projectSlug = slugify(task.project?.name || "proje");
  const titleSlug = slugify(task.title || `task-${task.id}`);
  const slug = `task-${task.id}-${titleSlug || projectSlug}`;
  const taskDir = path.join(BASE_DIR, slug);
  fs.mkdirSync(taskDir, { recursive: true });
  return { baseDir: BASE_DIR, slug, taskDir };
}

function parseUntrustedContext(untrustedData) {
  const raw = String(untrustedData || "").trim();
  const match = raw.match(/^<untrusted_data>\s*([\s\S]*?)\s*<\/untrusted_data>$/i);
  const inner = match ? match[1] : raw;
  try {
    return JSON.parse(inner);
  } catch {
    return null;
  }
}

function buildClaudeTaskBrief(payload, taskDir) {
  const { task, agent, system_prompt, untrusted_data } = payload;
  const ctx = parseUntrustedContext(untrusted_data);
  const lines = [
    `# JokerAI Görevi #${task.id}: ${task.title}`,
    "",
    `- **Proje:** ${task.project?.name || "-"}`,
    `- **Öncelik:** ${task.priority || "medium"}`,
    `- **Çalışma Klasörü:** ${taskDir}`,
    `- **Ajan:** ${agent?.name || "Claude Code"} (${agent?.slug || "claude-code-agent"})`,
    "",
    "## Rol / Persona",
    system_prompt || "Sen kıdemli bir yazılım mühendisisin. Verilen plan ve raporu eksiksiz, temiz ve test edilmiş kod olarak uygularsın.",
    "",
    "## Görev Açıklaması",
    task.description || "(açıklama belirtilmedi)",
  ];

  const deps = Array.isArray(ctx?.dependency_artifacts) ? ctx.dependency_artifacts : [];
  const approvedProject = Array.isArray(ctx?.approved_project_artifacts) ? ctx.approved_project_artifacts : [];
  const allApproved = [
    ...deps.map((d) => ({ title: d.title, content: d.content })),
    ...approvedProject.map((a) => ({ title: `${a.task_title} — ${a.title}`, content: a.content })),
  ];

  if (allApproved.length > 0) {
    lines.push("", "## Onaylı Planlar ve Raporlar (JokerAI Çıktıları)");
    for (const art of allApproved) {
      lines.push("", `### ${art.title}`, "", String(art.content || ""));
    }
  }

  if (ctx?.revision_feedback) {
    lines.push("", "## Revizyon Geri Bildirimi (Öncelikli Uygula)", String(ctx.revision_feedback));
  }

  if (Array.isArray(ctx?.comments) && ctx.comments.length > 0) {
    lines.push("", "## Görev Yorumları");
    for (const c of ctx.comments) {
      lines.push(`- **${c.by_agent ? "JokerAI" : c.author || "Üye"}:** ${c.body}`);
    }
  }

  lines.push(
    "",
    "## Uygulama Talimatları",
    "1. Çalışma klasörü içinde (gerekli tüm dosya/klasörlerle) plan ve rapora uygun çalışan kodu yaz.",
    "2. Mümkünse temel doğrulama/test komutlarını çalıştır.",
    "3. Sonunda Türkçe olarak kısa bir özet ver: ne yaptığını, hangi dosyaları oluşturduğunu/değiştirdiğini ve kullanıcının çalıştırmak/test etmek için ne yapması gerektiğini yaz.",
    "",
    "## Ham İzole Bağlam",
    String(untrusted_data || ""),
  );

  return lines.join("\n");
}

function listWorkspaceFiles(dir, maxFiles = 25) {
  const results = [];
  const ignore = new Set([".git", "node_modules", ".next", "dist", "build", "__pycache__", "JOKERAI_TASK.md"]);

  function walk(current, relBase) {
    if (results.length >= maxFiles) return;
    let entries = [];
    try {
      entries = fs.readdirSync(current, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries) {
      if (results.length >= maxFiles) break;
      if (ignore.has(entry.name)) continue;
      const fullPath = path.join(current, entry.name);
      const relPath = relBase ? `${relBase}/${entry.name}` : entry.name;
      if (entry.isDirectory()) {
        walk(fullPath, relPath);
      } else {
        results.push(relPath);
      }
    }
  }

  walk(dir, "");
  return results;
}

function readGitStatusShort(dir) {
  try {
    const res = spawnSync("git", ["status", "--short"], {
      cwd: dir,
      encoding: "utf8",
      timeout: 5000,
    });
    if (res.status === 0 && res.stdout && res.stdout.trim()) {
      return res.stdout.trim();
    }
  } catch {
    // Not a git repo or git not available
  }
  return "";
}

function extractClaudeResultText(stdout) {
  const trimmed = String(stdout || "").trim();
  if (!trimmed) return "";

  try {
    const parsed = JSON.parse(trimmed);
    if (typeof parsed === "string") return parsed;
    if (parsed.result && typeof parsed.result === "string") return parsed.result;
    if (parsed.content && typeof parsed.content === "string") return parsed.content;
    if (parsed.message && typeof parsed.message === "string") return parsed.message;
    if (Array.isArray(parsed.content)) {
      return parsed.content.map((c) => (typeof c === "string" ? c : c.text || "")).join("\n").trim();
    }
    return JSON.stringify(parsed, null, 2);
  } catch {
    return trimmed;
  }
}

function runClaudeCli(promptArg, taskDir) {
  return new Promise((resolve, reject) => {
    const args = ["-p", promptArg, "--output-format", "json"];
    const permMode = (process.env.JOKERAI_CLAUDE_PERMISSION_MODE || "").trim();
    if (permMode) {
      args.push("--permission-mode", permMode);
    }

    log(`Claude Code CLI başlatılıyor (cwd: ${taskDir})...`);
    const child = spawn(CLAUDE_BIN, args, {
      cwd: taskDir,
      stdio: ["ignore", "pipe", "pipe"],
      shell: process.platform === "win32",
    });

    let stdout = "";
    let stderr = "";

    child.stdout.on("data", (chunk) => {
      stdout += chunk.toString();
    });
    child.stderr.on("data", (chunk) => {
      stderr += chunk.toString();
    });

    child.on("error", (err) => {
      reject(new Error(`Claude CLI başlatılamadı (${CLAUDE_BIN}): ${err.message}`));
    });

    child.on("close", (code) => {
      resolve({ code, stdout, stderr });
    });
  });
}

async function sendHeartbeat() {
  const hb = await request("/external_agents/heartbeat", { method: "POST" });
  const specs = Array.isArray(hb.specialties) && hb.specialties.length > 0 ? hb.specialties.join(", ") : "-";
  log(`Heartbeat OK · ajan=${hb.agent?.name || "?"} · durum=${hb.status} · uzmanlık=[${specs}]`);
  return hb;
}

async function pollNextTask() {
  return request("/external_agents/tasks/next", { method: "GET" });
}

function printTaskBanner(payload) {
  const { task, agent, system_prompt, untrusted_data } = payload;
  console.log("\n" + "=".repeat(72));
  console.log(`YENİ GÖREV ALINDI · #${task.id} — ${task.title}`);
  console.log(`Proje: ${task.project?.name || "-"} | Öncelik: ${task.priority} | Tür: ${task.agent_kind || "-"}`);
  console.log(`Ajan: ${agent?.name} (${agent?.slug}) | Runner: ${RUNNER}`);
  console.log("-".repeat(72));
  console.log("GÖREV AÇIKLAMASI:");
  console.log(task.description || "(açıklama yok)");
  if (system_prompt) {
    console.log("-".repeat(72));
    console.log("AJAN PERSONA / SYSTEM PROMPT:");
    console.log(system_prompt);
  }
  if (untrusted_data) {
    console.log("-".repeat(72));
    console.log("İZOLASYONLU BAĞLAM (<untrusted_data>):");
    console.log(String(untrusted_data).slice(0, 800));
  }
  console.log("=".repeat(72) + "\n");
}

async function runWithKeepaliveHeartbeat(fn) {
  const timer = setInterval(() => {
    sendHeartbeat().catch((e) => log(`Arka plan heartbeat uyarısı: ${e.message}`));
  }, 45 * 1000);
  try {
    return await fn();
  } finally {
    clearInterval(timer);
  }
}

async function handleClaudeTask(payload) {
  const { task, agent } = payload;
  const { taskDir } = prepareTaskDirectory(task);

  const briefContent = buildClaudeTaskBrief(payload, taskDir);
  const briefPath = path.join(taskDir, "JOKERAI_TASK.md");
  fs.writeFileSync(briefPath, briefContent, "utf8");
  log(`Görev brifi yazıldı: ${briefPath}`);

  const cliPrompt =
    "Bu çalışma klasöründeki JOKERAI_TASK.md dosyasını oku. İçindeki onaylı plan, rapor ve görev talimatlarını eksiksiz uygula; gerekli kod dosyalarını bu klasörde oluştur, mümkünse test et ve sonunda Türkçe özet ver.";

  try {
    const { code, stdout, stderr } = await runWithKeepaliveHeartbeat(() => runClaudeCli(cliPrompt, taskDir));

    if (code !== 0) {
      const errDetail = (stderr || stdout || `Claude CLI exit code ${code}`).trim().slice(0, 500);
      log(`Claude Code CLI hata ile çıktı (kod=${code}): ${errDetail.slice(0, 160)}`);
      await request(`/external_agents/tasks/${task.id}/fail`, {
        method: "POST",
        body: {
          error: `Claude Code CLI hatası (exit ${code}): ${errDetail}`,
          artifacts: [{ kind: "directory", path: taskDir, summary: "Çalışma klasörü" }],
        },
      });
      return;
    }

    const claudeSummary = extractClaudeResultText(stdout) || "Claude Code CLI görevi tamamladı.";
    const files = listWorkspaceFiles(taskDir, 25);
    const gitStatus = readGitStatusShort(taskDir);

    const summary = [
      `Görev tamamlandı (${agent?.name || "Claude Code CLI"}).`,
      "",
      "### Yapılanlar",
      claudeSummary.slice(0, 2500),
      "",
      "### Senin Yapman Gerekenler",
      `1. Çalışma klasörünü incele: \`${taskDir}\``,
      files.length > 0
        ? `2. Oluşturulan/güncellenen dosyaları (${files.length} dosya) yerelde çalıştırıp doğrula.`
        : "2. Çıktıyı ve klasör içeriğini yerelde doğrula.",
      "3. Uygun görüyorsan JokerAI kartından 'Onayla ve tamamla' butonuna bas; değişiklik istersen geri bildirimle reddet.",
    ].join("\n");

    const artifacts = [
      { kind: "directory", path: taskDir, summary: "Otomatik oluşturulan JokerAI çalışma klasörü" },
      ...files.map((f) => ({ kind: "file", path: f, summary: "Çalışma klasöründeki dosya" })),
    ];
    if (gitStatus) {
      artifacts.push({ kind: "git_status", label: "git status --short", content: gitStatus.slice(0, 1000) });
    }

    const res = await request(`/external_agents/tasks/${task.id}/complete`, {
      method: "POST",
      body: {
        status: "completed",
        summary,
        reason: "Claude Code CLI tarafından yerel çalışma klasöründe plan ve rapora uygun olarak uygulandı.",
        artifacts,
      },
    });
    log(`Görev #${task.id} Claude Code ile tamamlandı · durum=${res.agent_state} · klasör=${taskDir}`);
  } catch (err) {
    log(`Claude Code yürütme hatası: ${err.message}`);
    await request(`/external_agents/tasks/${task.id}/fail`, {
      method: "POST",
      body: {
        error: err.message.slice(0, 500),
        artifacts: [{ kind: "directory", path: taskDir, summary: "Çalışma klasörü" }],
      },
    });
  }
}

async function handleTask(payload) {
  const { task, agent } = payload;
  printTaskBanner(payload);

  if (RUNNER === "claude") {
    await handleClaudeTask(payload);
    return;
  }

  if (RUNNER === "exec" && EXEC_CMD) {
    const { taskDir } = prepareTaskDirectory(task);
    log(`Harici komut çalıştırılıyor (cwd: ${taskDir}): ${EXEC_CMD}`);
    const proc = spawnSync(EXEC_CMD, {
      cwd: taskDir,
      input: JSON.stringify(payload),
      encoding: "utf8",
      shell: true,
      maxBuffer: 10 * 1024 * 1024,
    });

    if (proc.status !== 0) {
      const errText = (proc.stderr || proc.stdout || `Exit code ${proc.status}`).trim();
      log(`Komut başarısız oldu, fail bildiriliyor: ${errText.slice(0, 140)}`);
      await request(`/external_agents/tasks/${task.id}/fail`, {
        method: "POST",
        body: { error: errText.slice(0, 500) },
      });
      return;
    }

    const out = (proc.stdout || "Harici komut başarıyla tamamlandı.").trim();
    const files = listWorkspaceFiles(taskDir, 25);
    await request(`/external_agents/tasks/${task.id}/complete`, {
      method: "POST",
      body: {
        status: "completed",
        summary: `Görev tamamlandı.\n\n${out.slice(0, 2000)}\n\nÇalışma klasörü: ${taskDir}`,
        reason: `${agent?.name || "External worker"} yerel komut ile görevi tamamladı.`,
        artifacts: [
          { kind: "directory", path: taskDir, summary: "Çalışma klasörü" },
          ...files.map((f) => ({ kind: "file", path: f })),
          { kind: "output", label: "CLI Çıktısı", content: out.slice(0, 500) },
        ],
      },
    });
    log(`Görev #${task.id} tamamlandı (awaiting_review).`);
    return;
  }

  if (RUNNER === "interactive") {
    const { taskDir } = prepareTaskDirectory(task);
    log(`Çalışma klasörü hazır: ${taskDir}`);
    const rl = readline.createInterface({ input, output });
    try {
      const action = (await rl.question("İşlem seçin [c=tamamla, h=insana devret, f=hata]: ")).trim().toLowerCase();
      if (action === "f") {
        const errMsg = (await rl.question("Hata açıklaması: ")).trim() || "Yerel yürütme hatası";
        await request(`/external_agents/tasks/${task.id}/fail`, {
          method: "POST",
          body: { error: errMsg },
        });
        log(`Görev #${task.id} başarısız olarak bildirildi (needs_human).`);
      } else if (action === "h") {
        const reason = (await rl.question("İnsan devri gerekçesi: ")).trim() || "Ek karar/onay gerekiyor";
        await request(`/external_agents/tasks/${task.id}/complete`, {
          method: "POST",
          body: { status: "needs_human", reason, summary: reason },
        });
        log(`Görev #${task.id} insan onayına devredildi (needs_human).`);
      } else {
        const summary =
          (await rl.question("Tamamlama özeti: ")).trim() ||
          `Görev tamamlandı. ${agent?.name || "Harici ajan"} yerel çalışma ortamında uyguladı.`;
        const filesRaw = (await rl.question("Değişen dosyalar / PR linki (virgülle, opsiyonel): ")).trim();
        const extra = filesRaw
          ? filesRaw
              .split(",")
              .map((s) => s.trim())
              .filter(Boolean)
          : [];
        const files = listWorkspaceFiles(taskDir, 25);
        await request(`/external_agents/tasks/${task.id}/complete`, {
          method: "POST",
          body: {
            status: "completed",
            summary,
            artifacts: [
              { kind: "directory", path: taskDir, summary: "Çalışma klasörü" },
              ...files.map((f) => ({ kind: "file", path: f })),
              ...extra,
            ],
          },
        });
        log(`Görev #${task.id} tamamlandı ve onaya sunuldu (awaiting_review).`);
      }
    } finally {
      rl.close();
    }
    return;
  }

  // Default "auto" demo mode: create workspace brief and submit structured summary + artifacts.
  const { taskDir } = prepareTaskDirectory(task);
  const briefPath = path.join(taskDir, "JOKERAI_TASK.md");
  fs.writeFileSync(briefPath, buildClaudeTaskBrief(payload, taskDir), "utf8");
  log(`Demo (auto) modu: #${task.id} için klasör hazırlandı (${taskDir}), simülasyon (3 sn)...`);
  await sleep(3000);

  const summary = [
    `Görev tamamlandı (${agent?.name || "Harici ajan"}).`,
    "",
    "### Yapılanlar",
    `'${task.title}' görevi yerel çalışma klasöründe (${taskDir}) plan ve rapor bağlamına göre işlendi.`,
    "",
    "### Senin Yapman Gerekenler",
    `1. \`${taskDir}\` klasörünü kontrol et.`,
    "2. Gerçek Claude Code CLI yürütmesi için worker'ı `JOKERAI_AGENT_RUNNER=claude` ile başlat.",
    "3. Uygun görüyorsan JokerAI kartından 'Onayla ve tamamla' butonuna bas.",
  ].join("\n");

  const artifacts = [
    { kind: "directory", path: taskDir, summary: "Otomatik oluşturulan çalışma klasörü" },
    { kind: "file", path: "JOKERAI_TASK.md", summary: "Plan ve rapor bağlam dosyası" },
  ];

  const res = await request(`/external_agents/tasks/${task.id}/complete`, {
    method: "POST",
    body: {
      status: "completed",
      summary,
      reason: "Harici IDE/CLI worker tarafından yerel çalışma klasöründe tamamlandı.",
      artifacts,
    },
  });
  log(`Görev #${task.id} tamamlandı · yeni durum=${res.agent_state} · ajan=${res.agent_status}`);
}

async function main() {
  log(`JokerAI External Agent Worker başlatılıyor...`);
  log(`API: ${API_URL} | Poll: ${POLL_SEC}s | Runner: ${RUNNER} | Workspace: ${BASE_DIR}`);

  let stopping = false;
  process.on("SIGINT", () => {
    log("Durdurma sinyali alındı, çıkılıyor...");
    stopping = true;
    process.exit(0);
  });

  while (!stopping) {
    try {
      await sendHeartbeat();
      const next = await pollNextTask();
      if (next && next.task) {
        await handleTask(next);
      }
    } catch (err) {
      log(`Bağlantı/yürütme hatası: ${err.message}`);
    }
    await sleep(POLL_SEC * 1000);
  }
}

main();
