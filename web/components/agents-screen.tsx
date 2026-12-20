"use client";

import { useState, type FormEvent } from "react";
import {
  Activity,
  AlertCircle,
  Bot,
  CheckCircle2,
  Clock,
  Cpu,
  Eye,
  EyeOff,
  KeyRound,
  Pencil,
  Plus,
  PowerOff,
  RefreshCw,
  Sparkles,
  Trash2,
  X,
} from "lucide-react";
import { api, ApiError } from "@/lib/api";
import { useApi } from "@/lib/hooks";
import type {
  AgentCostTier,
  AgentHealthCheckResult,
  AgentProvider,
  AgentStatus,
  RegisteredAgent,
} from "@/lib/types";
import {
  AGENT_COST_TIER_META,
  AGENT_PROVIDER_DEFAULTS,
  AGENT_PROVIDER_LABEL,
  AGENT_STATUS_META,
  formatDateTime,
} from "@/lib/format";
import { Button, EmptyState, Spinner, cx } from "./ui";

const PROVIDERS = Object.keys(AGENT_PROVIDER_LABEL) as AgentProvider[];
const COST_TIERS: AgentCostTier[] = ["free", "low", "high"];

type FilterTab = "all" | AgentStatus;

export function AgentsScreen() {
  const { data, error, isLoading, mutate } = useApi<{ agents: RegisteredAgent[] }>("/agents");
  const agents = data?.agents ?? [];

  const [filter, setFilter] = useState<FilterTab>("all");
  const [modalOpen, setModalOpen] = useState(false);
  const [editing, setEditing] = useState<RegisteredAgent | null>(null);
  const [testingId, setTestingId] = useState<number | null>(null);
  const [busyId, setBusyId] = useState<number | null>(null);
  const [banner, setBanner] = useState<{ tone: "ok" | "error"; text: string } | null>(null);

  const activeCount = agents.filter((a) => a.status === "active").length;
  const freeActiveCount = agents.filter((a) => a.status === "active" && a.cost_tier === "free").length;
  const issueCount = agents.filter((a) => a.status === "error" || a.status === "pending_test").length;

  const filtered = filter === "all" ? agents : agents.filter((a) => a.status === filter);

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
          text: `'${agent.name}' bağlantı testi başarılı (${res.latency_ms} ms). Ajan artık aktif havuzda.`,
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

  async function handleDeactivate(agent: RegisteredAgent) {
    setBusyId(agent.id);
    setBanner(null);
    try {
      await api(`/agents/${agent.id}`, { method: "PATCH", body: { agent: { status: "inactive" } } });
      await mutate();
      setBanner({ tone: "ok", text: `'${agent.name}' pasife alındı.` });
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
            Dinamik ajan havuzunuzu yönetin, rol/persona talimatlarını tanımlayın ve görevlere atanmadan önce API bağlantısını test edin.
          </p>
        </div>
        <Button variant="agent" onClick={openCreate}>
          <Plus size={16} /> Yeni Ajan Ekle
        </Button>
      </header>

      <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
        <MetricCard label="Toplam Ajan" value={agents.length} hint="Kayıtlı tüm modeller" />
        <MetricCard label="Aktif Havuz" value={activeCount} hint="Sağlık kontrolünden geçmiş" accent="emerald" />
        <MetricCard label="Aktif Ücretsiz (free)" value={freeActiveCount} hint="Öncelikli düşük maliyet katmanı" accent="sky" />
        <MetricCard label="Test Bekleyen / Hata" value={issueCount} hint="Doğrulama gerektirenler" accent={issueCount > 0 ? "amber" : undefined} />
      </div>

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
            ["active", `Aktif (${activeCount})`],
            ["pending_test", `Test Bekliyor (${agents.filter((a) => a.status === "pending_test").length})`],
            ["error", `Hata (${agents.filter((a) => a.status === "error").length})`],
            ["inactive", `Pasif (${agents.filter((a) => a.status === "inactive").length})`],
          ] as [FilterTab, string][]
        ).map(([key, label]) => (
          <button
            key={key}
            onClick={() => setFilter(key)}
            className={cx(
              "rounded-lg px-3 py-1.5 text-xs font-medium transition-colors",
              filter === key
                ? "bg-zinc-900 text-white"
                : "bg-white text-zinc-600 hover:bg-zinc-100 border border-zinc-200",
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
        <EmptyState title={agents.length === 0 ? "Henüz kayıtlı ajan yok" : "Bu filtrede ajan bulunamadı"}>
          {agents.length === 0 ? (
            <div className="mt-3 space-y-3">
              <p>
                Gemini, OpenAI, Groq, OpenRouter, Hugging Face veya özel bir API ekleyip bağlantı testiyle aktif hale getirebilirsiniz.
              </p>
              <Button variant="primary" size="sm" onClick={openCreate}>
                <Plus size={14} /> İlk Ajanını Ekle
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
              busy={busyId === agent.id}
              onTest={() => handleTest(agent)}
              onEdit={() => openEdit(agent)}
              onDeactivate={() => handleDeactivate(agent)}
              onDelete={() => handleDelete(agent)}
            />
          ))}
        </div>
      )}

      {modalOpen && (
        <AgentFormModal
          agent={editing}
          onClose={() => setModalOpen(false)}
          onSaved={async (saved, isNew) => {
            setModalOpen(false);
            await mutate();
            setBanner({
              tone: "ok",
              text: isNew
                ? `'${saved.name}' eklendi (durum: Test Bekliyor). Aktifleştirmek için "Bağlantıyı Test Et" butonuna tıklayın.`
                : `'${saved.name}' ayarları güncellendi.`,
            });
          }}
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
  accent?: "emerald" | "sky" | "amber";
}) {
  const numColor =
    accent === "emerald"
      ? "text-emerald-700"
      : accent === "sky"
        ? "text-sky-700"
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
  busy,
  onTest,
  onEdit,
  onDeactivate,
  onDelete,
}: {
  agent: RegisteredAgent;
  testing: boolean;
  busy: boolean;
  onTest: () => void;
  onEdit: () => void;
  onDeactivate: () => void;
  onDelete: () => void;
}) {
  const statusMeta = AGENT_STATUS_META[agent.status];
  const costMeta = AGENT_COST_TIER_META[agent.cost_tier];

  return (
    <article className="flex flex-col justify-between rounded-xl border border-zinc-200 bg-white p-4 shadow-sm transition-colors hover:border-zinc-300">
      <div className="space-y-3">
        <div className="flex items-start justify-between gap-2">
          <div className="min-w-0">
            <div className="flex flex-wrap items-center gap-2">
              <h2 className="truncate text-base font-semibold text-zinc-900">{agent.name}</h2>
              <span className="rounded-md bg-zinc-100 px-2 py-0.5 text-[11px] font-medium text-zinc-700">
                {AGENT_PROVIDER_LABEL[agent.provider] ?? agent.provider}
              </span>
            </div>
            <div className="mt-1 flex flex-wrap items-center gap-2 text-xs text-zinc-500">
              <span className="inline-flex items-center gap-1">
                <Cpu size={12} className="text-zinc-400" />
                <code className="rounded bg-zinc-100 px-1.5 py-0.5 text-[11px] text-zinc-800">
                  {agent.model_name}
                </code>
              </span>
              <span className={cx("rounded-full border px-2 py-0.5 text-[10px] font-semibold", costMeta.badgeClass)}>
                {costMeta.label}
              </span>
            </div>
          </div>

          <span
            className={cx(
              "inline-flex shrink-0 items-center gap-1.5 rounded-full border px-2.5 py-0.5 text-[11px] font-semibold",
              statusMeta.badgeClass,
            )}
          >
            <span className={cx("h-1.5 w-1.5 rounded-full", statusMeta.dotClass)} />
            {statusMeta.label}
          </span>
        </div>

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
          <span className="inline-flex items-center gap-1" title="Son gecikme süresi">
            <Clock size={12} className="text-zinc-400" />
            Gecikme:{" "}
            <strong className="font-medium text-zinc-800">
              {agent.avg_latency_ms != null ? `${agent.avg_latency_ms.toLocaleString("tr-TR")} ms` : "—"}
            </strong>
          </span>
          <span className="inline-flex items-center gap-1" title="API Anahtarı durumu">
            <KeyRound size={12} className="text-zinc-400" />
            {agent.has_api_key ? (
              <code className="text-[11px] text-zinc-700">{agent.api_key_masked}</code>
            ) : (
              <span className="text-zinc-400">Anahtar girilmedi</span>
            )}
          </span>
          {agent.last_health_check_at && (
            <span className="inline-flex items-center gap-1">
              <Activity size={12} className="text-zinc-400" />
              Son test: {formatDateTime(agent.last_health_check_at)}
            </span>
          )}
        </div>

        {agent.status === "error" && agent.last_error_message && (
          <div className="flex items-start gap-2 rounded-lg border border-red-200 bg-red-50 px-3 py-2 text-xs text-red-800">
            <AlertCircle size={14} className="mt-0.5 shrink-0 text-red-600" />
            <span className="break-words">{agent.last_error_message}</span>
          </div>
        )}
      </div>

      <div className="mt-4 flex flex-wrap items-center justify-between gap-2 border-t border-zinc-100 pt-3">
        <Button size="sm" variant="primary" disabled={testing || busy} onClick={onTest}>
          <RefreshCw size={13} className={cx(testing && "animate-spin")} />
          {testing ? "Test ediliyor..." : "Bağlantıyı Test Et"}
        </Button>

        <div className="flex items-center gap-1">
          <Button size="sm" variant="secondary" disabled={testing || busy} onClick={onEdit}>
            <Pencil size={13} /> Düzenle
          </Button>
          {agent.status === "active" && (
            <Button
              size="sm"
              variant="ghost"
              disabled={testing || busy}
              onClick={onDeactivate}
              title="Ajanı pasife al"
            >
              <PowerOff size={13} />
            </Button>
          )}
          <Button
            size="sm"
            variant="ghost"
            disabled={testing || busy}
            onClick={onDelete}
            className="text-red-600 hover:bg-red-50"
            title="Ajanı sil"
          >
            <Trash2 size={13} />
          </Button>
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
  onSaved: (agent: RegisteredAgent, isNew: boolean) => void;
}) {
  const isEdit = Boolean(agent);
  const initialProvider: AgentProvider = agent?.provider ?? "gemini";
  const initialDefaults = AGENT_PROVIDER_DEFAULTS[initialProvider];

  const [name, setName] = useState(agent?.name ?? "");
  const [provider, setProvider] = useState<AgentProvider>(initialProvider);
  const [endpointUrl, setEndpointUrl] = useState(agent?.endpoint_url ?? initialDefaults.endpoint_url);
  const [apiKey, setApiKey] = useState("");
  const [showKey, setShowKey] = useState(false);
  const [modelName, setModelName] = useState(agent?.model_name ?? initialDefaults.model_name);
  const [costTier, setCostTier] = useState<AgentCostTier>(agent?.cost_tier ?? initialDefaults.cost_tier);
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
      if (!endpointUrl || endpointUrl === prevDefaults.endpoint_url) {
        setEndpointUrl(nextDefaults.endpoint_url);
      }
      if (!modelName || modelName === prevDefaults.model_name) {
        setModelName(nextDefaults.model_name);
      }
      if (costTier === prevDefaults.cost_tier) {
        setCostTier(nextDefaults.cost_tier);
      }
    }
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    setSubmitting(true);
    setError(null);

    const payload: Record<string, unknown> = {
      name: name.trim(),
      provider,
      endpoint_url: endpointUrl.trim(),
      model_name: modelName.trim(),
      cost_tier: costTier,
      specialties: parsedSpecialties,
      system_prompt: systemPrompt.trim(),
    };
    if (apiKey.trim()) {
      payload.api_key = apiKey.trim();
    }

    try {
      const res = isEdit
        ? await api<{ agent: RegisteredAgent }>(`/agents/${agent!.id}`, {
            method: "PATCH",
            body: { agent: payload },
          })
        : await api<{ agent: RegisteredAgent }>("/agents", {
            method: "POST",
            body: { agent: payload },
          });
      onSaved(res.agent, !isEdit);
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
              {isEdit ? `Ajanı Düzenle: ${agent?.name}` : "Yeni Ajan Ekle"}
            </h2>
            <p className="text-xs text-zinc-500">
              {isEdit
                ? "Persona, uzmanlık veya model ayarlarını güncelleyin."
                : "Yeni ajanlar 'Test Bekliyor' durumunda başlar; bağlantı testi geçince aktif olur."}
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

          <div className="grid gap-3 sm:grid-cols-2">
            <div>
              <label className="mb-1 block text-xs font-medium text-zinc-700">Ajan Adı *</label>
              <input
                required
                className="input h-9"
                placeholder="Örn: Kıdemli Backend Ajanı"
                value={name}
                onChange={(e) => setName(e.target.value)}
              />
            </div>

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
          </div>

          <div>
            <label className="mb-1 block text-xs font-medium text-zinc-700">Endpoint URL *</label>
            <input
              required
              type="url"
              className="input h-9 font-mono text-xs"
              placeholder="https://api.openai.com/v1/chat/completions"
              value={endpointUrl}
              onChange={(e) => setEndpointUrl(e.target.value)}
            />
          </div>

          <div className="grid gap-3 sm:grid-cols-2">
            <div>
              <label className="mb-1 block text-xs font-medium text-zinc-700">Model Adı *</label>
              <input
                required
                className="input h-9 font-mono text-xs"
                placeholder="Örn: gemini-2.0-flash"
                value={modelName}
                onChange={(e) => setModelName(e.target.value)}
              />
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

          <div>
            <label className="mb-1 block text-xs font-medium text-zinc-700">
              API Key{" "}
              {isEdit && agent?.has_api_key && (
                <span className="font-normal text-zinc-400">
                  (Mevcut: {agent.api_key_masked} · değiştirmek istemiyorsanız boş bırakın)
                </span>
              )}
            </label>
            <div className="relative">
              <input
                type={showKey ? "text" : "password"}
                className="input h-9 pr-10 font-mono text-xs"
                placeholder={isEdit ? "Yeni API anahtarı girmek için yazın..." : "sk-... / AIza... / gsk_..."}
                value={apiKey}
                onChange={(e) => setApiKey(e.target.value)}
                autoComplete="new-password"
              />
              <button
                type="button"
                onClick={() => setShowKey((v) => !v)}
                className="absolute right-2.5 top-1/2 -translate-y-1/2 text-zinc-400 hover:text-zinc-600"
                aria-label={showKey ? "Anahtarı gizle" : "Anahtarı göster"}
              >
                {showKey ? <EyeOff size={15} /> : <Eye size={15} />}
              </button>
            </div>
            <p className="mt-1 text-[11px] text-zinc-400">
              Anahtar sunucuda şifrelenerek saklanır ve hiçbir API yanıtında düz metin olarak dönmez.
            </p>
          </div>

          <div>
            <label className="mb-1 block text-xs font-medium text-zinc-700">
              Uzmanlıklar <span className="font-normal text-zinc-400">(virgülle ayırın)</span>
            </label>
            <input
              className="input h-9"
              placeholder="backend, api, rapor, analiz"
              value={specialtiesInput}
              onChange={(e) => setSpecialtiesInput(e.target.value)}
            />
            {parsedSpecialties.length > 0 && (
              <div className="mt-1.5 flex flex-wrap gap-1">
                {parsedSpecialties.map((tag) => (
                  <span key={tag} className="rounded bg-lime-50 px-1.5 py-0.5 text-[11px] text-lime-800 border border-lime-200">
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
              placeholder="Sen kıdemli bir Backend Engineer'sın. API tasarımlarını güvenli, ölçeklenebilir ve test edilebilir biçimde hazırlarsın..."
              value={systemPrompt}
              onChange={(e) => setSystemPrompt(e.target.value)}
            />
          </div>

          <div className="flex justify-end gap-2 border-t border-zinc-100 pt-3">
            <Button type="button" variant="secondary" onClick={onClose} disabled={submitting}>
              Vazgeç
            </Button>
            <Button type="submit" variant="primary" disabled={submitting}>
              {submitting ? "Kaydediliyor..." : isEdit ? "Değişiklikleri Kaydet" : "Ajanı Ekle"}
            </Button>
          </div>
        </form>
      </div>
    </div>
  );
}
