"use client";

import Link from "next/link";
import { AlertTriangle, BarChart3, Bot, Clock, ShieldCheck, Users, Zap } from "lucide-react";
import { useApi } from "@/lib/hooks";
import type { User } from "@/lib/types";
import { Avatar, ProgressBar, Spinner, cx } from "@/components/ui";

type MemberWorkload = {
  user: User & { skills: string[] };
  open_tasks: number;
  overdue_tasks: number;
  completed_tasks: number;
  awaiting_review_tasks: number;
  explicit_open_hours: number;
  estimated_open_hours: number;
  capacity_percent: number;
  agent_assisted_tasks: number;
  load_level: "balanced" | "busy" | "overloaded";
};

type AnalyticsData = {
  summary: {
    total_open_tasks: number;
    total_overdue_tasks: number;
    unassigned_open_tasks: number;
    overloaded_members: number;
    estimated_hours_saved: number;
    estimated_minutes_saved: number;
  };
  ai_savings: {
    total_runs: number;
    approved_outputs: number;
    repeatable_runs: number;
    light_runs: number;
    deep_runs: number;
    blocked_runs: number;
    handoff_runs: number;
    zero_token_runs: number;
    zero_token_rate: number;
    total_cost_usd: number;
    estimated_cost_saved_usd: number;
    agent_tasks: number;
    human_tasks: number;
    agent_share_percent: number;
  };
  members: MemberWorkload[];
  projects: {
    id: number;
    name: string;
    color: string;
    total_tasks: number;
    open_tasks: number;
    overdue_tasks: number;
    agent_tasks: number;
    human_tasks: number;
    estimated_open_hours: number;
    progress_percent: number;
  }[];
};

const LOAD_BADGE = {
  balanced: ["Dengeli", "bg-emerald-100 text-emerald-800", "bg-emerald-500"],
  busy: ["Yoğun", "bg-amber-100 text-amber-800", "bg-amber-500"],
  overloaded: ["Aşırı Yüklü", "bg-red-100 text-red-700", "bg-red-500"],
} as const;

const usd = (v: number) => (v === 0 ? "$0.00" : `$${v.toFixed(v < 0.01 ? 5 : 4)}`);

