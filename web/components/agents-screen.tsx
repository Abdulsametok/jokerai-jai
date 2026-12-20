"use client";

import { useState, type FormEvent } from "react";
import {
  Activity,
  AlertCircle,
  Bot,
  Check,
  CheckCircle2,
  Clock,
  Copy,
  Cpu,
  Crown,
  Eye,
  EyeOff,
  KeyRound,
  Laptop,
  Pencil,
  Plus,
  Power,
  PowerOff,
  RefreshCw,
  Shield,
  Sparkles,
  Terminal,
  Trash2,
  X,
} from "lucide-react";
import { API_URL, api, ApiError } from "@/lib/api";
import { useApi } from "@/lib/hooks";
import type {
  AgentCostTier,
  AgentHealthCheckResult,
  AgentProvider,
  AgentType,
  OrchestratorRole,
  RegisteredAgent,
} from "@/lib/types";
import {
  AGENT_COST_TIER_META,
  AGENT_PROVIDER_DEFAULTS,
  AGENT_PROVIDER_LABEL,
  AGENT_STATUS_META,
  ORCHESTRATOR_ROLE_META,
  formatDateTime,
} from "@/lib/format";
import { Button, EmptyState, Spinner, cx } from "./ui";

const PROVIDERS = Object.keys(AGENT_PROVIDER_LABEL) as AgentProvider[];
const COST_TIERS: AgentCostTier[] = ["free", "low", "high"];

type FilterTab = "all" | "online" | "busy" | "offline" | "disabled" | "internal";

