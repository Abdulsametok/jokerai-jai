"use client";

import { useEffect, useRef, useState } from "react";
import {
  Activity as ActivityIcon,
  Bot,
  Clock,
  GitBranch,
  KanbanSquare,
  List,
  RefreshCw,
  Sparkles,
  Wand2,
  Webhook,
  X,
} from "lucide-react";
import Link from "next/link";
import { api } from "@/lib/api";
import { useApi } from "@/lib/hooks";
import type { ProjectDetail, ProjectLiveEvent } from "@/lib/types";
import { ACTIVITY_LABEL, formatDate } from "@/lib/format";
import { Avatar, Button, ProgressBar, Spinner, cx } from "../ui";
import { ListView } from "./list-view";
import { BoardView } from "./board-view";
import { TaskDrawer } from "../task/task-drawer";
import { MembersButton } from "./members-button";
import { WebhooksDialog } from "./webhooks-dialog";
import { BreakdownDialog } from "./breakdown-dialog";
import { GithubDialog } from "./github-dialog";

type LiveToast = {
  id: string;
  title: string;
  subtitle?: string;
  taskId?: number | null;
  tone?: "default" | "agent" | "alert";
};

export function ProjectScreen({ id }: { id: number }) {
  const key = `/projects/${id}`;
  const { data, error, mutate } = useApi<{ project: ProjectDetail }>(key, {
    refreshInterval: 0,
  });
  const [view, setView] = useState<"list" | "board">("list");
  const [openTaskId, setOpenTaskId] = useState<number | null>(null);
  const [showWebhooks, setShowWebhooks] = useState(false);
  const [showBreakdown, setShowBreakdown] = useState(false);
  const [showGithub, setShowGithub] = useState(false);

  // Live lightweight event polling state (Render free-plan safe)
  const [liveEnabled, setLiveEnabled] = useState(true);
  const [syncing, setSyncing] = useState(false);
  const [toasts, setToasts] = useState<LiveToast[]>([]);
  const versionRef = useRef<string | null>(null);
  const sinceIdRef = useRef<number>(0);

  function pushToast(toast: Omit<LiveToast, "id">) {
    const tid = `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
    setToasts((prev) => [...prev.slice(-2), { ...toast, id: tid }]);
    setTimeout(() => {
      setToasts((prev) => prev.filter((t) => t.id !== tid));
    }, 6000);
  }

  useEffect(() => {
    if (typeof window === "undefined") return;
    const url = new URL(window.location.href);
    if (url.searchParams.get("github_sync") !== "1") return;

    url.searchParams.delete("github_sync");
    window.history.replaceState({}, "", url.toString());

    void (async () => {
      try {
        const res = await fetch("/api/github/sync-token", { method: "POST" });
        const payload = (await res.json().catch(() => null)) as {
          connected?: boolean;
          username?: string;
          needs_browser_forward?: boolean;
          access_token?: string;
          error?: string;
        } | null;

        if (res.ok && payload?.needs_browser_forward && payload.access_token) {
          const connected = await api<{ connected: boolean; username: string }>("/github/connect", {
            method: "POST",
            body: { access_token: payload.access_token },
          });
          setShowGithub(true);
          pushToast({
            title: `GitHub bağlandı (@${connected.username ?? "github"})`,
            subtitle: "Şimdi bir repo seçebilir veya yeni repo oluşturabilirsiniz.",
            tone: "agent",
          });
        } else if (res.ok && payload?.connected) {
          setShowGithub(true);
          pushToast({
            title: `GitHub bağlandı (@${payload?.username ?? "github"})`,
            subtitle: "Şimdi bir repo seçebilir veya yeni repo oluşturabilirsiniz.",
            tone: "agent",
          });
        } else {
          setShowGithub(true);
          pushToast({
            title: "GitHub token senkronizasyonu tamamlanamadı",
            subtitle: payload?.error ?? "Lütfen tekrar deneyin",
            tone: "alert",
          });
        }
      } catch (e) {
        setShowGithub(true);
        pushToast({
          title: "GitHub bağlantısı tamamlanamadı",
          subtitle: e instanceof Error ? e.message : "Lütfen tekrar deneyin",
          tone: "alert",
        });
      }
    })();
  }, []);

  useEffect(() => {
    if (!liveEnabled) return;
    let cancelled = false;
    let timer: ReturnType<typeof setTimeout> | null = null;

    async function poll() {
      if (cancelled) return;
      if (typeof document !== "undefined" && document.hidden) {
        timer = setTimeout(poll, 4000);
        return;
      }

      try {
        const res = await api<{
          version: string;
          latest_activity_id: number;
          agent_active: boolean;
          events: ProjectLiveEvent[];
        }>(`/projects/${id}/events?since_id=${sinceIdRef.current}`);

        if (cancelled) return;

        const initialized = versionRef.current !== null;
        if (initialized && res.version !== versionRef.current) {
          void mutate();
        }
        versionRef.current = res.version;

        if (res.latest_activity_id > sinceIdRef.current) {
          if (initialized && res.events.length > 0) {
            const latest = res.events[res.events.length - 1];
            const actionText = ACTIVITY_LABEL[latest.action] ?? latest.action;
            const tone =
              latest.action === "agent_blocked" || latest.action === "agent_handoff"
                ? "alert"
                : latest.by_agent
                  ? "agent"
                  : "default";
            pushToast({
              title: `${latest.actor_name} ${actionText}`,
              subtitle: latest.task_title ?? undefined,
              taskId: latest.task_id,
              tone,
            });
          }
          sinceIdRef.current = res.latest_activity_id;
        }

        const nextMs = res.agent_active ? 2200 : 4500;
        timer = setTimeout(poll, nextMs);
      } catch {
        if (!cancelled) timer = setTimeout(poll, 8000);
      }
    }

    void poll();
    const onVisible = () => {
      if (!document.hidden && !cancelled) {
        if (timer) clearTimeout(timer);
        void poll();
      }
    };
    document.addEventListener("visibilitychange", onVisible);

    return () => {
      cancelled = true;
      if (timer) clearTimeout(timer);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [id, liveEnabled, mutate]);

  if (error) return <div className="p-8 text-sm text-red-600">{error.message}</div>;
  if (!data) {
    return (
      <div className="p-8">
        <Spinner label="Proje yükleniyor..." />
      </div>
    );
  }

  const project = data.project;
  const isManager = project.role === "owner" || project.role === "admin";
  const workload = project.workload_summary;

  const refresh = async () => {
    setSyncing(true);
    try {
      await mutate();
    } finally {
      setSyncing(false);
    }
  };

  return (
    <div className="flex h-screen flex-col">
      <header className="border-b border-zinc-200 bg-white px-6 pb-0 pt-4">
        <div className="flex flex-wrap items-start justify-between gap-4">
          <div className="min-w-0 flex-1 basis-72">
            <div className="flex flex-wrap items-center gap-2">
              <span className="h-3.5 w-3.5 shrink-0 rounded" style={{ backgroundColor: project.color }} />
              <h1 className="truncate text-xl font-semibold" title={project.name}>
                {project.name}
              </h1>
              <button
                type="button"
                onClick={() => setLiveEnabled((v) => !v)}
                className={cx(
                  "inline-flex items-center gap-1.5 rounded-full border px-2 py-0.5 text-[11px] font-medium transition",
                  liveEnabled
                    ? "border-emerald-200 bg-emerald-50 text-emerald-800"
                    : "border-zinc-200 bg-zinc-100 text-zinc-500",
                )}
                title={liveEnabled ? "Canlı pano senkronizasyonu aktif (durdurmak için tıklayın)" : "Canlı senkronizasyon duraklatıldı"}
              >
                <span
                  className={cx(
                    "h-1.5 w-1.5 rounded-full",
                    liveEnabled ? "bg-emerald-500 animate-pulse" : "bg-zinc-400",
                  )}
                />
                {liveEnabled ? "Canlı" : "Duraklatıldı"}
              </button>
              <button
                type="button"
                onClick={() => void refresh()}
                className="rounded p-1 text-zinc-400 hover:bg-zinc-100 hover:text-zinc-700"
                title="Şimdi yenile"
                aria-label="Şimdi yenile"
              >
                <RefreshCw size={13} className={cx(syncing && "animate-spin")} />
              </button>
            </div>
            {project.goal && (
              <Link
                href={`/goals/${project.goal.id}`}
                className="mt-1 flex max-w-full items-center gap-1 text-xs text-lime-700 hover:underline"
                title={project.goal.title}
              >
                <Sparkles size={12} className="shrink-0" />
                <span className="truncate">Hedeften kuruldu: {project.goal.title}</span>
              </Link>
            )}
            {project.description && (
              <p className="mt-1 line-clamp-2 max-w-3xl text-sm text-zinc-500" title={project.description}>
                {project.description}
              </p>
            )}
          </div>
          <div className="flex flex-wrap items-center gap-2.5">
            {isManager && (
              <Button
                size="sm"
                variant={project.github_repo_full_name ? "secondary" : "primary"}
                onClick={() => setShowGithub(true)}
              >
                <GitBranch size={14} className={cx(project.github_repo_full_name && "text-emerald-600")} />
                {project.github_repo_full_name ? (
                  <span className="max-w-36 truncate">{project.github_repo_full_name}</span>
                ) : (
                  "GitHub Bağla"
                )}
              </Button>
            )}
            <Button size="sm" variant="agent" onClick={() => setShowBreakdown(true)}>
              <Wand2 size={14} /> Metinden Görev Parçala
            </Button>
            {isManager && (
              <Button size="sm" variant="secondary" onClick={() => setShowWebhooks(true)}>
                <Webhook size={14} /> Slack / Webhook
                {!!project.webhook_count && (
                  <span className="rounded-full bg-emerald-100 px-1.5 text-[10px] font-semibold text-emerald-800">
                    {project.webhook_count}
                  </span>
                )}
              </Button>
            )}
            <div className="hidden w-36 sm:block">
              <div className="mb-1 flex justify-between text-xs text-zinc-500">
                <span>İlerleme</span>
                <span>
                  {project.progress.done}/{project.progress.total} · %{project.progress.percent}
                </span>
              </div>
              <ProgressBar percent={project.progress.percent} />
            </div>
            {project.due_on && <div className="text-xs text-zinc-500">Bitiş: {formatDate(project.due_on)}</div>}
            <div className="flex -space-x-1.5">
              {project.members.slice(0, 5).map((m) => (
                <span key={m.id} className="rounded-full ring-2 ring-white">
                  <Avatar user={m} size={26} />
                </span>
              ))}
            </div>
            <MembersButton project={project} onChange={() => void refresh()} />
          </div>
        </div>

        <div className="mt-3 flex flex-wrap items-center justify-between gap-2">
          <div className="flex gap-1">
            {(
              [
                ["list", "Liste", List],
                ["board", "Pano", KanbanSquare],
              ] as const
            ).map(([value, label, Icon]) => (
              <button
                key={value}
                onClick={() => setView(value)}
                className={cx(
                  "flex items-center gap-1.5 border-b-2 px-3 pb-2 text-sm",
                  view === value
                    ? "border-lime-500 font-medium text-zinc-900"
                    : "border-transparent text-zinc-500 hover:text-zinc-800",
                )}
              >
                <Icon size={15} /> {label}
              </button>
            ))}
          </div>

          {workload && (
            <Link
              href="/analytics"
              className="mb-1.5 flex flex-wrap items-center gap-3 rounded-lg bg-zinc-50 px-2.5 py-1 text-[11px] text-zinc-600 hover:bg-zinc-100"
              title="Detaylı Ekip İş Yükü & AI Tasarruf Analitiğini aç"
            >
              <span className="inline-flex items-center gap-1">
                <ActivityIcon size={12} className="text-zinc-400" />
                <strong>{workload.open_count}</strong> açık
                {workload.overdue_count > 0 && (
                  <span className="text-red-600">({workload.overdue_count} gecikmiş)</span>
                )}
              </span>
              <span className="inline-flex items-center gap-1">
                <Bot size={12} className="text-lime-700" />
                <strong>{workload.agent_count}</strong> ajan · <strong>{workload.human_count}</strong> insan
              </span>
              {workload.estimated_open_hours > 0 && (
                <span className="inline-flex items-center gap-1">
                  <Clock size={12} className="text-zinc-400" />
                  <strong>{workload.estimated_open_hours}s</strong> efor
                </span>
              )}
            </Link>
          )}
        </div>
      </header>

      <div className="min-h-0 flex-1 overflow-auto">
        {view === "list" ? (
          <ListView project={project} onOpen={setOpenTaskId} onChange={() => void refresh()} />
        ) : (
          <BoardView
            project={project}
            onOpen={setOpenTaskId}
            onProject={(p) => mutate({ project: p }, false)}
            onChange={() => void refresh()}
          />
        )}
      </div>

      {openTaskId && (
        <TaskDrawer
          taskId={openTaskId}
          members={project.members}
          sections={project.sections}
          onClose={() => setOpenTaskId(null)}
          onOpen={setOpenTaskId}
          onChange={() => void refresh()}
        />
      )}

      {showWebhooks && (
        <WebhooksDialog
          project={project}
          onClose={() => setShowWebhooks(false)}
          onChange={() => void refresh()}
        />
      )}

      {showGithub && (
        <GithubDialog
          project={project}
          onClose={() => setShowGithub(false)}
          onUpdated={(updated) => {
            void mutate({ project: updated }, false);
          }}
        />
      )}

      {showBreakdown && (
        <BreakdownDialog
          project={project}
          onClose={() => setShowBreakdown(false)}
          onApplied={(updated, meta) => {
            void mutate({ project: updated }, false);
            pushToast({
              title: `${meta.created_count} görev kartı oluşturuldu`,
              subtitle:
                meta.started_agents > 0
                  ? `${meta.started_agents} ajan görevi arka planda başlatıldı`
                  : "Panoda Yapılacak sütununa eklendi",
              tone: "agent",
            });
          }}
        />
      )}

      {toasts.length > 0 && (
        <div className="fixed bottom-4 right-4 z-50 flex w-80 flex-col gap-2">
          {toasts.map((t) => (
            <div
              key={t.id}
              onClick={() => t.taskId && setOpenTaskId(t.taskId)}
              className={cx(
                "flex items-start gap-2.5 rounded-xl border px-3.5 py-2.5 text-xs shadow-lg backdrop-blur",
                Boolean(t.taskId) && "cursor-pointer",
                t.tone === "alert"
                  ? "border-red-200 bg-red-50/95 text-red-900"
                  : t.tone === "agent"
                    ? "border-zinc-800 bg-zinc-900/95 text-white"
                    : "border-zinc-200 bg-white/95 text-zinc-800",
              )}
            >
              <Bot
                size={15}
                className={cx(
                  "mt-0.5 shrink-0",
                  t.tone === "alert" ? "text-red-600" : t.tone === "agent" ? "text-lime-400" : "text-zinc-500",
                )}
              />
              <div className="min-w-0 flex-1">
                <div className="font-medium leading-snug">{t.title}</div>
                {t.subtitle && (
                  <div className={cx("mt-0.5 truncate text-[11px]", t.tone === "agent" ? "text-zinc-300" : "text-zinc-500")}>
                    {t.subtitle}
                  </div>
                )}
              </div>
              <button
                type="button"
                onClick={(e) => {
                  e.stopPropagation();
                  setToasts((prev) => prev.filter((x) => x.id !== t.id));
                }}
                className="rounded p-0.5 opacity-60 hover:opacity-100"
                aria-label="Kapat"
              >
                <X size={13} />
              </button>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
