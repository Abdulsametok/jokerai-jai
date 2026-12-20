"use client";

import { useState } from "react";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import {
  ArrowRight,
  Bot,
  Check,
  Clock,
  Cpu,
  ExternalLink,
  FileCode2,
  GitBranch,
  GitPullRequest,
  Hand,
  Coins,
  Laptop,
  RotateCcw,
  Send,
  ShieldAlert,
  Sparkles,
} from "lucide-react";
import { api, ApiError } from "@/lib/api";
import { useApi } from "@/lib/hooks";
import type { AgentRunSummary, Artifact, ExecutionMode, RegisteredAgent, Task, TaskDetail } from "@/lib/types";
import {
  AGENT_COST_TIER_META,
  AGENT_KIND_LABEL,
  AGENT_PROVIDER_LABEL,
  EXECUTION_MODE_META,
  EXTERNAL_EXECUTION_STATUS_META,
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

export function AgentPanel({
  task,
  onChange,
  onOpenTask,
}: {
  task: TaskDetail;
  onChange: () => void;
  onOpenTask?: (id: number) => void;
}) {
  const [feedback, setFeedback] = useState("");
  const [rejecting, setRejecting] = useState(false);
  const [busy, setBusy] = useState(false);
  const [actionError, setActionError] = useState<string | null>(null);
  const [dispatchedNotice, setDispatchedNotice] = useState<{
    taskId: number;
    taskTitle: string;
    agentName: string;
  } | null>(null);
  const [selectedExternalId, setSelectedExternalId] = useState<string>("");
  const [showHistory, setShowHistory] = useState(false);

  const { data: externalAgentsData } = useApi<{ agents: RegisteredAgent[] }>("/agents?agent_type=external_worker");
  const externalAgents = (externalAgentsData?.agents ?? []).filter((a) => a.status !== "disabled");

  if (
    !task.agent_executable &&
    !task.assigned_agent &&
    task.artifacts.length === 0 &&
    !task.latest_agent_run &&
    task.agent_state !== "blocked" &&
    task.agent_state !== "needs_human"
  ) {
    return null;
  }

  const latest = task.artifacts[task.artifacts.length - 1] as Artifact | undefined;
  const history = task.artifacts.slice(0, -1).reverse();
  const extStatus = task.external_execution_status ?? "unassigned";
  const isExternalFlow =
    task.assigned_agent?.agent_type === "external_worker" || extStatus !== "unassigned";
  const working =
    task.agent_state === "queued" ||
    task.agent_state === "working" ||
    extStatus === "queued_for_agent" ||
    extStatus === "in_progress_by_agent";
  const blocked = task.agent_state === "blocked";
  const needsHuman = task.agent_state === "needs_human";

  async function call(path: string, body?: unknown) {
    setBusy(true);
    setActionError(null);
    try {
      await api(path, { method: "POST", body });
      setFeedback("");
      setRejecting(false);
      onChange();
    } catch (e) {
      setActionError(e instanceof ApiError ? e.message : "İşlem başlatılamadı.");
    } finally {
      setBusy(false);
    }
  }

  async function approveAndDispatch(artifactId: number, mode: "github_actions" | "external_worker" = "external_worker") {
    setBusy(true);
    setActionError(null);
    try {
      const targetId = selectedExternalId ? Number(selectedExternalId) : externalAgents[0]?.id;
      const body =
        mode === "github_actions"
          ? { dispatch_mode: "github_actions" }
          : { dispatch_mode: "external_worker", ...(targetId ? { external_agent_id: targetId } : {}) };
      const res = await api<{
        task: TaskDetail;
        dispatched_task: Task;
        external_agent: { name: string };
      }>(`/artifacts/${artifactId}/approve_and_dispatch`, {
        method: "POST",
        body,
      });
      setDispatchedNotice({
        taskId: res.dispatched_task.id,
        taskTitle: res.dispatched_task.title,
        agentName: res.external_agent.name,
      });
      onChange();
    } catch (e) {
      setActionError(e instanceof ApiError ? e.message : "Harici ajana gönderilemedi.");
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
        {actionError && (
          <div className="rounded-lg border border-red-200 bg-red-50 px-3 py-2 text-xs text-red-800">{actionError}</div>
        )}

        {dispatchedNotice && (
          <div className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-emerald-200 bg-emerald-50 px-3 py-2 text-xs text-emerald-900">
            <span>
              Plan/rapor onaylandı ve <strong>{dispatchedNotice.agentName}</strong> kuyruğuna gönderildi (#{dispatchedNotice.taskId}).
            </span>
            {onOpenTask && (
              <button
                type="button"
                onClick={() => onOpenTask(dispatchedNotice.taskId)}
                className="inline-flex items-center gap-1 font-semibold text-emerald-800 underline hover:text-emerald-950"
              >
                Kodlama görevini aç <ArrowRight size={12} />
              </button>
            )}
          </div>
        )}

        {isExternalFlow && extStatus !== "unassigned" && (
          <div className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-indigo-200 bg-indigo-50/70 px-3 py-2 text-xs text-indigo-900">
            <span className="inline-flex items-center gap-1.5 font-medium">
              <Laptop size={14} className="text-indigo-600" />
              Harici Ajan Durumu{task.assigned_agent ? ` (${task.assigned_agent.name})` : ""}:
            </span>
            <span
              className={cx(
                "rounded-full border px-2 py-0.5 text-[11px] font-semibold",
                EXTERNAL_EXECUTION_STATUS_META[extStatus].badgeClass,
              )}
            >
              {EXTERNAL_EXECUTION_STATUS_META[extStatus].label}
            </span>
          </div>
        )}

        {working && (
          <Spinner
            label={
              extStatus === "queued_for_agent"
                ? `${task.assigned_agent?.name ?? "Harici ajan"} kuyrukta — lokal worker'ın görevi çekmesi bekleniyor...`
                : extStatus === "in_progress_by_agent"
                  ? `${task.assigned_agent?.name ?? "Harici ajan"} yerel ortamda bu görev üzerinde çalışıyor...`
                  : "JokerAI bu görevi yürütüyor, çıktı birazdan onayına gelecek..."
            }
          />
        )}

        {!working && task.latest_agent_run && (
          <DecisionTransparencyCard run={task.latest_agent_run} />
        )}

        {(task.github_pr_url || task.github_workflow_run_url) && (
          <div className="flex flex-wrap items-center gap-2 rounded-lg border border-zinc-200 bg-white px-3 py-2 text-xs">
            <GitBranch size={13} className="text-emerald-600" />
            {task.github_branch && (
              <code className="rounded bg-zinc-100 px-1.5 py-0.5 text-[11px] text-zinc-700">{task.github_branch}</code>
            )}
            {task.github_pr_url && (
              <a
                href={task.github_pr_url}
                target="_blank"
                rel="noreferrer"
                className="inline-flex items-center gap-1 rounded-md bg-emerald-50 px-2 py-0.5 font-semibold text-emerald-800 hover:bg-emerald-100"
              >
                <GitPullRequest size={12} /> Pull Request&apos;i Aç <ExternalLink size={11} />
              </a>
            )}
            {task.github_workflow_run_url && (
              <a
                href={task.github_workflow_run_url}
                target="_blank"
                rel="noreferrer"
                className="inline-flex items-center gap-1 text-indigo-700 hover:underline"
              >
                GitHub Actions <ExternalLink size={11} />
              </a>
            )}
          </div>
        )}

        {!working && (task.agent_result_summary || (task.agent_artifacts && task.agent_artifacts.length > 0)) && (
          <div className="space-y-2 rounded-lg border border-indigo-200 bg-white p-3 text-xs">
            <div className="flex items-center gap-1.5 text-[11px] font-semibold uppercase tracking-wide text-indigo-700">
              <FileCode2 size={13} /> Harici Ajan Özeti &amp; Değişiklikler
            </div>
            {task.agent_result_summary && (
              <p className="whitespace-pre-wrap leading-relaxed text-zinc-700">{task.agent_result_summary}</p>
            )}
            {task.agent_artifacts && task.agent_artifacts.length > 0 && (
              <ul className="space-y-1 border-t border-zinc-100 pt-2">
                {task.agent_artifacts.map((item, idx) => (
                  <li key={idx} className="flex flex-wrap items-center gap-2 text-[11px] text-zinc-700">
                    <span className="rounded bg-zinc-100 px-1.5 py-0.5 font-mono text-[10px] uppercase text-zinc-500">
                      {item.kind ?? "artifact"}
                    </span>
                    {item.url ? (
                      <a
                        href={item.url}
                        target="_blank"
                        rel="noreferrer"
                        className="inline-flex items-center gap-1 font-medium text-indigo-700 hover:underline"
                      >
                        {item.label || item.title || item.url}
                        <ExternalLink size={11} />
                      </a>
                    ) : (
                      <code className="rounded bg-zinc-50 px-1.5 py-0.5 text-zinc-800">
                        {item.path || item.label || item.title || item.content}
                      </code>
                    )}
                    {item.summary && <span className="text-zinc-500">— {item.summary}</span>}
                  </li>
                ))}
              </ul>
            )}
          </div>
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
                  <div className="space-y-2">
                    <div className="flex flex-wrap items-center justify-end gap-2">
                      <Button size="sm" variant="secondary" onClick={() => setRejecting(true)}>
                        Geri bildirimle reddet
                      </Button>
                      <Button size="sm" variant="agent" disabled={busy} onClick={() => call(`/artifacts/${latest.id}/approve`)}>
                        <Check size={14} /> Onayla ve tamamla
                      </Button>
                    </div>
                    {!isExternalFlow && task.project.github_repo_full_name && (
                      <div className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-emerald-200 bg-emerald-50/70 px-2.5 py-2 text-xs">
                        <div className="flex items-center gap-1.5 text-emerald-950">
                          <GitBranch size={13} className="shrink-0 text-emerald-600" />
                          <span>
                            Bulut Claude Code (sıfır terminal): <strong>{task.project.github_repo_full_name}</strong>
                          </span>
                        </div>
                        <Button
                          size="sm"
                          variant="primary"
                          disabled={busy}
                          onClick={() => approveAndDispatch(latest.id, "github_actions")}
                        >
                          <GitPullRequest size={13} /> Onayla ve GitHub Claude Code&apos;a Gönder
                        </Button>
                      </div>
                    )}
                    {!isExternalFlow && externalAgents.length > 0 && (
                      <div className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-indigo-200 bg-indigo-50/70 px-2.5 py-2 text-xs">
                        <div className="flex items-center gap-1.5 text-indigo-900">
                          <Laptop size={13} className="shrink-0 text-indigo-600" />
                          <span>Lokal Worker (HITL):</span>
                          {externalAgents.length > 1 ? (
                            <select
                              className="select h-7 text-xs"
                              value={selectedExternalId || String(externalAgents[0].id)}
                              onChange={(e) => setSelectedExternalId(e.target.value)}
                            >
                              {externalAgents.map((a) => (
                                <option key={a.id} value={a.id}>
                                  {a.name} ({a.status === "online" ? "Çevrimiçi" : a.status === "busy" ? "Çalışıyor" : "Çevrimdışı"})
                                </option>
                              ))}
                            </select>
                          ) : (
                            <strong className="font-semibold">{externalAgents[0].name}</strong>
                          )}
                        </div>
                        <Button
                          size="sm"
                          variant="secondary"
                          disabled={busy}
                          onClick={() => approveAndDispatch(latest.id, "external_worker")}
                        >
                          <Send size={13} /> Onayla ve Lokal Claude Code&apos;a Gönder
                        </Button>
                      </div>
                    )}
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
              {agent.agent_type === "external_worker"
                ? `Harici Worker · ${agent.slug}`
                : (agent.provider && AGENT_PROVIDER_LABEL[agent.provider]) || agent.provider}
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
