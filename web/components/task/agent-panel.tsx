"use client";

import { useState } from "react";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import {
  Bot,
  Check,
  Clock,
  Cpu,
  Hand,
  Coins,
  RotateCcw,
  ShieldAlert,
  Sparkles,
} from "lucide-react";
import { api } from "@/lib/api";
import type { AgentRunSummary, Artifact, ExecutionMode, TaskDetail } from "@/lib/types";
import {
  AGENT_COST_TIER_META,
  AGENT_KIND_LABEL,
  AGENT_PROVIDER_LABEL,
  EXECUTION_MODE_META,
  formatDateTime,
} from "@/lib/format";
import { Button, Spinner, cx } from "../ui";

export function ArtifactContent({ content }: { content: string }) {
  return (
    <div className="prose-artifact text-sm text-zinc-800">
      <ReactMarkdown remarkPlugins={[remarkGfm]}>{content}</ReactMarkdown>
    </div>
  );
}

export function AgentPanel({ task, onChange }: { task: TaskDetail; onChange: () => void }) {
  const [feedback, setFeedback] = useState("");
  const [rejecting, setRejecting] = useState(false);
  const [busy, setBusy] = useState(false);
  const [showHistory, setShowHistory] = useState(false);

  if (
    !task.agent_executable &&
    task.artifacts.length === 0 &&
    !task.latest_agent_run &&
    task.agent_state !== "blocked" &&
    task.agent_state !== "needs_human"
  ) {
    return null;
  }

  const latest = task.artifacts[task.artifacts.length - 1] as Artifact | undefined;
  const history = task.artifacts.slice(0, -1).reverse();
  const working = task.agent_state === "queued" || task.agent_state === "working";
  const blocked = task.agent_state === "blocked";
  const needsHuman = task.agent_state === "needs_human";

  async function call(path: string, body?: unknown) {
    setBusy(true);
    try {
      await api(path, { method: "POST", body });
      setFeedback("");
      setRejecting(false);
      onChange();
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="overflow-hidden rounded-xl border border-zinc-900/10 bg-zinc-50">
      <div className="flex items-center gap-2 bg-zinc-900 px-4 py-2.5 text-sm text-white">
        <Bot size={16} className="text-lime-400" />
        <span className="font-medium">JokerAI yürütme</span>
        {task.agent_kind && (
          <span className="rounded bg-white/10 px-1.5 text-[11px] text-zinc-300">
            {AGENT_KIND_LABEL[task.agent_kind]}
          </span>
        )}
        {task.assigned_agent && (
          <span className="rounded bg-lime-400/15 px-1.5 py-0.5 text-[11px] text-lime-300">
            Atanan: {task.assigned_agent.name}
          </span>
        )}
        <span className="flex-1" />
        {latest && <span className="text-[11px] text-zinc-400">v{latest.version}</span>}
      </div>

      <div className="space-y-3 p-4">
        {working && <Spinner label="JokerAI bu görevi yürütüyor, çıktı birazdan onayına gelecek..." />}

        {!working && task.latest_agent_run && (
          <DecisionTransparencyCard run={task.latest_agent_run} />
        )}

        {!working && blocked && (
          <div className="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-red-200 bg-red-50 px-3 py-2.5 text-xs text-red-800">
            <div className="flex items-center gap-2">
              <ShieldAlert size={15} className="shrink-0 text-red-600" />
              <span>Şüpheli yönerge temizlendikten sonra görevi yeniden çalıştırabilirsiniz.</span>
            </div>
            {task.agent_executable && (
              <Button size="sm" variant="secondary" disabled={busy} onClick={() => call(`/tasks/${task.id}/agent_run`)}>
                <RotateCcw size={14} /> Tekrar dene
              </Button>
            )}
          </div>
        )}

        {!working && needsHuman && (
          <div className="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-amber-200 bg-amber-50 px-3 py-2.5 text-xs text-amber-900">
            <div className="flex items-center gap-2">
              <Hand size={15} className="shrink-0 text-amber-700" />
              <span>Eksik bilgiyi açıklamaya veya yorumlara ekleyip ajanı tekrar çalıştırabilirsiniz.</span>
            </div>
            {task.agent_executable && (
              <Button size="sm" variant="secondary" disabled={busy} onClick={() => call(`/tasks/${task.id}/agent_run`)}>
                <RotateCcw size={14} /> Bilgileri ekledim, tekrar dene
              </Button>
            )}
          </div>
        )}

        {!working && !latest && !blocked && !needsHuman && task.agent_state !== "failed" && (
          <div className="flex items-center justify-between gap-3">
            <p className="text-sm text-zinc-600">Bu görevi ajan yürütebilir. Çıktı hazır olunca onayına sunulur.</p>
            <Button variant="agent" size="sm" disabled={busy} onClick={() => call(`/tasks/${task.id}/agent_run`)}>
              <Sparkles size={14} /> Ajana yaptır
            </Button>
          </div>
        )}

        {task.agent_state === "failed" && (
          <div className="flex items-center justify-between gap-3 text-sm text-red-700">
            Ajan bu görevi tamamlayamadı.
            <Button size="sm" variant="secondary" disabled={busy} onClick={() => call(`/tasks/${task.id}/agent_run`)}>
              <RotateCcw size={14} /> Tekrar dene
            </Button>
          </div>
        )}

        {latest && !working && (
          <div
            className={cx(
              "rounded-lg border bg-white",
              latest.status === "pending_review" ? "border-amber-300" : "border-zinc-200",
            )}
          >
            <div className="flex items-center justify-between border-b border-zinc-100 px-3 py-2">
              <div className="text-sm font-medium">{latest.title}</div>
              <StatusPill artifact={latest} />
            </div>
            <div className="max-h-96 overflow-y-auto px-3 py-2">
              <ArtifactContent content={latest.content} />
            </div>

            {latest.status === "pending_review" && task.can_review && (
              <div className="space-y-2 border-t border-zinc-100 p-3">
                {rejecting ? (
                  <>
                    <textarea
                      autoFocus
                      className="textarea"
                      rows={2}
                      placeholder="Neyi değiştirsin? Ajan bu geri bildirimle yeni sürüm üretecek."
                      value={feedback}
                      onChange={(e) => setFeedback(e.target.value)}
                    />
                    <div className="flex justify-end gap-2">
                      <Button size="sm" variant="ghost" onClick={() => setRejecting(false)}>
                        Vazgeç
                      </Button>
                      <Button
                        size="sm"
                        variant="danger"
                        disabled={busy || !feedback.trim()}
                        onClick={() => call(`/artifacts/${latest.id}/reject`, { feedback })}
                      >
                        Reddet ve yeniden üret
                      </Button>
                    </div>
                  </>
                ) : (
                  <div className="flex justify-end gap-2">
                    <Button size="sm" variant="secondary" onClick={() => setRejecting(true)}>
                      Geri bildirimle reddet
                    </Button>
                    <Button size="sm" variant="agent" disabled={busy} onClick={() => call(`/artifacts/${latest.id}/approve`)}>
                      <Check size={14} /> Onayla ve tamamla
                    </Button>
                  </div>
                )}
              </div>
            )}
            {latest.status === "pending_review" && !task.can_review && (
              <p className="border-t border-zinc-100 px-3 py-2 text-xs text-zinc-500">
                Proje yöneticisinin onayı bekleniyor.
              </p>
            )}
          </div>
        )}

        {history.length > 0 && (
          <div>
            <button onClick={() => setShowHistory(!showHistory)} className="text-xs text-zinc-500 hover:underline">
              {showHistory ? "Önceki sürümleri gizle" : `Önceki sürümler (${history.length})`}
            </button>
            {showHistory && (
              <ul className="mt-2 space-y-2">
                {history.map((a) => (
                  <li key={a.id} className="rounded-lg border border-zinc-200 bg-white p-2 text-xs">
                    <div className="flex justify-between">
                      <span className="font-medium">
                        v{a.version} · {a.title}
                      </span>
                      <StatusPill artifact={a} />
                    </div>
                    {a.feedback && <p className="mt-1 text-red-700">Geri bildirim: {a.feedback}</p>}
                  </li>
                ))}
              </ul>
            )}
          </div>
        )}
      </div>
    </section>
  );
}

function DecisionTransparencyCard({ run }: { run: AgentRunSummary }) {
  const mode = run.execution_mode as ExecutionMode | null;
  const meta = mode ? EXECUTION_MODE_META[mode] : null;
  const totalTokens = run.tokens_in + run.tokens_out;
  const latency = run.latency_ms ?? run.duration_ms;
  const formattedCost = run.cost_usd === 0 ? "$0.00" : `$${run.cost_usd.toFixed(run.cost_usd < 0.01 ? 5 : 4)}`;
  const agent = run.agent;
  const costTierMeta = agent
    ? AGENT_COST_TIER_META[agent.cost_tier]
    : mode === "repeatable" || mode === "blocked_injection"
      ? AGENT_COST_TIER_META.free
      : mode === "light_generative"
        ? AGENT_COST_TIER_META.free
        : mode === "deep_generative"
          ? AGENT_COST_TIER_META.high
          : null;

  return (
    <div className={cx("rounded-lg border p-3 text-xs", meta ? meta.boxClass : "border-zinc-200 bg-white")}>
      <div className="flex flex-wrap items-center justify-between gap-2">
        <span className="text-[11px] font-semibold uppercase tracking-wide text-zinc-500">
          Ajan Karar &amp; Şeffaflık Kartı
        </span>
        <div className="flex flex-wrap items-center gap-1.5">
          {costTierMeta && (
            <span className={cx("rounded-full border px-2 py-0.5 text-[10px] font-semibold", costTierMeta.badgeClass)}>
              {costTierMeta.label}
            </span>
          )}
          {meta ? (
            <span className={cx("rounded-full border px-2 py-0.5 text-[11px] font-semibold", meta.badgeClass)}>
              {meta.label}
            </span>
          ) : (
            <span className="rounded-full border border-zinc-200 bg-zinc-100 px-2 py-0.5 text-[11px] font-medium text-zinc-700">
              {run.kind}
            </span>
          )}
        </div>
      </div>

      {agent && (
        <div className="mt-2 rounded-md border border-black/5 bg-white/90 px-2.5 py-2">
          <div className="flex flex-wrap items-center gap-2">
            <span className="inline-flex items-center gap-1 font-semibold text-zinc-900">
              <Bot size={13} className="text-lime-600" />
              {agent.name}
            </span>
            <span className="rounded bg-zinc-100 px-1.5 py-0.5 text-[10px] font-medium text-zinc-600">
              {AGENT_PROVIDER_LABEL[agent.provider] ?? agent.provider}
            </span>
            {agent.specialties.length > 0 && (
              <div className="flex flex-wrap items-center gap-1">
                {agent.specialties.map((spec) => (
                  <span
                    key={spec}
                    className="rounded border border-lime-200 bg-lime-50 px-1.5 py-0.5 text-[10px] font-medium text-lime-900"
                  >
                    #{spec}
                  </span>
                ))}
              </div>
            )}
          </div>
          {agent.role_summary && (
            <p className="mt-1 text-[11px] leading-snug text-zinc-500">
              <span className="font-medium text-zinc-600">Rol / Persona:</span> {agent.role_summary}
            </p>
          )}
        </div>
      )}

      {run.decision_reason && (
        <div className="mt-2 rounded-md border border-black/5 bg-white/85 px-2.5 py-2 text-xs leading-relaxed text-zinc-700">
          <span className="mr-1 font-medium text-zinc-500">Seçim gerekçesi:</span>
          {run.decision_reason}
        </div>
      )}

      <div className="mt-2.5 flex flex-wrap items-center gap-x-4 gap-y-1 text-[11px] text-zinc-600">
        <span className="inline-flex items-center gap-1" title="Gecikme süresi">
          <Clock size={12} className="text-zinc-400" />
          <strong className="font-medium text-zinc-800">{latency.toLocaleString("tr-TR")} ms</strong>
        </span>
        <span className="inline-flex items-center gap-1" title="Kullanılan model / motor">
          <Cpu size={12} className="text-zinc-400" />
          <code className="rounded bg-black/5 px-1 py-0.5 text-[10px] text-zinc-800">{run.model}</code>
        </span>
        <span className="inline-flex items-center gap-1" title="Token kullanımı ve maliyet">
          <Coins size={12} className="text-zinc-400" />
          <strong className="font-medium text-zinc-800">{totalTokens.toLocaleString("tr-TR")} token</strong>
          <span className="text-zinc-400">·</span>
          <strong className="font-medium text-zinc-800">{formattedCost}</strong>
        </span>
      </div>
    </div>
  );
}

function StatusPill({ artifact }: { artifact: Artifact }) {
  const map = {
    pending_review: ["Onayını bekliyor", "bg-amber-100 text-amber-800"],
    approved: ["Onaylandı", "bg-lime-100 text-lime-800"],
    rejected: ["Reddedildi", "bg-red-100 text-red-700"],
    superseded: ["Eski sürüm", "bg-zinc-100 text-zinc-500"],
  } as const;
  const [label, style] = map[artifact.status];
  return (
    <span className={`rounded px-1.5 py-0.5 text-[11px] font-medium ${style}`} title={formatDateTime(artifact.created_at)}>
      {label}
    </span>
  );
}
