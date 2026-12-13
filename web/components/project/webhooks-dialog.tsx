"use client";

import { useState, type FormEvent } from "react";
import { Bell, CheckCircle2, Plus, Send, Trash2, Webhook, X, XCircle } from "lucide-react";
import { api } from "@/lib/api";
import { useApi } from "@/lib/hooks";
import { formatDateTime } from "@/lib/format";
import type { ProjectDetail, ProjectWebhook } from "@/lib/types";
import { Button, Spinner, cx } from "../ui";

const EVENT_OPTIONS = [
  { id: "approval_requested", label: "Ajan çıktısı onay bekliyor" },
  { id: "agent_blocked", label: "Güvenlik engeli (Prompt Injection)" },
  { id: "human_handoff", label: "Dürüst insan devri (Yetki/Bilgi sınırı)" },
] as const;

export function WebhooksDialog({
  project,
  onClose,
  onChange,
}: {
  project: ProjectDetail;
  onClose: () => void;
  onChange: () => void;
}) {
  const key = `/projects/${project.id}/webhooks`;
  const { data, error, mutate } = useApi<{
    webhooks: ProjectWebhook[];
    global_env_configured: boolean;
  }>(key);

  const [name, setName] = useState("Operasyon Slack Kanalı");
  const [provider, setProvider] = useState<"slack" | "generic">("slack");
  const [url, setUrl] = useState("");
  const [events, setEvents] = useState<string[]>(["approval_requested", "agent_blocked", "human_handoff"]);
  const [busy, setBusy] = useState(false);
  const [testingId, setTestingId] = useState<number | null>(null);
  const [formError, setFormError] = useState<string | null>(null);
  const [testBanner, setTestBanner] = useState<string | null>(null);

  function toggleEvent(ev: string) {
    setEvents((prev) => (prev.includes(ev) ? prev.filter((x) => x !== ev) : [...prev, ev]));
  }

  async function createWebhook(e: FormEvent) {
    e.preventDefault();
    if (!url.trim() || events.length === 0) return;
    setBusy(true);
    setFormError(null);
    try {
      await api(key, {
        method: "POST",
        body: { webhook: { name: name.trim(), provider, url: url.trim(), events, active: true } },
      });
      setUrl("");
      await mutate();
      onChange();
    } catch (err) {
      setFormError(err instanceof Error ? err.message : "Webhook eklenemedi");
    } finally {
      setBusy(false);
    }
  }

  async function toggleActive(w: ProjectWebhook) {
    await api(`${key}/${w.id}`, { method: "PATCH", body: { webhook: { active: !w.active } } });
    await mutate();
    onChange();
  }

  async function remove(id: number) {
    await api(`${key}/${id}`, { method: "DELETE" });
    await mutate();
    onChange();
  }

  async function sendTest(id: number) {
    setTestingId(id);
    setTestBanner(null);
    try {
      const res = await api<{ delivery: { success: boolean; status_code: number | null; error: string | null } }>(
        `${key}/${id}/test`,
        { method: "POST" },
      );
      setTestBanner(
        res.delivery.success
          ? `Test bildirimi başarıyla teslim edildi (HTTP ${res.delivery.status_code ?? 200}).`
          : `Teslimat başarısız: ${res.delivery.error ?? `HTTP ${res.delivery.status_code}`}`,
      );
      await mutate();
    } catch (err) {
      setTestBanner(err instanceof Error ? err.message : "Test gönderilemedi");
    } finally {
      setTestingId(null);
    }
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/30 p-4" onClick={onClose}>
      <div
        onClick={(e) => e.stopPropagation()}
        className="flex max-h-[88vh] w-full max-w-2xl flex-col overflow-hidden rounded-2xl border border-zinc-200 bg-white shadow-2xl"
      >
        <div className="flex items-center justify-between border-b border-zinc-200 px-5 py-3.5">
          <div className="flex items-center gap-2">
            <Webhook size={18} className="text-zinc-800" />
            <h2 className="text-base font-semibold text-zinc-900">Slack &amp; Webhook Onay Bildirimleri</h2>
          </div>
          <button onClick={onClose} className="rounded p-1 text-zinc-500 hover:bg-zinc-100" aria-label="Kapat">
            <X size={18} />
          </button>
        </div>

        <div className="flex-1 space-y-5 overflow-y-auto p-5">
          {data?.global_env_configured && (
            <div className="rounded-lg border border-emerald-200 bg-emerald-50 px-3 py-2 text-xs text-emerald-800">
              Sunucuda global <code className="rounded bg-white/80 px-1">SLACK_WEBHOOK_URL</code> tanımlı. Proje özelinde webhook eklenmezse bildirimler global kanala gider.
            </div>
          )}

          <form onSubmit={createWebhook} className="space-y-3 rounded-xl border border-zinc-200 bg-zinc-50/70 p-4">
            <div className="text-xs font-semibold uppercase tracking-wide text-zinc-500">Yeni Webhook Ekle</div>
            <div className="grid grid-cols-1 gap-2.5 sm:grid-cols-3">
              <input
                className="input sm:col-span-2"
                placeholder="Kanal adı (örn. #operasyon-onay)"
                value={name}
                onChange={(e) => setName(e.target.value)}
                required
              />
              <select
                className="select"
                value={provider}
                onChange={(e) => setProvider(e.target.value as "slack" | "generic")}
              >
                <option value="slack">Slack Incoming Webhook</option>
                <option value="generic">Genel JSON Webhook</option>
              </select>
            </div>

            <input
              className="input w-full"
              type="url"
              placeholder="https://hooks.slack.com/services/T000/B000/XXXX"
              value={url}
              onChange={(e) => setUrl(e.target.value)}
              required
            />

            <div className="flex flex-wrap gap-3 pt-1">
              {EVENT_OPTIONS.map((ev) => (
                <label key={ev.id} className="flex items-center gap-1.5 text-xs text-zinc-700">
                  <input
                    type="checkbox"
                    checked={events.includes(ev.id)}
                    onChange={() => toggleEvent(ev.id)}
                  />
                  {ev.label}
                </label>
              ))}
            </div>

            {formError && <p className="text-xs text-red-600">{formError}</p>}

            <div className="flex justify-end">
              <Button type="submit" size="sm" variant="primary" disabled={busy || !url.trim() || events.length === 0}>
                <Plus size={14} /> Webhook Ekle
              </Button>
            </div>
          </form>

          {testBanner && (
            <div className="rounded-lg border border-zinc-200 bg-zinc-50 px-3 py-2 text-xs text-zinc-800">
              {testBanner}
            </div>
          )}

          {error && <p className="text-sm text-red-600">{error.message}</p>}
          {!data && !error && <Spinner label="Webhook kayıtları yükleniyor..." />}

          {data && data.webhooks.length === 0 && (
            <div className="rounded-xl border border-dashed border-zinc-200 p-6 text-center text-xs text-zinc-500">
              <Bell size={20} className="mx-auto mb-2 text-zinc-400" />
              Henüz proje bazlı Slack/Webhook tanımlanmamış. Ajan çıktısı onaya düştüğünde veya güvenlik engeli tetiklendiğinde otomatik bildirim almak için yukarıdan ekleyin.
            </div>
          )}

          {data && data.webhooks.length > 0 && (
            <ul className="space-y-3">
              {data.webhooks.map((w) => (
                <li key={w.id} className="rounded-xl border border-zinc-200 bg-white p-3.5 text-xs">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div className="flex items-center gap-2">
                      <span className="font-semibold text-zinc-900">{w.name}</span>
                      <span className="rounded bg-zinc-100 px-1.5 py-0.5 text-[10px] font-medium uppercase text-zinc-600">
                        {w.provider}
                      </span>
                      <span
                        className={cx(
                          "rounded-full px-2 py-0.5 text-[10px] font-medium",
                          w.active ? "bg-emerald-100 text-emerald-800" : "bg-zinc-100 text-zinc-500",
                        )}
                      >
                        {w.active ? "Aktif" : "Pasif"}
                      </span>
                    </div>
                    <div className="flex items-center gap-1.5">
                      <Button
                        size="sm"
                        variant="secondary"
                        disabled={testingId === w.id}
                        onClick={() => sendTest(w.id)}
                      >
                        <Send size={12} /> {testingId === w.id ? "Gönderiliyor..." : "Test Gönder"}
                      </Button>
                      <Button size="sm" variant="ghost" onClick={() => toggleActive(w)}>
                        {w.active ? "Duraklat" : "Aktifleştir"}
                      </Button>
                      <button
                        onClick={() => remove(w.id)}
                        className="rounded p-1 text-zinc-400 hover:bg-red-50 hover:text-red-600"
                        aria-label="Sil"
                      >
                        <Trash2 size={14} />
                      </button>
                    </div>
                  </div>
                  <div className="mt-1 truncate font-mono text-[11px] text-zinc-500">{w.url}</div>
                  <div className="mt-2 flex flex-wrap gap-1">
                    {w.events.map((ev) => (
                      <span key={ev} className="rounded border border-zinc-200 bg-zinc-50 px-1.5 py-0.5 text-[10px] text-zinc-600">
                        {ev}
                      </span>
                    ))}
                  </div>
                  {w.deliveries.length > 0 && (
                    <div className="mt-2.5 border-t border-zinc-100 pt-2">
                      <div className="mb-1 text-[10px] font-semibold uppercase text-zinc-400">Son teslimatlar</div>
                      <ul className="space-y-1">
                        {w.deliveries.slice(0, 3).map((d) => (
                          <li key={d.id} className="flex items-center justify-between gap-2 text-[11px] text-zinc-600">
                            <span className="flex items-center gap-1 truncate">
                              {d.success ? (
                                <CheckCircle2 size={12} className="shrink-0 text-emerald-600" />
                              ) : (
                                <XCircle size={12} className="shrink-0 text-red-600" />
                              )}
                              <span className="font-medium">{d.event}</span>
                              <span className="truncate text-zinc-400">{d.error || `HTTP ${d.status_code ?? 200}`}</span>
                            </span>
                            <span className="shrink-0 text-[10px] text-zinc-400">{formatDateTime(d.delivered_at)}</span>
                          </li>
                        ))}
                      </ul>
                    </div>
                  )}
                </li>
              ))}
            </ul>
          )}
        </div>
      </div>
    </div>
  );
}
