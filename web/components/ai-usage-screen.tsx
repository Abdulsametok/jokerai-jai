"use client";

import { useState } from "react";
import { useApi } from "@/lib/hooks";
import { EXECUTION_MODE_META, formatDateTime } from "@/lib/format";
import type { ExecutionMode } from "@/lib/types";
import { Spinner, cx } from "@/components/ui";
import { EvalReportPanel, RouterSimulatorPanel } from "@/components/eval-report-panel";

type Usage = {
  totals: {
    runs: number;
    failed: number;
    blocked: number;
    repeatable_runs: number;
    handoff_runs: number;
    cost_usd: number;
    approved_outputs: number;
    cost_per_approved_output: number | null;
  };
  by_kind: { kind: string; runs: number; cost_usd: number }[];
  by_mode?: {
    execution_mode: ExecutionMode;
    runs: number;
    tokens_in: number;
    tokens_out: number;
    cost_usd: number;
    avg_duration_ms: number;
  }[];
  recent: {
    id: number;
    kind: string;
    model?: string;
    status: string;
    execution_mode?: ExecutionMode | null;
    decision_reason?: string | null;
    tokens_in?: number;
    tokens_out?: number;
    duration_ms?: number;
    cost_usd: number;
    task: string | null;
    goal: string | null;
    created_at: string;
  }[];
};

const KIND_LABEL: Record<string, string> = {
  plan: "Hedef planlama",
  execute: "Görev yürütme",
  revise: "Revizyon",
  next_step: "Sonraki adım brifi",
  breakdown: "Görev parçalama",
  status_update: "Durum özeti",
};

const usd = (v: number) => (v === 0 ? "$0.00" : `$${v.toFixed(v < 0.01 ? 5 : 4)}`);
const num = (v: number) => v.toLocaleString("tr-TR");