export function AnalyticsScreen() {
  const { data, error } = useApi<AnalyticsData>("/analytics", { refreshInterval: 15000 });

  if (error) return <div className="p-8 text-sm text-red-600">{error.message}</div>;
  if (!data) {
    return (
      <div className="p-8">
        <Spinner label="Ekip iş yükü ve AI tasarruf analitiği hesaplanıyor..." />
      </div>
    );
  }

  const { summary, ai_savings, members, projects } = data;

  return (
    <div className="mx-auto max-w-6xl px-8 py-10">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <div className="flex items-center gap-2">
            <BarChart3 size={20} className="text-zinc-900" />
            <h1 className="text-2xl font-semibold text-zinc-900">Ekip İş Yükü &amp; AI Tasarruf Analitiği</h1>
          </div>
          <p className="mt-1 text-sm text-zinc-500">
            Üye bazlı kapasite dengesi, gecikme riskleri ve JokerAI hibrit yürütmenin kazandırdığı zaman/maliyet özeti.
          </p>
        </div>
        <Link
          href="/ai-usage"
          className="rounded-lg border border-zinc-200 bg-white px-3 py-1.5 text-xs font-medium text-zinc-700 hover:bg-zinc-50"
        >
          Eval &amp; AI Maliyeti Detayı →
        </Link>
      </div>

      {/* Hero KPI cards */}
      <div className="mt-6 grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <div className="rounded-xl border border-lime-200 bg-lime-50/50 p-4">
          <div className="flex items-center justify-between text-xs text-lime-900">
            <span>AI ile Kurtarılan Süre</span>
            <Clock size={14} className="text-lime-700" />
          </div>
          <div className="mt-1 text-2xl font-semibold text-zinc-900">{summary.estimated_hours_saved} saat</div>
          <div className="mt-1 text-[11px] text-lime-900/75">
            {summary.estimated_minutes_saved} dk · {ai_savings.approved_outputs} onaylı çıktı
          </div>
        </div>

        <div className="rounded-xl border border-emerald-200 bg-emerald-50/40 p-4">
          <div className="flex items-center justify-between text-xs text-emerald-900">
            <span>0 Token Tasarruf Oranı</span>
            <Zap size={14} className="text-emerald-700" />
          </div>
          <div className="mt-1 text-2xl font-semibold text-emerald-950">%{ai_savings.zero_token_rate}</div>
          <div className="mt-1 text-[11px] text-emerald-800">
            {ai_savings.zero_token_runs}/{ai_savings.total_runs} işlem LLM&apos;e gitmedi · Tahmini tasarruf:{" "}
            {usd(ai_savings.estimated_cost_saved_usd)}
          </div>
        </div>

        <div className="rounded-xl border border-zinc-200 bg-white p-4">
          <div className="flex items-center justify-between text-xs text-zinc-500">
            <span>Ajan / İnsan Görev Payı</span>
            <Bot size={14} className="text-zinc-500" />
          </div>
          <div className="mt-1 text-2xl font-semibold text-zinc-900">%{ai_savings.agent_share_percent} Ajan</div>
          <div className="mt-1 text-[11px] text-zinc-500">
            {ai_savings.agent_tasks} ajan görevi · {ai_savings.human_tasks} insan görevi
          </div>
        </div>

        <div
          className={cx(
            "rounded-xl border p-4",
            summary.overloaded_members > 0 || summary.total_overdue_tasks > 0
              ? "border-amber-200 bg-amber-50/50"
              : "border-zinc-200 bg-white",
          )}
        >
          <div className="flex items-center justify-between text-xs text-zinc-600">
            <span>Kapasite &amp; Gecikme Riski</span>
            <AlertTriangle
              size={14}
              className={summary.overloaded_members > 0 ? "text-red-600" : "text-amber-600"}
            />
          </div>
          <div className="mt-1 text-2xl font-semibold text-zinc-900">
            {summary.total_overdue_tasks} gecikmiş
          </div>
          <div className="mt-1 text-[11px] text-zinc-600">
            {summary.overloaded_members} aşırı yüklü üye · {summary.unassigned_open_tasks} atanmamış iş
          </div>
        </div>
      </div>

      {/* Hybrid savings strip */}
      <div className="mt-5 grid grid-cols-2 gap-3 rounded-xl border border-zinc-200 bg-white p-4 text-xs sm:grid-cols-5">
        <div>
          <div className="text-zinc-400">Tekrarlanabilir (0 Token)</div>
          <div className="mt-0.5 text-base font-semibold text-emerald-700">{ai_savings.repeatable_runs}</div>
        </div>
        <div>
          <div className="text-zinc-400">Hafif Üretim (HF)</div>
          <div className="mt-0.5 text-base font-semibold text-sky-700">{ai_savings.light_runs}</div>
        </div>
        <div>
          <div className="text-zinc-400">Yoğun Üretim (OpenAI)</div>
          <div className="mt-0.5 text-base font-semibold text-purple-700">{ai_savings.deep_runs}</div>
        </div>
        <div>
          <div className="text-zinc-400">Güvenlik Engeli</div>
          <div className="mt-0.5 flex items-center gap-1 text-base font-semibold text-red-700">
            <ShieldCheck size={14} /> {ai_savings.blocked_runs}
          </div>
        </div>
        <div>
          <div className="text-zinc-400">Gerçekleşen Maliyet</div>
          <div className="mt-0.5 text-base font-semibold text-zinc-900">{usd(ai_savings.total_cost_usd)}</div>
        </div>
      </div>

      {/* Team workload table */}
      <div className="mt-8">
        <div className="mb-2 flex items-center gap-2">
          <Users size={16} className="text-zinc-600" />
          <h2 className="text-sm font-semibold text-zinc-800">Ekip Üyesi Bazlı İş Yükü &amp; Kapasite</h2>
        </div>
        <div className="overflow-x-auto rounded-xl border border-zinc-200 bg-white">
          <table className="w-full text-sm">
            <thead className="bg-zinc-50 text-left text-xs text-zinc-500">
              <tr>
                <th className="px-4 py-2.5 font-medium">Üye</th>
                <th className="px-4 py-2.5 font-medium">Durum</th>
                <th className="px-4 py-2.5 font-medium">Açık / Gecikmiş</th>
                <th className="px-4 py-2.5 font-medium">Tahmini Efor</th>
                <th className="px-4 py-2.5 font-medium">Haftalık Kapasite (32s)</th>
                <th className="px-4 py-2.5 font-medium">Ajan Destekli</th>
                <th className="px-4 py-2.5 font-medium">Tamamlanan</th>
              </tr>
            </thead>
            <tbody>
              {members.map((m) => {
                const [loadLabel, badgeCls, barCls] = LOAD_BADGE[m.load_level];
                return (
                  <tr key={m.user.id} className="border-t border-zinc-100">
                    <td className="px-4 py-3">
                      <div className="flex items-center gap-2.5">
                        <Avatar user={m.user} size={28} />
                        <div>
                          <div className="font-medium text-zinc-900">{m.user.name}</div>
                          <div className="text-xs text-zinc-400">
                            {m.user.title ?? m.user.team ?? "Ekip üyesi"}
                          </div>
                        </div>
                      </div>
                    </td>
                    <td className="px-4 py-3">
                      <span className={cx("rounded-full px-2 py-0.5 text-[11px] font-semibold", badgeCls)}>
                        {loadLabel}
                      </span>
                    </td>
                    <td className="px-4 py-3">
                      <span className="font-medium text-zinc-800">{m.open_tasks}</span>
                      {m.overdue_tasks > 0 && (
                        <span className="ml-1.5 rounded bg-red-100 px-1.5 py-0.5 text-[11px] font-medium text-red-700">
                          {m.overdue_tasks} gecikmiş
                        </span>
                      )}
                    </td>
                    <td className="px-4 py-3 text-zinc-700">{m.estimated_open_hours} saat</td>
                    <td className="px-4 py-3">
                      <div className="flex items-center gap-2">
                        <div className="h-2 w-28 overflow-hidden rounded-full bg-zinc-100">
                          <div
                            className={cx("h-full rounded-full transition-all", barCls)}
                            style={{ width: `${m.capacity_percent}%` }}
                          />
                        </div>
                        <span className="text-xs text-zinc-500">%{m.capacity_percent}</span>
                      </div>
                    </td>
                    <td className="px-4 py-3 text-zinc-700">{m.agent_assisted_tasks}</td>
                    <td className="px-4 py-3 text-zinc-500">{m.completed_tasks}</td>
                  </tr>
                );
              })}
              {members.length === 0 && (
                <tr>
                  <td colSpan={7} className="px-4 py-8 text-center text-zinc-400">
                    Görüntülenecek ekip verisi yok.
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Project workload summary */}
      <div className="mt-8">
        <h2 className="mb-2 text-sm font-semibold text-zinc-800">Proje Bazlı İş Yükü &amp; Ajan Dağılımı</h2>
        <div className="grid grid-cols-1 gap-3 md:grid-cols-2 lg:grid-cols-3">
          {projects.map((p) => (
            <Link
              key={p.id}
              href={`/projects/${p.id}`}
              className="block rounded-xl border border-zinc-200 bg-white p-4 transition hover:border-zinc-300 hover:shadow-sm"
            >
              <div className="flex items-center gap-2">
                <span className="h-3 w-3 shrink-0 rounded-sm" style={{ backgroundColor: p.color }} />
                <span className="truncate font-medium text-zinc-900">{p.name}</span>
              </div>
              <div className="mt-3">
                <div className="mb-1 flex justify-between text-xs text-zinc-500">
                  <span>İlerleme</span>
                  <span>%{p.progress_percent}</span>
                </div>
                <ProgressBar percent={p.progress_percent} />
              </div>
              <div className="mt-3 flex flex-wrap items-center justify-between gap-2 text-xs text-zinc-600">
                <span>
                  {p.open_tasks} açık{" "}
                  {p.overdue_tasks > 0 && <span className="text-red-600">({p.overdue_tasks} gecikmiş)</span>}
                </span>
                <span>
                  {p.agent_tasks} ajan · {p.human_tasks} insan
                </span>
                <span className="text-zinc-400">{p.estimated_open_hours}s</span>
              </div>
            </Link>
          ))}
        </div>
      </div>
    </div>
  );
}