export function AgentsScreen() {
  const { data, error, isLoading, mutate } = useApi<{ agents: RegisteredAgent[] }>("/agents", {
    refreshInterval: 10000,
  });
  const agents = data?.agents ?? [];

  const [filter, setFilter] = useState<FilterTab>("all");
  const [modalOpen, setModalOpen] = useState(false);
  const [editing, setEditing] = useState<RegisteredAgent | null>(null);
  const [createdTokenModal, setCreatedTokenModal] = useState<{
    agent: RegisteredAgent;
    token: string;
  } | null>(null);
  const [testingId, setTestingId] = useState<number | null>(null);
  const [promotingId, setPromotingId] = useState<number | null>(null);
  const [busyId, setBusyId] = useState<number | null>(null);
  const [banner, setBanner] = useState<{ tone: "ok" | "error"; text: string } | null>(null);

  const onlineCount = agents.filter((a) => a.status === "online" || a.status === "active").length;
  const busyCount = agents.filter((a) => a.status === "busy").length;
  const offlineCount = agents.filter((a) => a.status === "offline" || a.status === "pending_test").length;
  const externalCount = agents.filter((a) => a.agent_type === "external_worker").length;

  const filtered = agents.filter((a) => {
    if (filter === "all") return true;
    if (filter === "online") return a.status === "online" || a.status === "active";
    if (filter === "busy") return a.status === "busy";
    if (filter === "offline") return a.status === "offline" || a.status === "pending_test" || a.status === "error";
    if (filter === "disabled") return a.status === "disabled" || a.status === "inactive";
    if (filter === "internal") return a.agent_type === "internal_llm";
    return true;
  });

  function openCreate() {
    setEditing(null);
    setModalOpen(true);
  }

  function openEdit(agent: RegisteredAgent) {
    setEditing(agent);
    setModalOpen(true);
  }

  async function handleTest(agent: RegisteredAgent) {
    setTestingId(agent.id);
    setBanner(null);
    try {
      const res = await api<AgentHealthCheckResult>(`/agents/${agent.id}/test`, { method: "POST" });
      await mutate();
      if (res.ok) {
        setBanner({
          tone: "ok",
          text: `'${agent.name}' bağlantı testi başarılı (${res.latency_ms} ms).`,
        });
      } else {
        setBanner({
          tone: "error",
          text: `'${agent.name}' bağlantı testi başarısız: ${res.error ?? "Bilinmeyen hata"}`,
        });
      }
    } catch (e) {
      setBanner({
        tone: "error",
        text: e instanceof ApiError ? e.message : "Bağlantı testi sırasında beklenmeyen bir hata oluştu.",
      });
    } finally {
      setTestingId(null);
    }
  }

  async function handlePromotePrimary(agent: RegisteredAgent) {
    setPromotingId(agent.id);
    setBanner(null);
    try {
      const res = await api<{ agent: RegisteredAgent; agents: RegisteredAgent[] }>(
        `/agents/${agent.id}/promote_primary`,
        { method: "POST" },
      );
      await mutate({ agents: res.agents }, false);
      setBanner({
        tone: "ok",
        text: `'${agent.name}' artık Ana Orchestrator (öncelik #1). Önceki birincil ajan Yardımcı rolüne alındı.`,
      });
    } catch (e) {
      setBanner({
        tone: "error",
        text: e instanceof ApiError ? e.message : "Ana Orchestrator yapılamadı.",
      });
    } finally {
      setPromotingId(null);
    }
  }

  async function handleToggleDisable(agent: RegisteredAgent) {
    setBusyId(agent.id);
    setBanner(null);
    const nextStatus =
      agent.agent_type === "external_worker"
        ? agent.status === "disabled"
          ? "offline"
          : "disabled"
        : agent.status === "inactive"
          ? "active"
          : "inactive";

    try {
      await api(`/agents/${agent.id}`, { method: "PATCH", body: { agent: { status: nextStatus } } });
      await mutate();
      setBanner({
        tone: "ok",
        text:
          nextStatus === "disabled" || nextStatus === "inactive"
            ? `'${agent.name}' pasife alındı.`
            : `'${agent.name}' aktifleştirildi.`,
      });
    } catch (e) {
      setBanner({ tone: "error", text: e instanceof ApiError ? e.message : "Güncelleme başarısız." });
    } finally {
      setBusyId(null);
    }
  }

  async function handleDelete(agent: RegisteredAgent) {
    if (!confirm(`'${agent.name}' ajanını silmek istediğinize emin misiniz?`)) return;
    setBusyId(agent.id);
    setBanner(null);
    try {
      await api(`/agents/${agent.id}`, { method: "DELETE" });
      await mutate();
      setBanner({ tone: "ok", text: `'${agent.name}' silindi.` });
    } catch (e) {
      setBanner({ tone: "error", text: e instanceof ApiError ? e.message : "Silme işlemi başarısız." });
    } finally {
      setBusyId(null);
    }
  }

  return (
    <div className="mx-auto max-w-6xl space-y-6 p-6">
      <header className="flex flex-wrap items-start justify-between gap-4">
        <div>
          <div className="flex items-center gap-2">
            <span className="flex h-8 w-8 items-center justify-center rounded-lg bg-zinc-900 text-lime-400">
              <Bot size={18} />
            </span>
            <h1 className="text-2xl font-semibold tracking-tight text-zinc-900">Ajanlarım</h1>
          </div>
          <p className="mt-1 text-sm text-zinc-500">
            Cursor, Claude Code (VS Code) ve Antigravity gibi harici kodlama ajanlarını Bearer token ile bağlayın, rollerini tanımlayın ve canlı görev akışını takip edin.
          </p>
        </div>
        <Button variant="agent" onClick={openCreate}>
          <Plus size={16} /> Yeni Harici Ajan Ekle
        </Button>
      </header>

      <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
        <MetricCard label="Kayıtlı Ajan" value={agents.length} hint={`${externalCount} harici IDE/CLI worker`} />
        <MetricCard label="Çevrimiçi / Aktif" value={onlineCount} hint="Son 2 dk içinde heartbeat" accent="emerald" />
        <MetricCard label="Şu An Çalışıyor" value={busyCount} hint="Aktif görev yürütüyor" accent="blue" />
        <MetricCard label="Çevrimdışı / Bekleyen" value={offlineCount} hint="Heartbeat bekleniyor" accent={offlineCount > 0 ? "amber" : undefined} />
      </div>

      <UniversalWorkerGuide />

      {banner && (
        <div
          className={cx(
            "flex items-center justify-between gap-3 rounded-xl border px-4 py-3 text-sm",
            banner.tone === "ok"
              ? "border-emerald-200 bg-emerald-50 text-emerald-900"
              : "border-red-200 bg-red-50 text-red-800",
          )}
        >
          <div className="flex items-center gap-2">
            {banner.tone === "ok" ? (
              <CheckCircle2 size={16} className="shrink-0 text-emerald-600" />
            ) : (
              <AlertCircle size={16} className="shrink-0 text-red-600" />
            )}
            <span>{banner.text}</span>
          </div>
          <button onClick={() => setBanner(null)} className="rounded p-1 hover:bg-black/5" aria-label="Kapat">
            <X size={14} />
          </button>
        </div>
      )}

      <div className="flex flex-wrap items-center gap-1.5 border-b border-zinc-200 pb-3">
        {(
          [
            ["all", `Tümü (${agents.length})`],
            ["online", `Çevrimiçi (${onlineCount})`],
            ["busy", `Çalışıyor (${busyCount})`],
            ["offline", `Çevrimdışı (${offlineCount})`],
            ["disabled", `Devre Dışı (${agents.filter((a) => a.status === "disabled" || a.status === "inactive").length})`],
          ] as [FilterTab, string][]
        ).map(([key, label]) => (
          <button
            key={key}
            onClick={() => setFilter(key)}
            className={cx(
              "rounded-lg px-3 py-1.5 text-xs font-medium transition-colors",
              filter === key
                ? "bg-zinc-900 text-white"
                : "border border-zinc-200 bg-white text-zinc-600 hover:bg-zinc-100",
            )}
          >
            {label}
          </button>
        ))}
      </div>

      {error && (
        <div className="rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700">
          Ajanlar yüklenemedi: {error.message}
        </div>
      )}

      {isLoading && (
        <div className="py-10">
          <Spinner label="Kayıtlı ajanlar yükleniyor..." />
        </div>
      )}

      {!isLoading && !error && filtered.length === 0 && (
        <EmptyState title={agents.length === 0 ? "Henüz bağlı ajan yok" : "Bu filtrede ajan bulunamadı"}>
          {agents.length === 0 ? (
            <div className="mt-3 space-y-3">
              <p>
                Cursor, Claude Code veya Antigravity için bir harici ajan tanımlayın; tek seferlik token ile{" "}
                <code className="rounded bg-zinc-100 px-1.5 py-0.5 text-xs">node scripts/agent_worker.js</code>{" "}
                çalıştırıp JokerAI panosundan otomatik görev çekin.
              </p>
              <Button variant="primary" size="sm" onClick={openCreate}>
                <Plus size={14} /> İlk Harici Ajanını Ekle
              </Button>
            </div>
          ) : (
            <p className="mt-1">Farklı bir durum filtresi seçebilir veya yeni ajan ekleyebilirsiniz.</p>
          )}
        </EmptyState>
      )}

      {!isLoading && filtered.length > 0 && (
        <div className="grid gap-4 md:grid-cols-2">
          {filtered.map((agent) => (
            <AgentCard
              key={agent.id}
              agent={agent}
              testing={testingId === agent.id}
              promoting={promotingId === agent.id}
              busy={busyId === agent.id}
              onTest={() => handleTest(agent)}
              onPromotePrimary={() => handlePromotePrimary(agent)}
              onEdit={() => openEdit(agent)}
              onToggleDisable={() => handleToggleDisable(agent)}
              onDelete={() => handleDelete(agent)}
            />
          ))}
        </div>
      )}

      {modalOpen && (
        <AgentFormModal
          agent={editing}
          onClose={() => setModalOpen(false)}
          onSaved={async (saved, isNew, oneTimeToken) => {
            setModalOpen(false);
            await mutate();
            if (isNew && oneTimeToken) {
              setCreatedTokenModal({ agent: saved, token: oneTimeToken });
            } else {
              setBanner({
                tone: "ok",
                text: isNew ? `'${saved.name}' eklendi.` : `'${saved.name}' ayarları güncellendi.`,
              });
            }
          }}
        />
      )}

      {createdTokenModal && (
        <TokenRevealModal
          agent={createdTokenModal.agent}
          token={createdTokenModal.token}
          onClose={() => setCreatedTokenModal(null)}
        />
      )}
    </div>
  );
}

