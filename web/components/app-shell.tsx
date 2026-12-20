"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useEffect, useState, type ReactNode } from "react";
import { BarChart3, Bot, CheckSquare, GitBranch, Inbox, LogOut, Plus, Sparkles, Wallet } from "lucide-react";
import { api } from "@/lib/api";
import { useApi } from "@/lib/hooks";
import type { ProjectSummary } from "@/lib/types";
import { useSession } from "./session";
import { Logo } from "./logo";
import { Avatar, Button, cx } from "./ui";
import { NewProjectDialog } from "./new-project-dialog";
import { GithubDialog } from "./project/github-dialog";

export function AppShell({ children }: { children: ReactNode }) {
  const { me, refresh: refreshSession } = useSession();
  const pathname = usePathname();
  const router = useRouter();
  const { data, mutate: mutateProjects } = useApi<{ projects: ProjectSummary[] }>("/projects");
  const [creating, setCreating] = useState(false);
  const [showGithub, setShowGithub] = useState(false);
  const [syncMessage, setSyncMessage] = useState<{ text: string; tone: "ok" | "err" } | null>(null);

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
          refreshSession();
          setShowGithub(true);
          setSyncMessage({
            text: `GitHub bağlandı (@${connected.username}). Artık repolarınıza erişebilirsiniz.`,
            tone: "ok",
          });
        } else if (res.ok && payload?.connected) {
          refreshSession();
          setShowGithub(true);
          setSyncMessage({
            text: `GitHub bağlandı (@${payload.username ?? "github"}). Artık repolarınıza erişebilirsiniz.`,
            tone: "ok",
          });
        } else {
          setShowGithub(true);
          setSyncMessage({
            text: payload?.error ?? "GitHub bağlantısı senkronize edilemedi. Lütfen tekrar deneyin.",
            tone: "err",
          });
        }
      } catch (err) {
        setShowGithub(true);
        setSyncMessage({
          text: err instanceof Error ? err.message : "GitHub bağlantısı tamamlanamadı.",
          tone: "err",
        });
      }
    })();
  }, [refreshSession]);

  async function logout() {
    await api("/session", { method: "DELETE" }).catch(() => undefined);
    router.replace("/login");
  }

  const nav = [
    { href: "/my-tasks", label: "Görevlerim", icon: CheckSquare },
    { href: "/inbox", label: "Gelen kutusu", icon: Inbox, badge: me.unread_notifications },
    { href: "/agents", label: "Ajanlarım", icon: Bot },
    { href: "/analytics", label: "Ekip & Analitik", icon: BarChart3 },
    { href: "/ai-usage", label: "AI maliyeti", icon: Wallet },
  ];

  return (
    <div className="flex min-h-screen flex-1">
      <aside className="sticky top-0 flex h-screen w-52 shrink-0 flex-col bg-[#121417] text-zinc-300 lg:w-64">
        <div className="px-4 py-4">
          <Link href="/my-tasks">
            <Logo />
          </Link>
        </div>

        <div className="px-3">
          <Link
            href="/goals/new"
            className="flex items-center justify-center gap-2 rounded-lg bg-lime-400 px-3 py-2 text-sm font-semibold text-zinc-900 hover:bg-lime-300"
          >
            <Sparkles size={16} /> Hedef ver, ajan yürütsün
          </Link>
        </div>

        <nav className="mt-4 space-y-0.5 px-2">
          {nav.map(({ href, label, icon: Icon, badge }) => (
            <Link
              key={href}
              href={href}
              className={cx(
                "flex items-center gap-2.5 rounded-md px-2.5 py-1.5 text-sm",
                pathname.startsWith(href) ? "bg-white/10 text-white" : "hover:bg-white/5",
              )}
            >
              <Icon size={16} />
              <span className="flex-1">{label}</span>
              {!!badge && (
                <span className="rounded-full bg-lime-400 px-1.5 text-[11px] font-semibold text-zinc-900">{badge}</span>
              )}
            </Link>
          ))}
        </nav>

        <div className="mt-6 flex items-center justify-between px-4 text-xs font-semibold uppercase tracking-wide text-zinc-500">
          Projeler
          <button onClick={() => setCreating(true)} className="rounded p-0.5 hover:bg-white/10" aria-label="Yeni proje">
            <Plus size={14} />
          </button>
        </div>
        <div className="mt-1 flex-1 space-y-0.5 overflow-y-auto px-2 pb-4">
          {data?.projects.map((p) => (
            <Link
              key={p.id}
              href={`/projects/${p.id}`}
              className={cx(
                "flex items-center gap-2.5 rounded-md px-2.5 py-1.5 text-sm",
                pathname === `/projects/${p.id}` ? "bg-white/10 text-white" : "hover:bg-white/5",
              )}
            >
              <span className="h-2.5 w-2.5 shrink-0 rounded-sm" style={{ backgroundColor: p.color }} />
              <span className="truncate">{p.name}</span>
              {p.github_repo_full_name && <GitBranch size={12} className="shrink-0 text-emerald-400" />}
              {p.from_goal && <Sparkles size={12} className="ml-auto shrink-0 text-lime-400" />}
            </Link>
          ))}
        </div>

        <div className="flex items-center gap-2 border-t border-white/10 px-4 py-3">
          <Avatar user={me} size={28} />
          <div className="min-w-0 flex-1">
            <div className="truncate text-sm text-white">{me.name}</div>
            <div className="truncate text-xs text-zinc-500">{me.title}</div>
          </div>
          <button onClick={logout} className="rounded p-1 hover:bg-white/10" aria-label="Çıkış yap" title="Çıkış yap">
            <LogOut size={16} />
          </button>
        </div>
      </aside>

      <div className="flex min-h-screen min-w-0 flex-1 flex-col">
        <div className="sticky top-0 z-20 flex flex-wrap items-center justify-between gap-3 border-b border-zinc-200 bg-white/95 px-6 py-2.5 backdrop-blur">
          {!me.github_connected ? (
            <div className="flex flex-1 flex-wrap items-center justify-between gap-3">
              <div className="flex flex-col gap-0.5">
                <p className="text-xs font-medium text-zinc-700">
                  Bir yazılım projesiyle ilgili plan kuracaksanız eğer lütfen GitHub&apos;ınızı bağlayın ve gerisini
                  JokerAI&apos;a bırakın.
                </p>
              </div>
              <Button size="sm" variant="primary" onClick={() => setShowGithub(true)}>
                <GitBranch size={14} className="text-lime-400" />
                GitHub Bağla
              </Button>
            </div>
          ) : (
            <div className="flex flex-1 items-center justify-end gap-2">
              <button
                type="button"
                onClick={() => setShowGithub(true)}
                className="inline-flex items-center gap-2 rounded-full border border-emerald-200 bg-emerald-50 px-3 py-1 text-xs font-medium text-emerald-900 transition hover:bg-emerald-100"
                title="GitHub repolarını görüntüle veya projeye bağla"
              >
                <span className="h-2 w-2 rounded-full bg-emerald-500" />
                <GitBranch size={13} className="text-emerald-700" />
                <span>
                  GitHub: <strong>Bağlı</strong> · @{me.github_username}
                </span>
              </button>
            </div>
          )}
        </div>

        {syncMessage && (
          <div
            className={cx(
              "flex items-center justify-between border-b px-6 py-2 text-xs",
              syncMessage.tone === "ok"
                ? "border-emerald-200 bg-emerald-50 text-emerald-900"
                : "border-red-200 bg-red-50 text-red-900",
            )}
          >
            <span>{syncMessage.text}</span>
            <button
              type="button"
              onClick={() => setSyncMessage(null)}
              className="ml-4 font-medium underline-offset-2 hover:underline"
            >
              Kapat
            </button>
          </div>
        )}

        <main className="flex min-h-0 min-w-0 flex-1 flex-col">{children}</main>
      </div>

      {creating && <NewProjectDialog onClose={() => setCreating(false)} />}
      {showGithub && (
        <GithubDialog
          projects={data?.projects ?? []}
          onClose={() => setShowGithub(false)}
          onStatusChanged={() => {
            refreshSession();
            void mutateProjects();
          }}
        />
      )}
    </div>
  );
}
