"use client";

import { useState } from "react";
import { Bot, Clock, Link2, Sparkles, Trash2, User as UserIcon, Wand2, X } from "lucide-react";
import { api } from "@/lib/api";
import { AGENT_KIND_LABEL, PRIORITY_LABEL } from "@/lib/format";
import type { BreakdownTask, EffortSize, Priority, ProjectDetail } from "@/lib/types";
import { Button, Spinner, cx } from "../ui";

const SAMPLES = [
  {
    label: "Haftalık Ar-Ge Toplantı Özeti",
    text: `Haftalık Ar-Ge senkronizasyon toplantısı notları:
- Acil: Son 2 haftadaki Edge AI INT8 model gecikme ve F1 benchmark verilerinin analizini çıkaralım, kök nedenleri tablo yapalım.
- Analize göre 72 saatlik termal oda stres testi uygulama planı taslağı hazırlansın.
- Test laboratuvarı osiloskop kalibrasyonu ve fiziksel sensör montaj kurulumu yapılmalı.
- Yeni 2 kHz örnekleme frekansını anlatan pilot iş ortakları teknik duyuru e-postası hazırlansın.
- Prototipe geçiş öncesi standart laboratuvar kontrol listesi çıkarılsın.`,
  },
  {
    label: "Pilot İş Ortağı & Hibe Talebi",
    text: `Pilot sanayi ortağı (Ege Otomasyon) & TÜBİTAK talebi:
1. Sensör anomali alarmlarının kendi SCADA sistemlerine anlık düşmesi için webhook API entegrasyon spesifikasyonu istiyorlar (kritik).
2. Ortak fikri mülkiyet (IP) ve lisans maddeleri için hukuki sözleşme onayı ve üniversite ortak toplantısı yapılması gerekiyor.
3. Pilot saha mühendisleri için prototip v2 kalibrasyon eğitim notu ve teknik bilgilendirme metni hazırlanmalı.`,
  },
];

const EFFORT_OPTIONS: EffortSize[] = ["XS", "S", "M", "L", "XL"];
const EFFORT_HOURS: Record<EffortSize, number> = { XS: 0.5, S: 2, M: 4, L: 8, XL: 16 };