function MetricCard({
  label,
  value,
  hint,
  accent,
}: {
  label: string;
  value: number;
  hint: string;
  accent?: "emerald" | "blue" | "amber";
}) {
  const numColor =
    accent === "emerald"
      ? "text-emerald-700"
      : accent === "blue"
        ? "text-blue-700"
        : accent === "amber"
          ? "text-amber-700"
          : "text-zinc-900";
  return (
    <div className="rounded-xl border border-zinc-200 bg-white p-4">
      <div className="text-xs font-medium text-zinc-500">{label}</div>
      <div className={cx("mt-1 text-2xl font-semibold", numColor)}>{value}</div>
      <div className="mt-0.5 text-[11px] text-zinc-400">{hint}</div>
    </div>
  );
}

function AgentCard({
  agent,
  testing,
  promoting,
  busy,
  onTest,
  onPromotePrimary,
  onEdit,
  onToggleDisable,
  onDelete,
}: {
  agent: RegisteredAgent;
  testing: boolean;
  promoting: boolean;
  busy: boolean;
  onTest: () => void;
  onPromotePrimary: () => void;
  onEdit: () => void;
  onToggleDisable: () => void;
  onDelete: () => void;
}) {
  const statusMeta = AGENT_STATUS_META[agent.status] ?? AGENT_STATUS_META.offline;
  const roleMeta = ORCHESTRATOR_ROLE_META[agent.orchestrator_role ?? "worker"] ?? ORCHESTRATOR_ROLE_META.worker;
  const isExternal = agent.agent_type === "external_worker";
  const costMeta = AGENT_COST_TIER_META[agent.cost_tier];
  const isDisabled = agent.status === "disabled" || agent.status === "inactive";
  const canPromote = !isExternal && agent.status === "active" && agent.orchestrator_role !== "primary";

  return (
    <article
      className={cx(
        "flex flex-col justify-between rounded-xl border bg-white p-4 shadow-sm transition-colors hover:border-zinc-300",
        agent.orchestrator_role === "primary" && !isExternal ? "border-purple-200 ring-1 ring-purple-100" : "border-zinc-200",
      )}
    >
      <div className="space-y-3">
        <div className="flex items-start justify-between gap-2">
          <div className="min-w-0">
            <div className="flex flex-wrap items-center gap-1.5">
              <h2 className="truncate text-base font-semibold text-zinc-900">{agent.name}</h2>
              {agent.is_system_default && (
                <span className="inline-flex items-center gap-1 rounded-full border border-amber-300 bg-amber-50 px-2 py-0.5 text-[10px] font-semibold text-amber-900">
                  <Shield size={10} /> Sistem Varsayılanı
                </span>
              )}
              <span
                className={cx(
                  "inline-flex items-center gap-1 rounded-full border px-2 py-0.5 text-[10px] font-semibold",
                  roleMeta.badgeClass,
                )}
              >
                {agent.orchestrator_role === "primary" && <Crown size={10} />}
                {roleMeta.label}
                {!isExternal && <span className="opacity-70">#{agent.priority_order}</span>}
              </span>
              <span
                className={cx(
                  "inline-flex items-center gap-1 rounded-md px-2 py-0.5 text-[11px] font-medium",
                  isExternal ? "bg-indigo-50 text-indigo-800" : "bg-zinc-100 text-zinc-700",
                )}
              >
                {isExternal ? <Laptop size={11} /> : <Cpu size={11} />}
                {isExternal ? "Harici Worker" : (agent.provider && AGENT_PROVIDER_LABEL[agent.provider]) || "Dahili LLM"}
              </span>
            </div>
            <div className="mt-1 flex flex-wrap items-center gap-2 text-xs text-zinc-500">
              <code className="rounded bg-zinc-100 px-1.5 py-0.5 text-[11px] text-zinc-700">{agent.slug}</code>
              {!isExternal && agent.llm_model && (
                <>
                  <code className="rounded bg-zinc-100 px-1.5 py-0.5 text-[11px] text-zinc-800">
                    {agent.llm_model}
                  </code>
                  <span className={cx("rounded-full border px-2 py-0.5 text-[10px] font-semibold", costMeta.badgeClass)}>
                    {costMeta.label}
                  </span>
                </>
              )}
            </div>
          </div>

          <span
            className={cx(
              "inline-flex shrink-0 items-center gap-1.5 rounded-full border px-2.5 py-0.5 text-[11px] font-semibold",
              statusMeta.badgeClass,
            )}
          >
            <span
              className={cx(
                "h-1.5 w-1.5 rounded-full",
                statusMeta.dotClass,
                (agent.status === "online" || agent.status === "busy") && "animate-pulse",
              )}
            />
            {statusMeta.label}
          </span>
        </div>

        {agent.current_task && (
          <div className="flex items-center gap-2 rounded-lg border border-blue-200 bg-blue-50 px-3 py-2 text-xs text-blue-900">
            <Terminal size={13} className="shrink-0 text-blue-600" />
            <span className="truncate">
              <strong>Aktif görev:</strong> #{agent.current_task.id} {agent.current_task.title}
            </span>
          </div>
        )}

        {agent.system_prompt && (
          <div className="rounded-lg border border-zinc-100 bg-zinc-50 px-3 py-2 text-xs text-zinc-600">
            <div className="mb-0.5 flex items-center gap-1 text-[10px] font-semibold uppercase tracking-wide text-zinc-400">
              <Sparkles size={11} /> Rol / Persona
            </div>
            <p className="line-clamp-2 leading-relaxed text-zinc-700">{agent.system_prompt}</p>
          </div>
        )}

        <div className="flex flex-wrap items-center gap-1.5">
          {agent.specialties.length > 0 ? (
            agent.specialties.map((spec) => (
              <span
                key={spec}
                className="rounded-md border border-lime-200 bg-lime-50 px-2 py-0.5 text-[11px] font-medium text-lime-900"
              >
                #{spec}
              </span>
            ))
          ) : (
            <span className="text-xs text-zinc-400">Uzmanlık etiketi tanımlanmamış</span>
          )}
        </div>

        <div className="flex flex-wrap items-center gap-x-4 gap-y-1 text-[11px] text-zinc-500">
          {isExternal ? (
            <span className="inline-flex items-center gap-1">
              <Activity size={12} className="text-zinc-400" />
              Son sinyal:{" "}
              <strong className="font-medium text-zinc-800">
                {agent.last_heartbeat_at ? formatDateTime(agent.last_heartbeat_at) : "Henüz bağlanmadı"}
              </strong>
            </span>
          ) : (
            <>
              <span className="inline-flex items-center gap-1">
                <Clock size={12} className="text-zinc-400" />
                Gecikme:{" "}
                <strong className="font-medium text-zinc-800">
                  {agent.avg_latency_ms != null ? `${agent.avg_latency_ms.toLocaleString("tr-TR")} ms` : "—"}
                </strong>
              </span>
              <span className="inline-flex items-center gap-1">
                <KeyRound size={12} className="text-zinc-400" />
                {agent.has_api_key ? (
                  <code className="text-[11px] text-zinc-700">{agent.api_key_masked}</code>
                ) : (
                  <span className="text-zinc-400">Anahtar yok</span>
                )}
              </span>
            </>
          )}
        </div>

        {!isExternal && agent.status === "error" && agent.last_error_message && (
          <div className="flex items-start gap-2 rounded-lg border border-red-200 bg-red-50 px-3 py-2 text-xs text-red-800">
            <AlertCircle size={14} className="mt-0.5 shrink-0 text-red-600" />
            <span className="break-words">{agent.last_error_message}</span>
          </div>
        )}
      </div>

      <div className="mt-4 flex flex-wrap items-center justify-between gap-2 border-t border-zinc-100 pt-3">
        <div className="flex flex-wrap items-center gap-1.5">
          {isExternal ? (
            <span className="text-[11px] text-zinc-400">
              {agent.status === "online" || agent.status === "busy"
                ? "Pull-Queue bağlantısı aktif"
                : "2 dk heartbeat zaman aşımı"}
            </span>
          ) : (
            <>
              <Button size="sm" variant="primary" disabled={testing || promoting || busy} onClick={onTest}>
                <RefreshCw size={13} className={cx(testing && "animate-spin")} />
                {testing ? "Test ediliyor..." : "Bağlantıyı Test Et"}
              </Button>
              {canPromote && (
                <Button size="sm" variant="agent" disabled={testing || promoting || busy} onClick={onPromotePrimary}>
                  <Crown size={13} />
                  {promoting ? "Atanıyor..." : "Ana Orchestrator Yap"}
                </Button>
              )}
            </>
          )}
        </div>

        <div className="flex items-center gap-1">
          <Button size="sm" variant="secondary" disabled={testing || promoting || busy} onClick={onEdit}>
            <Pencil size={13} /> Düzenle
          </Button>
          {agent.is_system_default ? (
            <Button
              size="sm"
              variant="secondary"
              disabled={testing || promoting || busy}
              onClick={onToggleDisable}
              title={isDisabled ? "Sistem ajanını aktifleştir" : "Sistem ajanını pasife al"}
            >
              {isDisabled ? (
                <>
                  <Power size={13} className="text-emerald-600" /> Aktifleştir
                </>
              ) : (
                <>
                  <PowerOff size={13} /> Pasife Al
                </>
              )}
            </Button>
          ) : (
            <>
              <Button
                size="sm"
                variant="ghost"
                disabled={testing || promoting || busy}
                onClick={onToggleDisable}
                title={isDisabled ? "Ajanı aktifleştir" : "Ajanı pasife al"}
              >
                {isDisabled ? <Power size={13} className="text-emerald-600" /> : <PowerOff size={13} />}
              </Button>
              <Button
                size="sm"
                variant="ghost"
                disabled={testing || promoting || busy}
                onClick={onDelete}
                className="text-red-600 hover:bg-red-50"
                title="Ajanı sil"
              >
                <Trash2 size={13} />
              </Button>
            </>
          )}
        </div>
      </div>
    </article>
  );
}

function AgentFormModal({
  agent,
  onClose,
  onSaved,
}: {
  agent: RegisteredAgent | null;
  onClose: () => void;
  onSaved: (agent: RegisteredAgent, isNew: boolean, oneTimeToken?: string) => void;
}) {
  const isEdit = Boolean(agent);
  const [agentType, setAgentType] = useState<AgentType>(agent?.agent_type ?? "external_worker");
  const initialProvider: AgentProvider = agent?.provider ?? "gemini";
  const initialDefaults = AGENT_PROVIDER_DEFAULTS[initialProvider];

  const [name, setName] = useState(agent?.name ?? "");
  const [slug, setSlug] = useState(agent?.slug ?? "");
  const [provider, setProvider] = useState<AgentProvider>(initialProvider);
  const [endpointUrl, setEndpointUrl] = useState(agent?.endpoint_url ?? initialDefaults.endpoint_url);
  const [apiKey, setApiKey] = useState("");
  const [showKey, setShowKey] = useState(false);
  const [modelName, setModelName] = useState(agent?.llm_model ?? initialDefaults.llm_model);
  const [costTier, setCostTier] = useState<AgentCostTier>(agent?.cost_tier ?? initialDefaults.cost_tier);
  const [orchestratorRole, setOrchestratorRole] = useState<OrchestratorRole>(agent?.orchestrator_role ?? "worker");
  const [priorityOrder, setPriorityOrder] = useState<number>(agent?.priority_order ?? 100);
  const [specialtiesInput, setSpecialtiesInput] = useState((agent?.specialties ?? []).join(", "));
  const [systemPrompt, setSystemPrompt] = useState(agent?.system_prompt ?? "");
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const parsedSpecialties = specialtiesInput
    .split(/[,;\n]/)
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean)
    .filter((v, i, arr) => arr.indexOf(v) === i);

  function handleProviderChange(next: AgentProvider) {
    const prevDefaults = AGENT_PROVIDER_DEFAULTS[provider];
    const nextDefaults = AGENT_PROVIDER_DEFAULTS[next];
    setProvider(next);
    if (!isEdit) {
      if (!endpointUrl || endpointUrl === prevDefaults.endpoint_url) setEndpointUrl(nextDefaults.endpoint_url);
      if (!modelName || modelName === prevDefaults.llm_model) setModelName(nextDefaults.llm_model);
      if (costTier === prevDefaults.cost_tier) setCostTier(nextDefaults.cost_tier);
    }
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    setSubmitting(true);
    setError(null);

    const payload: Record<string, unknown> = {
      name: name.trim(),
      agent_type: agentType,
      specialties: parsedSpecialties,
      system_prompt: systemPrompt.trim(),
    };
    if (slug.trim()) payload.slug = slug.trim();

    if (agentType === "internal_llm") {
      payload.provider = provider;
      payload.endpoint_url = endpointUrl.trim();
      payload.llm_model = modelName.trim();
      payload.cost_tier = costTier;
      payload.orchestrator_role = orchestratorRole;
      payload.priority_order = Math.max(1, Number(priorityOrder) || 100);
      if (apiKey.trim()) payload.api_key = apiKey.trim();
    }

    try {
      const res = isEdit
        ? await api<{ agent: RegisteredAgent; api_token?: string }>(`/agents/${agent!.id}`, {
            method: "PATCH",
            body: { agent: payload },
          })
        : await api<{ agent: RegisteredAgent; api_token?: string }>("/agents", {
            method: "POST",
            body: { agent: payload },
          });
      onSaved(res.agent, !isEdit, res.api_token);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : "Ajan kaydedilemedi.");
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-4" onClick={onClose}>
      <div
        onClick={(e) => e.stopPropagation()}
        className="flex max-h-[90vh] w-full max-w-xl flex-col overflow-hidden rounded-2xl border border-zinc-200 bg-white shadow-2xl"
      >
        <div className="flex items-center justify-between border-b border-zinc-200 px-5 py-3.5">
          <div>
            <h2 className="text-base font-semibold text-zinc-900">
              {isEdit ? `Ajanı Düzenle: ${agent?.name}` : "Yeni Harici Ajan Ekle"}
            </h2>
            <p className="text-xs text-zinc-500">
              {agentType === "external_worker"
                ? "Cursor, Claude Code (VS Code) veya Antigravity için tek seferlik Bearer token üretilir."
                : "Doğrudan REST API çağrısı yapılan dahili LLM modeli ekleyin."}
            </p>
          </div>
          <button onClick={onClose} className="rounded p-1.5 text-zinc-500 hover:bg-zinc-100" aria-label="Kapat">
            <X size={18} />
          </button>
        </div>

        <form onSubmit={submit} className="flex-1 space-y-4 overflow-y-auto px-5 py-4 text-sm">
          {error && (
            <div className="rounded-lg border border-red-200 bg-red-50 px-3 py-2 text-xs text-red-700">{error}</div>
          )}

          {!isEdit && (
            <div className="grid grid-cols-2 gap-2 rounded-xl bg-zinc-100 p-1 text-xs">
              <button
                type="button"
                onClick={() => setAgentType("external_worker")}
                className={cx(
                  "flex items-center justify-center gap-1.5 rounded-lg py-2 font-medium transition-colors",
                  agentType === "external_worker" ? "bg-white text-zinc-900 shadow-sm" : "text-zinc-500 hover:text-zinc-800",
                )}
              >
                <Laptop size={14} /> Harici Ajan (IDE / CLI)
              </button>
              <button
                type="button"
                onClick={() => setAgentType("internal_llm")}
                className={cx(
                  "flex items-center justify-center gap-1.5 rounded-lg py-2 font-medium transition-colors",
                  agentType === "internal_llm" ? "bg-white text-zinc-900 shadow-sm" : "text-zinc-500 hover:text-zinc-800",
                )}
              >
                <Cpu size={14} /> Dahili LLM API (Opsiyonel)
              </button>
            </div>
          )}

          <div className="grid gap-3 sm:grid-cols-2">
            <div>
              <label className="mb-1 block text-xs font-medium text-zinc-700">Ajan Adı *</label>
              <input
                required
                className="input h-9"
                placeholder={agentType === "external_worker" ? "Örn: Cursor - Backend" : "Örn: Gemini Analist"}
                value={name}
                onChange={(e) => setName(e.target.value)}
              />
            </div>

            <div>
              <label className="mb-1 block text-xs font-medium text-zinc-700">
                Slug <span className="font-normal text-zinc-400">(opsiyonel)</span>
              </label>
              <input
                className="input h-9 font-mono text-xs"
                placeholder="cursor-backend"
                value={slug}
                onChange={(e) => setSlug(e.target.value)}
              />
            </div>
          </div>

          {agentType === "internal_llm" && (
            <>
              <div className="grid gap-3 sm:grid-cols-2">
                <div>
                  <label className="mb-1 block text-xs font-medium text-zinc-700">Sağlayıcı *</label>
                  <select
                    className="input h-9"
                    value={provider}
                    onChange={(e) => handleProviderChange(e.target.value as AgentProvider)}
                  >
                    {PROVIDERS.map((p) => (
                      <option key={p} value={p}>
                        {AGENT_PROVIDER_LABEL[p]}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-zinc-700">Maliyet Seviyesi</label>
                  <select
                    className="input h-9"
                    value={costTier}
                    onChange={(e) => setCostTier(e.target.value as AgentCostTier)}
                  >
                    {COST_TIERS.map((tier) => (
                      <option key={tier} value={tier}>
                        {AGENT_COST_TIER_META[tier].label}
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <div className="grid gap-3 sm:grid-cols-2">
                <div>
                  <label className="mb-1 block text-xs font-medium text-zinc-700">Endpoint URL *</label>
                  <input
                    required
                    type="url"
                    className="input h-9 font-mono text-xs"
                    value={endpointUrl}
                    onChange={(e) => setEndpointUrl(e.target.value)}
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-zinc-700">Model Adı *</label>
                  <input
                    required
                    className="input h-9 font-mono text-xs"
                    value={modelName}
                    onChange={(e) => setModelName(e.target.value)}
                  />
                </div>
              </div>

              <div className="grid gap-3 sm:grid-cols-2">
                <div>
                  <label className="mb-1 block text-xs font-medium text-zinc-700">Orchestrator Rolü</label>
                  <select
                    className="input h-9"
                    value={orchestratorRole}
                    onChange={(e) => setOrchestratorRole(e.target.value as OrchestratorRole)}
                  >
                    <option value="primary">Ana Orchestrator (primary)</option>
                    <option value="assistant">Yardımcı (assistant)</option>
                    <option value="worker">Uzman (worker)</option>
                  </select>
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-zinc-700">Öncelik Sırası</label>
                  <input
                    type="number"
                    min={1}
                    max={999}
                    className="input h-9"
                    value={priorityOrder}
                    onChange={(e) => setPriorityOrder(Number(e.target.value) || 1)}
                  />
                </div>
              </div>

              <div>
                <label className="mb-1 block text-xs font-medium text-zinc-700">API Key</label>
                <div className="relative">
                  <input
                    type={showKey ? "text" : "password"}
                    className="input h-9 pr-10 font-mono text-xs"
                    placeholder={isEdit ? "Değiştirmek için yeni anahtar yazın..." : "sk-... / AIza..."}
                    value={apiKey}
                    onChange={(e) => setApiKey(e.target.value)}
                    autoComplete="new-password"
                  />
                  <button
                    type="button"
                    onClick={() => setShowKey((v) => !v)}
                    className="absolute right-2.5 top-1/2 -translate-y-1/2 text-zinc-400 hover:text-zinc-600"
                    aria-label="Anahtarı göster/gizle"
                  >
                    {showKey ? <EyeOff size={15} /> : <Eye size={15} />}
                  </button>
                </div>
              </div>
            </>
          )}

          <div>
            <label className="mb-1 block text-xs font-medium text-zinc-700">
              Uzmanlıklar <span className="font-normal text-zinc-400">(virgülle ayırın)</span>
            </label>
            <input
              className="input h-9"
              placeholder="backend, rails, api, refactor"
              value={specialtiesInput}
              onChange={(e) => setSpecialtiesInput(e.target.value)}
            />
            {parsedSpecialties.length > 0 && (
              <div className="mt-1.5 flex flex-wrap gap-1">
                {parsedSpecialties.map((tag) => (
                  <span
                    key={tag}
                    className="rounded border border-lime-200 bg-lime-50 px-1.5 py-0.5 text-[11px] text-lime-800"
                  >
                    #{tag}
                  </span>
                ))}
              </div>
            )}
          </div>

          <div>
            <label className="mb-1 block text-xs font-medium text-zinc-700">Rol / Persona (System Prompt)</label>
            <textarea
              rows={4}
              className="textarea text-xs leading-relaxed"
              placeholder="Sen kıdemli bir Backend Engineer'sın. Rails API, PostgreSQL migration ve test yazımında uzman olarak güvenli ve temiz kod üretirsin..."
              value={systemPrompt}
              onChange={(e) => setSystemPrompt(e.target.value)}
            />
          </div>

          <div className="flex justify-end gap-2 border-t border-zinc-100 pt-3">
            <Button type="button" variant="secondary" onClick={onClose} disabled={submitting}>
              Vazgeç
            </Button>
            <Button type="submit" variant="primary" disabled={submitting}>
              {submitting ? "Kaydediliyor..." : isEdit ? "Değişiklikleri Kaydet" : "Ajanı Oluştur & Token Üret"}
            </Button>
          </div>
        </form>
      </div>
    </div>
  );
}

function TokenRevealModal({
  agent,
  token,
  onClose,
}: {
  agent: RegisteredAgent;
  token: string;
  onClose: () => void;
}) {
  const [copied, setCopied] = useState<string | null>(null);

  const workerCmdPs = `$env:JOKERAI_API_URL="${API_URL}"; $env:JOKERAI_AGENT_TOKEN="${token}"; $env:JOKERAI_AGENT_RUNNER="claude"; node scripts/agent_worker.js`;
  const workerCmdUnix = `JOKERAI_API_URL="${API_URL}" JOKERAI_AGENT_TOKEN="${token}" JOKERAI_AGENT_RUNNER="claude" node scripts/agent_worker.js`;
  const curlCmd = `curl -X POST "${API_URL}/api/external_agents/heartbeat" -H "Authorization: Bearer ${token}"`;

  async function copy(label: string, text: string) {
    await navigator.clipboard.writeText(text).catch(() => undefined);
    setCopied(label);
    setTimeout(() => setCopied(null), 1800);
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4" onClick={onClose}>
      <div
        onClick={(e) => e.stopPropagation()}
        className="w-full max-w-2xl overflow-hidden rounded-2xl border border-zinc-200 bg-white shadow-2xl"
      >
        <div className="flex items-center justify-between border-b border-zinc-200 bg-zinc-900 px-5 py-4 text-white">
          <div className="flex items-center gap-2">
            <KeyRound size={18} className="text-lime-400" />
            <div>
              <h2 className="text-sm font-semibold">Harici Ajan Oluşturuldu: {agent.name}</h2>
              <p className="text-xs text-zinc-400">Bu Bearer token güvenlik gereği yalnızca bir kez gösterilir.</p>
            </div>
          </div>
          <button onClick={onClose} className="rounded p-1 text-zinc-400 hover:bg-white/10 hover:text-white">
            <X size={18} />
          </button>
        </div>

        <div className="space-y-4 p-5 text-xs">
          <div className="rounded-lg border border-amber-200 bg-amber-50 px-3 py-2 text-amber-900">
            Token&apos;ı şimdi kopyalayıp güvenli bir yere kaydedin. Pencere kapandıktan sonra ham token bir daha görüntülenemez.
          </div>

          <CopyBlock
            label="Tek Seferlik Bearer Token (JOKERAI_AGENT_TOKEN)"
            code={token}
            copied={copied === "token"}
            onCopy={() => copy("token", token)}
          />

          <CopyBlock
            label="Worker Başlatma (macOS / Linux / Git Bash)"
            code={workerCmdUnix}
            copied={copied === "unix"}
            onCopy={() => copy("unix", workerCmdUnix)}
          />

          <CopyBlock
            label="Worker Başlatma (Windows PowerShell)"
            code={workerCmdPs}
            copied={copied === "ps"}
            onCopy={() => copy("ps", workerCmdPs)}
          />

          <CopyBlock
            label="Hızlı Heartbeat Testi (curl)"
            code={curlCmd}
            copied={copied === "curl"}
            onCopy={() => copy("curl", curlCmd)}
          />

          <div className="flex justify-end pt-2">
            <Button variant="primary" size="sm" onClick={onClose}>
              Kaydettim, Kapat
            </Button>
          </div>
        </div>
      </div>
    </div>
  );
}

function UniversalWorkerGuide() {
  const [open, setOpen] = useState(false);
  const [copied, setCopied] = useState<string | null>(null);

  const psCmd = `$env:JOKERAI_API_URL="${API_URL}"; $env:JOKERAI_AGENT_TOKEN="<TOKEN>"; $env:JOKERAI_AGENT_RUNNER="claude"; node scripts/agent_worker.js`;
  const bashCmd = `JOKERAI_API_URL="${API_URL}" JOKERAI_AGENT_TOKEN="<TOKEN>" JOKERAI_AGENT_RUNNER="claude" node scripts/agent_worker.js`;

  async function copy(label: string, text: string) {
    await navigator.clipboard.writeText(text).catch(() => undefined);
    setCopied(label);
    setTimeout(() => setCopied(null), 1800);
  }

  return (
    <div className="rounded-xl border border-zinc-200 bg-white p-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <Terminal size={16} className="text-zinc-700" />
          <div>
            <h2 className="text-sm font-semibold text-zinc-900">
              LLM Planlayıcı (Gemini) → Onay Kapısı (HITL) → Gerçek Kod Yazan Agent (Claude Code CLI)
            </h2>
            <p className="text-xs text-zinc-500">
              Dahili LLM plan ve raporu hazırlar; sen &ldquo;Onayla ve Claude Code&apos;a Gönder&rdquo; dediğinde lokal worker otomatik{" "}
              <code className="rounded bg-zinc-100 px-1 py-0.5 text-[11px]">./jokerai-workspace/&lt;görev&gt;</code> klasöründe kodu yazar.
            </p>
          </div>
        </div>
        <Button size="sm" variant="secondary" onClick={() => setOpen((v) => !v)}>
          <Terminal size={13} /> {open ? "Komutları Gizle" : "Evrensel Worker Komutunu Göster"}
        </Button>
      </div>

      {open && (
        <div className="mt-4 space-y-3 border-t border-zinc-100 pt-3 text-xs">
          <CopyBlock
            label="Windows PowerShell (Herkes için standart — dosya yolu gerektirmez)"
            code={psCmd}
            copied={copied === "ps"}
            onCopy={() => copy("ps", psCmd)}
          />
          <CopyBlock
            label="macOS / Linux / Git Bash"
            code={bashCmd}
            copied={copied === "bash"}
            onCopy={() => copy("bash", bashCmd)}
          />
        </div>
      )}
    </div>
  );
}

function CopyBlock({
  label,
  code,
  copied,
  onCopy,
}: {
  label: string;
  code: string;
  copied: boolean;
  onCopy: () => void;
}) {
  return (
    <div>
      <div className="mb-1 flex items-center justify-between">
        <span className="font-medium text-zinc-700">{label}</span>
        <button
          type="button"
          onClick={onCopy}
          className="inline-flex items-center gap-1 rounded px-2 py-0.5 text-[11px] font-medium text-zinc-600 hover:bg-zinc-100"
        >
          {copied ? <Check size={12} className="text-emerald-600" /> : <Copy size={12} />}
          {copied ? "Kopyalandı" : "Kopyala"}
        </button>
      </div>
      <pre className="overflow-x-auto rounded-lg bg-zinc-900 p-2.5 font-mono text-[11px] text-lime-300">{code}</pre>
    </div>
  );
}
