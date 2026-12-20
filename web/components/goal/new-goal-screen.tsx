"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { GitBranch, Sparkles } from "lucide-react";
import { api, ApiError } from "@/lib/api";
import { useApi } from "@/lib/hooks";
import { formatDateTime } from "@/lib/format";
import type { Goal, ProjectSummary } from "@/lib/types";
import { AgentAvatar, Button } from "@/components/ui";
import { useSession } from "@/components/session";
import { GithubDialog } from "@/components/project/github-dialog";

const EXAMPLES = [
  "Edge AI anomali tespit modelinde INT8 kuantizasyon ile çıkarım gecikmesini %35 azalt",
  "TÜBİTAK 1501 Ar-Ge projesi için 6 aylık teknik ilerleme ve prototip doğrulama paketi hazırla",
  "Sensör telemetri platformunda yanlış pozitif (false-positive) alarm oranını çeyrek sonuna kadar %25 düşür",
];

const STATUS_LABEL: Record<Goal["status"], string> = {
  planning: "Planlanıyor",
  planned: "Onayını bekliyor",
  accepted: "Projeye dönüştü",
  failed: "Başarısız",
};

export function NewGoalScreen() {
  const router = useRouter();
  const { me, refresh: refreshSession } = useSession();
  const { data } = useApi<{ goals: Goal[] }>("/goals");
  const { data: projectsData } = useApi<{ projects: ProjectSummary[] }>("/projects");
  const [title, setTitle] = useState("");
  const [context, setContext] = useState("");
  const [deadline, setDeadline] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [showGithub, setShowGithub] = useState(false);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    if (title.trim().length < 10) {
      setError("Hedefi en az bir cümleyle anlat.");
      return;
    }
    setBusy(true);
    setError(null);
    try {
      const res = await api<{ goal: Goal }>("/goals", {
        method: "POST",
        body: { goal: { title: title.trim(), context: context.trim() || null, deadline: deadline || null } },
      });
      router.push(`/goals/${res.goal.id}`);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : "Hedef gönderilemedi");
      setBusy(false);
    }
  }

  return (
    <div className="mx-auto max-w-3xl px-8 py-10">
      <div className="flex items-center gap-3">
        <AgentAvatar size={36} />
        <div>
          <h1 className="text-2xl font-semibold text-zinc-900">Hedef ver, JokerAI yürütsün</h1>
          <p className="text-sm text-zinc-500">
            Ajan hedefi görevlere böler, ekibin yeteneğine ve iş yüküne göre atar, kendi yapabileceği işleri hemen
            yürütür. Sen yalnızca onaylarsın.
          </p>
        </div>
      </div>

      {!me.github_connected ? (
        <div className="mt-6 rounded-2xl border border-zinc-200 bg-zinc-900 p-5 text-white shadow-sm">
          <p className="text-sm leading-relaxed text-zinc-100">
            Bir yazılım projesiyle ilgili plan kuracaksanız eğer lütfen GitHub&apos;ınızı bağlayın ve gerisini
            JokerAI&apos;a bırakın.
          </p>
          <div className="mt-3">
            <Button type="button" variant="agent" size="sm" onClick={() => setShowGithub(true)}>
              <GitBranch size={14} /> GitHub Bağla
            </Button>
          </div>
        </div>
      ) : (
        <div className="mt-6 flex flex-wrap items-center justify-between gap-2 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-2.5 text-xs text-emerald-900">
          <span className="inline-flex items-center gap-2 font-medium">
            <span className="h-2 w-2 rounded-full bg-emerald-500" />
            <GitBranch size={14} className="text-emerald-700" />
            GitHub: Bağlı (@{me.github_username}) — repolarınıza erişim yetkisi aktif.
          </span>
          <button
            type="button"
            onClick={() => setShowGithub(true)}
            className="font-semibold text-emerald-800 underline-offset-2 hover:underline"
          >
            Repolarımı Yönet
          </button>
        </div>
      )}

      <form onSubmit={submit} className="mt-6 space-y-4 rounded-2xl border border-zinc-200 bg-white p-6 shadow-sm">
        <div>
          <label className="mb-1 block text-sm font-medium text-zinc-700" htmlFor="goal-title">
            Hedef
          </label>
          <textarea
            id="goal-title"
            className="textarea min-h-24"
            placeholder="Örn. Q2'de Edge AI sensör prototipinde çıkarım gecikmesini %30 azalt"
            value={title}
            onChange={(e) => setTitle(e.target.value)}
            maxLength={500}
          />
          <div className="mt-2 flex flex-wrap gap-2">
            {EXAMPLES.map((example) => (
              <button
                key={example}
                type="button"
                onClick={() => setTitle(example)}
                className="rounded-full border border-zinc-200 px-3 py-1 text-xs text-zinc-600 hover:border-lime-400 hover:bg-lime-50"
              >
                {example}
              </button>
            ))}
          </div>
        </div>
        <div>
          <label className="mb-1 block text-sm font-medium text-zinc-700" htmlFor="goal-context">
            Bağlam <span className="font-normal text-zinc-400">(isteğe bağlı)</span>
          </label>
          <textarea
            id="goal-context"
            className="textarea min-h-20"
            placeholder="Bütçe, kısıtlar, paydaşlar, mevcut durum..."
            value={context}
            onChange={(e) => setContext(e.target.value)}
            maxLength={2000}
          />
        </div>
        <div className="flex flex-wrap items-end justify-between gap-4">
          <div>
            <label className="mb-1 block text-sm font-medium text-zinc-700" htmlFor="goal-deadline">
              Son tarih <span className="font-normal text-zinc-400">(isteğe bağlı)</span>
            </label>
            <input
              id="goal-deadline"
              type="date"
              className="input w-48"
              value={deadline}
              onChange={(e) => setDeadline(e.target.value)}
            />
          </div>
          <Button type="submit" variant="agent" disabled={busy}>
            <Sparkles size={16} />
            {busy ? "Gönderiliyor..." : "Planı çıkar"}
          </Button>
        </div>
        {error && <p className="text-sm text-red-600">{error}</p>}
      </form>

      {data && data.goals.length > 0 && (
        <div className="mt-10">
          <h2 className="mb-3 text-sm font-semibold uppercase tracking-wide text-zinc-500">Önceki hedeflerin</h2>
          <ul className="divide-y divide-zinc-100 rounded-xl border border-zinc-200 bg-white">
            {data.goals.map((goal) => (
              <li key={goal.id}>
                <Link
                  href={goal.project_id ? `/projects/${goal.project_id}` : `/goals/${goal.id}`}
                  className="flex items-center justify-between gap-4 px-4 py-3 hover:bg-zinc-50"
                >
                  <span className="truncate text-sm text-zinc-800">{goal.title}</span>
                  <span className="shrink-0 text-xs text-zinc-500">
                    {STATUS_LABEL[goal.status]} · {formatDateTime(goal.created_at)}
                  </span>
                </Link>
              </li>
            ))}
          </ul>
        </div>
      )}
      {showGithub && (
        <GithubDialog
          projects={projectsData?.projects ?? []}
          onClose={() => setShowGithub(false)}
          onStatusChanged={refreshSession}
        />
      )}
    </div>
  );
}