export function BreakdownDialog({
  project,
  onClose,
  onApplied,
}: {
  project: ProjectDetail;
  onClose: () => void;
  onApplied: (updated: ProjectDetail, meta: { created_count: number; started_agents: number }) => void;
}) {
  const [sourceText, setSourceText] = useState("");
  const [summary, setSummary] = useState<string | null>(null);
  const [tasks, setTasks] = useState<BreakdownTask[]>([]);
  const [autoStartAgents, setAutoStartAgents] = useState(true);
  const [busy, setBusy] = useState(false);
  const [applying, setApplying] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function runPreview() {
    if (sourceText.trim().length < 10) return;
    setBusy(true);
    setError(null);
    try {
      const res = await api<{ breakdown: { summary: string; tasks: BreakdownTask[] } }>(
        `/projects/${project.id}/breakdown/preview`,
        { method: "POST", body: { source_text: sourceText } },
      );
      setSummary(res.breakdown.summary);
      setTasks(res.breakdown.tasks);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Parçalama başarısız oldu");
    } finally {
      setBusy(false);
    }
  }

  function updateTask(index: number, patch: Partial<BreakdownTask>) {
    setTasks((prev) => prev.map((t, i) => (i === index ? { ...t, ...patch } : t)));
  }

  function removeTask(index: number) {
    setTasks((prev) => {
      const removedRef = prev[index]?.ref;
      return prev
        .filter((_, i) => i !== index)
        .map((t) => (t.depends_on === removedRef ? { ...t, depends_on: null } : t));
    });
  }

  async function commit() {
    if (tasks.length === 0) return;
    setApplying(true);
    setError(null);
    try {
      const res = await api<{ created_count: number; started_agents: number; project: ProjectDetail }>(
        `/projects/${project.id}/breakdown/apply`,
        { method: "POST", body: { tasks, auto_start_agents: autoStartAgents } },
      );
      onApplied(res.project, { created_count: res.created_count, started_agents: res.started_agents });
      onClose();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Kartlar oluşturulamadı");
    } finally {
      setApplying(false);
    }
  }

  const agentCount = tasks.filter((t) => t.agent_executable).length;
  const humanCount = tasks.length - agentCount;
  const totalHours = tasks.reduce((acc, t) => acc + (Number(t.estimated_hours) || 0), 0);

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/35 p-4" onClick={onClose}>
      <div
        onClick={(e) => e.stopPropagation()}
        className="flex max-h-[90vh] w-full max-w-4xl flex-col overflow-hidden rounded-2xl border border-zinc-200 bg-white shadow-2xl"
      >
        <div className="flex items-center justify-between border-b border-zinc-200 bg-zinc-900 px-5 py-3.5 text-white">
          <div className="flex items-center gap-2">
            <Wand2 size={17} className="text-lime-400" />
            <h2 className="text-sm font-semibold">Tek Tıkla Görev Parçalama (Toplantı Özeti / Müşteri Talebi)</h2>
          </div>
          <button onClick={onClose} className="rounded p-1 text-zinc-400 hover:bg-white/10 hover:text-white" aria-label="Kapat">
            <X size={18} />
          </button>
        </div>

        <div className="flex-1 space-y-4 overflow-y-auto p-5">
          {tasks.length === 0 ? (
            <>
              <p className="text-sm text-zinc-600">
                Dağınık bir toplantı özetini, e-posta zincirini veya müşteri talebini yapıştırın. JokerAI güvenlik taramasından geçirir, bağımlılık sırasına göre kartlara böler, efor/öncelik atar ve her kartı <strong>Ajan</strong> veya <strong>İnsan</strong> olarak etiketler.
              </p>

              <div className="flex flex-wrap gap-2">
                {SAMPLES.map((s) => (
                  <button
                    key={s.label}
                    type="button"
                    onClick={() => setSourceText(s.text)}
                    className="rounded-full border border-zinc-200 bg-zinc-50 px-3 py-1 text-xs font-medium text-zinc-700 hover:border-zinc-400 hover:bg-zinc-100"
                  >
                    Örnek yükle: {s.label}
                  </button>
                ))}
              </div>

              <textarea
                className="textarea min-h-44 w-full font-sans text-sm"
                placeholder="Toplantı notlarını veya müşteri talebini buraya yapıştırın..."
                value={sourceText}
                onChange={(e) => setSourceText(e.target.value)}
              />

              {error && (
                <div className="rounded-lg border border-red-200 bg-red-50 px-3 py-2 text-xs text-red-800">{error}</div>
              )}

              {busy && <Spinner label="Metin analiz ediliyor, bağımlılıklar ve Ajan/İnsan etiketleri çıkarılıyor..." />}

              <div className="flex justify-end gap-2">
                <Button variant="ghost" size="sm" onClick={onClose}>
                  Vazgeç
                </Button>
                <Button variant="agent" size="sm" disabled={busy || sourceText.trim().length < 10} onClick={runPreview}>
                  <Sparkles size={14} /> Analiz Et ve Kartları Önizle
                </Button>
              </div>
            </>
          ) : (
            <>
              <div className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-zinc-200 bg-zinc-50 px-4 py-3 text-xs">
                <div>
                  <div className="font-semibold text-zinc-900">{summary}</div>
                  <div className="mt-1 flex flex-wrap gap-3 text-zinc-600">
                    <span>
                      Toplam: <strong>{tasks.length} kart</strong>
                    </span>
                    <span className="text-lime-800">
                      Ajan: <strong>{agentCount}</strong>
                    </span>
                    <span className="text-sky-800">
                      İnsan: <strong>{humanCount}</strong>
                    </span>
                    <span>
                      Tahmini efor: <strong>{totalHours.toFixed(1)} saat</strong>
                    </span>
                  </div>
                </div>
                <Button size="sm" variant="secondary" onClick={() => setTasks([])}>
                  Metni Düzenle
                </Button>
              </div>

              {error && (
                <div className="rounded-lg border border-red-200 bg-red-50 px-3 py-2 text-xs text-red-800">{error}</div>
              )}

              <ul className="space-y-2.5">
                {tasks.map((t, idx) => {
                  const depIdx = t.depends_on ? tasks.findIndex((x) => x.ref === t.depends_on) : -1;
                  return (
                    <li key={t.ref} className="rounded-xl border border-zinc-200 bg-white p-3.5 text-xs">
                      <div className="flex items-start gap-2.5">
                        <span className="mt-1 flex h-5 w-5 shrink-0 items-center justify-center rounded-full bg-zinc-900 text-[10px] font-semibold text-white">
                          {idx + 1}
                        </span>
                        <div className="min-w-0 flex-1 space-y-2">
                          <div className="flex flex-wrap items-center gap-2">
                            <input
                              className="input h-8 flex-1 font-medium text-zinc-900"
                              value={t.title}
                              onChange={(e) => updateTask(idx, { title: e.target.value })}
                            />
                            <button
                              type="button"
                              onClick={() =>
                                updateTask(idx, {
                                  agent_executable: !t.agent_executable,
                                  agent_kind: !t.agent_executable ? t.agent_kind ?? "draft" : null,
                                })
                              }
                              className={cx(
                                "inline-flex items-center gap-1 rounded-full border px-2.5 py-1 text-[11px] font-semibold",
                                t.agent_executable
                                  ? "border-zinc-900 bg-zinc-900 text-lime-400"
                                  : "border-sky-200 bg-sky-50 text-sky-800",
                              )}
                            >
                              {t.agent_executable ? <Bot size={12} /> : <UserIcon size={12} />}
                              {t.agent_executable ? "Ajan Yapabilir" : "İnsan Görevi"}
                            </button>
                            <button
                              type="button"
                              onClick={() => removeTask(idx)}
                              className="rounded p-1 text-zinc-400 hover:bg-red-50 hover:text-red-600"
                              aria-label="Kartı çıkar"
                            >
                              <Trash2 size={14} />
                            </button>
                          </div>

                          <p className="text-[11px] text-zinc-500">{t.executor_rationale}</p>

                          <div className="flex flex-wrap items-center gap-2 pt-0.5">
                            <select
                              className="select h-7 text-xs"
                              value={t.priority}
                              onChange={(e) => updateTask(idx, { priority: e.target.value as Priority })}
                            >
                              {(Object.keys(PRIORITY_LABEL) as Priority[]).map((p) => (
                                <option key={p} value={p}>
                                  Öncelik: {PRIORITY_LABEL[p]}
                                </option>
                              ))}
                            </select>

                            <select
                              className="select h-7 text-xs"
                              value={t.effort_size}
                              onChange={(e) => {
                                const size = e.target.value as EffortSize;
                                updateTask(idx, { effort_size: size, estimated_hours: EFFORT_HOURS[size] });
                              }}
                            >
                              {EFFORT_OPTIONS.map((sz) => (
                                <option key={sz} value={sz}>
                                  Efor: {sz} ({EFFORT_HOURS[sz]}s)
                                </option>
                              ))}
                            </select>

                            <span className="inline-flex items-center gap-1 rounded bg-zinc-100 px-2 py-1 text-[11px] text-zinc-700">
                              <Clock size={11} /> {t.estimated_hours}s
                            </span>

                            <select
                              className="select h-7 text-xs"
                              value={t.assignee_id ?? ""}
                              onChange={(e) =>
                                updateTask(idx, { assignee_id: e.target.value ? Number(e.target.value) : null })
                              }
                            >
                              <option value="">Atanmamış</option>
                              {project.members.map((m) => (
                                <option key={m.id} value={m.id}>
                                  {m.name}
                                </option>
                              ))}
                            </select>

                            {t.agent_executable && (
                              <select
                                className="select h-7 text-xs"
                                value={t.agent_kind ?? "draft"}
                                onChange={(e) => updateTask(idx, { agent_kind: e.target.value })}
                              >
                                {Object.entries(AGENT_KIND_LABEL).map(([val, lbl]) => (
                                  <option key={val} value={val}>
                                    Tür: {lbl}
                                  </option>
                                ))}
                              </select>
                            )}

                            {depIdx >= 0 && (
                              <span className="inline-flex items-center gap-1 rounded bg-amber-50 px-2 py-1 text-[11px] text-amber-800">
                                <Link2 size={11} /> #{depIdx + 1} bağımlı
                              </span>
                            )}
                          </div>
                        </div>
                      </div>
                    </li>
                  );
                })}
              </ul>
            </>
          )}
        </div>

        {tasks.length > 0 && (
          <div className="flex flex-wrap items-center justify-between gap-3 border-t border-zinc-200 bg-zinc-50 px-5 py-3">
            <label className="flex items-center gap-2 text-xs text-zinc-700">
              <input
                type="checkbox"
                checked={autoStartAgents}
                onChange={(e) => setAutoStartAgents(e.target.checked)}
              />
              Bağımlılığı olmayan ajan kartlarını oluşturur oluşturmaz arka planda başlat
            </label>
            <div className="flex items-center gap-2">
              <Button variant="ghost" size="sm" onClick={onClose}>
                İptal
              </Button>
              <Button variant="agent" size="sm" disabled={applying || tasks.length === 0} onClick={commit}>
                <Sparkles size={14} /> {applying ? "Oluşturuluyor..." : `${tasks.length} Kartı Panoya Oluştur`}
              </Button>
            </div>
          </div>
        )}
      </div>
    </div>
  );
}