export function AiUsageScreen() {
  const [tab, setTab] = useState<"usage" | "eval" | "simulator">("usage");
  const { data } = useApi<Usage>("/ai/usage", { refreshInterval: 15000 });
  if (!data) return <div className="p-8"><Spinner label="Yükleniyor..." /></div>;

  const { totals } = data;
  const byMode = data.by_mode ?? [];
  const cards = [
    { label: "Toplam maliyet", value: usd(totals.cost_usd) },
    {
      label: "Onaylanan çıktı başına maliyet",
      value: totals.cost_per_approved_output !== null ? usd(totals.cost_per_approved_output) : "-",
    },
    { label: "Onaylanan ajan çıktısı", value: num(totals.approved_outputs) },
    { label: "Tekrarlanabilir (0 token)", value: num(totals.repeatable_runs ?? 0) },
    { label: "Güvenlik engeli / İnsan devri", value: `${num(totals.blocked ?? 0)} / ${num(totals.handoff_runs ?? 0)}` },
  ];

  const tabs: { id: "usage" | "eval" | "simulator"; label: string }[] = [
    { id: "usage", label: "Maliyet & Yönlendirme" },
    { id: "eval", label: "Eval & Doğruluk Raporu" },
    { id: "simulator", label: "Canlı Kalkan Testi (Dry-Run)" },
  ];

  return (
    <div className="mx-auto max-w-5xl px-8 py-10">
      <h1 className="text-2xl font-semibold text-zinc-900">AI maliyeti &amp; yönlendirme</h1>
      <p className="mt-1 text-sm text-zinc-500">
        JokerAI hibrit karar motorunun maliyet, tekrar kullanım, güvenlik engeli, eval ölçümü ve canlı simülasyon paneli.
      </p>

      <div className="mt-5 flex flex-wrap gap-2 border-b border-zinc-200 pb-3">
        {tabs.map((t) => (
          <button
            key={t.id}
            type="button"
            onClick={() => setTab(t.id)}
            className={cx(
              "rounded-lg px-3 py-1.5 text-sm font-medium transition",
              tab === t.id
                ? "bg-zinc-900 text-white"
                : "bg-zinc-100 text-zinc-600 hover:bg-zinc-200 hover:text-zinc-900",
            )}
          >
            {t.label}
          </button>
        ))}
      </div>

      {tab === "eval" && (
        <div className="mt-6">
          <EvalReportPanel />
        </div>
      )}

      {tab === "simulator" && (
        <div className="mt-6">
          <RouterSimulatorPanel />
        </div>
      )}

      {tab === "usage" && (
        <>
          <div className="mt-6 grid grid-cols-1 gap-3 sm:grid-cols-3 lg:grid-cols-5">
            {cards.map((card) => (
              <div key={card.label} className="rounded-xl border border-zinc-200 bg-white p-4">
                <div className="text-xs text-zinc-500">{card.label}</div>
                <div className="mt-1 text-xl font-semibold text-zinc-900">{card.value}</div>
              </div>
            ))}
          </div>

      <h2 className="mb-2 mt-8 text-sm font-semibold text-zinc-700">Hibrit karar moduna göre</h2>
      <div className="overflow-x-auto rounded-xl border border-zinc-200 bg-white">
        <table className="w-full text-sm">
          <thead className="bg-zinc-50 text-left text-xs text-zinc-500">
            <tr>
              <th className="px-4 py-2 font-medium">Karar Modu</th>
              <th className="px-4 py-2 font-medium">İşlem</th>
              <th className="px-4 py-2 font-medium">Token</th>
              <th className="px-4 py-2 font-medium">Ort. Süre</th>
              <th className="px-4 py-2 font-medium">Maliyet</th>
            </tr>
          </thead>
          <tbody>
            {byMode.map((row) => {
              const meta = EXECUTION_MODE_META[row.execution_mode];
              return (
                <tr key={row.execution_mode} className="border-t border-zinc-100">
                  <td className="px-4 py-2">
                    <span
                      className={cx(
                        "inline-block rounded-full border px-2 py-0.5 text-xs font-medium",
                        meta ? meta.badgeClass : "border-zinc-200 bg-zinc-100 text-zinc-700",
                      )}
                    >
                      {meta ? meta.label : row.execution_mode}
                    </span>
                  </td>
                  <td className="px-4 py-2">{num(row.runs)}</td>
                  <td className="px-4 py-2">{num(row.tokens_in + row.tokens_out)}</td>
                  <td className="px-4 py-2">{num(row.avg_duration_ms)} ms</td>
                  <td className="px-4 py-2">{usd(row.cost_usd)}</td>
                </tr>
              );
            })}
            {byMode.length === 0 && (
              <tr>
                <td colSpan={5} className="px-4 py-6 text-center text-zinc-400">
                  Henüz hibrit yönlendirme kaydı yok.
                </td>
              </tr>
            )}
          </tbody>
        </table>
      </div>

      <h2 className="mb-2 mt-8 text-sm font-semibold text-zinc-700">İş türüne göre</h2>
      <div className="overflow-x-auto rounded-xl border border-zinc-200 bg-white">
        <table className="w-full text-sm">
          <thead className="bg-zinc-50 text-left text-xs text-zinc-500">
            <tr>
              <th className="px-4 py-2 font-medium">Tür</th>
              <th className="px-4 py-2 font-medium">İşlem</th>
              <th className="px-4 py-2 font-medium">Maliyet</th>
            </tr>
          </thead>
          <tbody>
            {data.by_kind.map((row) => (
              <tr key={row.kind} className="border-t border-zinc-100">
                <td className="px-4 py-2">{KIND_LABEL[row.kind] ?? row.kind}</td>
                <td className="px-4 py-2">{num(row.runs)}</td>
                <td className="px-4 py-2">{usd(row.cost_usd)}</td>
              </tr>
            ))}
            {data.by_kind.length === 0 && (
              <tr>
                <td colSpan={3} className="px-4 py-6 text-center text-zinc-400">Henüz ajan işlemi yok.</td>
              </tr>
            )}
          </tbody>
        </table>
      </div>

      <h2 className="mb-2 mt-8 text-sm font-semibold text-zinc-700">Son işlemler</h2>
      <ul className="divide-y divide-zinc-100 rounded-xl border border-zinc-200 bg-white text-sm">
        {data.recent.map((run) => {
          const meta = run.execution_mode ? EXECUTION_MODE_META[run.execution_mode] : null;
          return (
            <li key={run.id} className="flex items-start justify-between gap-4 px-4 py-3">
              <div className="min-w-0 flex-1">
                <div className="flex flex-wrap items-center gap-2">
                  <span className="truncate font-medium text-zinc-800">
                    {KIND_LABEL[run.kind] ?? run.kind}: {run.task ?? run.goal ?? "-"}
                  </span>
                  {meta && (
                    <span className={cx("rounded-full border px-2 py-0.5 text-[10px] font-medium", meta.badgeClass)}>
                      {meta.label}
                    </span>
                  )}
                </div>
                {run.decision_reason && (
                  <p className="mt-1 line-clamp-2 text-xs text-zinc-600">{run.decision_reason}</p>
                )}
                <div className="mt-1 text-xs text-zinc-400">
                  {formatDateTime(run.created_at)}
                  {run.model ? ` · ${run.model}` : ""}
                  {typeof run.duration_ms === "number" ? ` · ${num(run.duration_ms)} ms` : ""}
                </div>
              </div>
              <div
                className={cx(
                  "shrink-0 text-xs font-medium",
                  run.status === "ok"
                    ? "text-zinc-700"
                    : run.status === "blocked"
                      ? "text-red-700"
                      : "text-red-600",
                )}
              >
                {run.status === "ok" ? usd(run.cost_usd) : run.status === "blocked" ? "engellendi" : "hata"}
              </div>
            </li>
          );
        })}
      </ul>
        </>
      )}
    </div>
  );
}
