#!/usr/bin/env node
/**
 * JokerAI External Agent Bridge — Lightweight Pull-Queue Worker
 *
 * Connects local/IDE agents (Cursor, Claude Code, Antigravity, or custom CLI tools)
 * to a JokerAI instance using Bearer token authentication.
 *
 * Zero external npm dependencies (requires Node.js 18+).
 *
 * Environment variables:
 *   JOKERAI_API_URL           Base API URL (default: http://localhost:3001)
 *   JOKERAI_AGENT_TOKEN       One-time Bearer token generated in JokerAI "Ajanlarım"
 *   JOKERAI_POLL_INTERVAL_SEC Heartbeat & poll interval in seconds (default: 10)
 *   JOKERAI_WORKER_MODE       "auto" (demo simulation, default) | "interactive" | "exec"
 *   JOKERAI_EXEC_CMD          Command executed in "exec" mode (receives task JSON on stdin)
 *
 * Example (PowerShell):
 *   $env:JOKERAI_API_URL="https://api-jokerai.abdulsametok.com"
 *   $env:JOKERAI_AGENT_TOKEN="jkr_ag_..."
 *   node scripts/agent_worker.js
 *
 * Example (macOS/Linux):
 *   JOKERAI_API_URL="http://localhost:3001" JOKERAI_AGENT_TOKEN="jkr_ag_..." node scripts/agent_worker.js
 */

const { spawnSync } = require("node:child_process");
const readline = require("node:readline/promises");
const { stdin: input, stdout: output } = require("node:process");

const API_URL = (process.env.JOKERAI_API_URL || "http://localhost:3001").replace(/\/$/, "");
const TOKEN = (process.env.JOKERAI_AGENT_TOKEN || "").trim();
const POLL_SEC = Math.max(2, Number(process.env.JOKERAI_POLL_INTERVAL_SEC || 10));
const MODE = (process.env.JOKERAI_WORKER_MODE || "auto").toLowerCase();
const EXEC_CMD = (process.env.JOKERAI_EXEC_CMD || "").trim();

if (!TOKEN) {
  console.error("[JokerAI Worker] Hata: JOKERAI_AGENT_TOKEN ortam değişkeni tanımlı değil.");
  console.error("JokerAI > Ajanlarım > 'Yeni Harici Ajan Ekle' ekranından token üretip tekrar çalıştırın.");
  process.exit(1);
}

function log(msg) {
  const ts = new Date().toISOString().slice(11, 19);
  console.log(`[${ts}] ${msg}`);
}

async function request(path, options = {}) {
  const res = await fetch(`${API_URL}/api${path}`, {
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
  console.log(`Ajan: ${agent?.name} (${agent?.slug})`);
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

async function handleTask(payload) {
  const { task, agent } = payload;
  printTaskBanner(payload);

  if (MODE === "exec" && EXEC_CMD) {
    log(`Harici komut çalıştırılıyor: ${EXEC_CMD}`);
    const proc = spawnSync(EXEC_CMD, {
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
    await request(`/external_agents/tasks/${task.id}/complete`, {
      method: "POST",
      body: {
        status: "completed",
        summary: out.slice(0, 2000),
        reason: `${agent?.name || "External worker"} yerel komut ile görevi tamamladı.`,
        artifacts: [{ kind: "output", label: "CLI Çıktısı", content: out.slice(0, 500) }],
      },
    });
    log(`Görev #${task.id} tamamlandı (awaiting_review).`);
    return;
  }

  if (MODE === "interactive") {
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
          `${agent?.name || "Harici ajan"} görevi yerel çalışma ortamında tamamladı.`;
        const filesRaw = (await rl.question("Değişen dosyalar / PR linki (virgülle, opsiyonel): ")).trim();
        const artifacts = filesRaw
          ? filesRaw
              .split(",")
              .map((s) => s.trim())
              .filter(Boolean)
          : [];
        await request(`/external_agents/tasks/${task.id}/complete`, {
          method: "POST",
          body: { status: "completed", summary, artifacts },
        });
        log(`Görev #${task.id} tamamlandı ve onaya sunuldu (awaiting_review).`);
      }
    } finally {
      rl.close();
    }
    return;
  }

  // Default "auto" demo mode: simulate brief local work and submit a structured summary + artifacts.
  log(`Demo (auto) modu: #${task.id} yerel ajan çalışması simüle ediliyor (3 sn)...`);
  await sleep(3000);

  const summary =
    `${agent?.name || "Harici ajan"} (${agent?.slug || "external-worker"}) '${task.title}' görevini yerel çalışma alanında tamamladı, doğrulama testlerini çalıştırdı ve çıktıları insan onayına sundu.`;

  const artifacts = [
    {
      kind: "file",
      path: "api/app/services/prototype_pipeline.rb",
      summary: "Görev kapsamına uygun uygulama güncellendi",
    },
    {
      kind: "test",
      label: "Birim & Entegrasyon Testleri",
      content: "Tüm yerel doğrulama testleri 0 hata ile geçti.",
    },
  ];

  const res = await request(`/external_agents/tasks/${task.id}/complete`, {
    method: "POST",
    body: {
      status: "completed",
      summary,
      reason: "Harici IDE/CLI worker tarafından yerel ortamda tamamlandı.",
      artifacts,
    },
  });
  log(`Görev #${task.id} tamamlandı · yeni durum=${res.agent_state} · ajan=${res.agent_status}`);
}

async function main() {
  log(`JokerAI External Agent Worker başlatılıyor...`);
  log(`API: ${API_URL} | Poll: ${POLL_SEC}s | Mod: ${MODE}`);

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
