"use client";

import { useState, type FormEvent } from "react";
import {
  CheckCircle2,
  ExternalLink,
  GitBranch,
  KeyRound,
  Link2Off,
  Loader2,
  Lock,
  Plus,
  RefreshCw,
  Search,
  Sparkles,
  Unlock,
  X,
} from "lucide-react";
import { api, ApiError } from "@/lib/api";
import { useApi } from "@/lib/hooks";
import { authClient } from "@/lib/auth-client";
import type { GithubRepo, ProjectDetail, ProjectSummary } from "@/lib/types";
import { Button, Spinner, cx } from "../ui";

type GithubStatus = {
  connected: boolean;
  username: string | null;
  connected_at: string | null;
};

export function GithubDialog({
  project = null,
  projects = [],
  onClose,
  onUpdated,
  onStatusChanged,
}: {
  project?: ProjectDetail | null;
  projects?: ProjectSummary[];
  onClose: () => void;
  onUpdated?: (project: ProjectDetail) => void;
  onStatusChanged?: () => void;
}) {
  const { data: statusData, mutate: mutateStatus } = useApi<GithubStatus>("/github/status");
  const connected = Boolean(statusData?.connected);

  const {
    data: reposData,
    isLoading: loadingRepos,
    mutate: mutateRepos,
  } = useApi<{ username: string; repos: GithubRepo[] }>(connected ? "/github/repos" : null);

  const manageableProjects = projects.filter((p) => p.role === "owner" || p.role === "admin");
  const [selectedProjectId, setSelectedProjectId] = useState<string>(() =>
    project ? String(project.id) : manageableProjects[0] ? String(manageableProjects[0].id) : "",
  );
  const targetProjectId = project ? project.id : selectedProjectId ? Number(selectedProjectId) : null;

  const [tab, setTab] = useState<"select" | "create">("select");
  const [search, setSearch] = useState("");
  const [showPat, setShowPat] = useState(false);
  const [patToken, setPatToken] = useState("");
  const [newName, setNewName] = useState(() =>
    (project?.name ?? "jokerai-projesi")
      .replace(/İ/g, "i")
      .replace(/I/g, "i")
      .toLowerCase()
      .replace(/ç/g, "c")
      .replace(/ğ/g, "g")
      .replace(/ı/g, "i")
      .replace(/ö/g, "o")
      .replace(/ş/g, "s")
      .replace(/ü/g, "u")
      .replace(/[^a-z0-9]+/g, "-")
      .replace(/^-+|-+$/g, "")
      .slice(0, 48),
  );
  const [newDesc, setNewDesc] = useState(project?.description ?? "");
  const [newPrivate, setNewPrivate] = useState(true);

  const [busy, setBusy] = useState(false);
  const [oauthBusy, setOauthBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const repos = reposData?.repos ?? [];
  const filteredRepos = repos.filter((r) => {
    const q = search.trim().toLowerCase();
    if (!q) return true;
    return r.full_name.toLowerCase().includes(q) || (r.description ?? "").toLowerCase().includes(q);
  });

  async function startBetterAuthGithub() {
    setOauthBusy(true);
    setError(null);
    try {
      const targetPath = project ? `/projects/${project.id}` : window.location.pathname || "/my-tasks";
      const callbackURL = `${window.location.origin}${targetPath}?github_sync=1`;
      const res = await authClient.signIn.social({
        provider: "github",
        callbackURL,
      });
      if (res?.error) {
        setError(res.error.message || "Better Auth GitHub OAuth başlatılamadı (GITHUB_CLIENT_ID / SECRET kontrol edin).");
        setOauthBusy(false);
      }
    } catch (e) {
      setError(e instanceof Error ? e.message : "GitHub OAuth başlatılamadı.");
      setOauthBusy(false);
    }
  }

  async function connectPat(e: FormEvent) {
    e.preventDefault();
    if (!patToken.trim()) return;
    setBusy(true);
    setError(null);
    try {
      await api("/github/connect", { method: "POST", body: { access_token: patToken.trim() } });
      setPatToken("");
      setShowPat(false);
      await mutateStatus();
      await mutateRepos();
      onStatusChanged?.();
      setNotice("GitHub hesabı başarıyla bağlandı.");
    } catch (err) {
      setError(err instanceof ApiError ? err.message : "GitHub bağlantısı başarısız.");
    } finally {
      setBusy(false);
    }
  }

  async function disconnectGithub() {
    if (!confirm("GitHub hesap bağlantısı kaldırılsın mı?")) return;
    setBusy(true);
    setError(null);
    try {
      await api("/github/disconnect", { method: "DELETE" });
      await mutateStatus();
      onStatusChanged?.();
      setNotice("GitHub hesap bağlantısı kaldırıldı.");
    } catch (err) {
      setError(err instanceof ApiError ? err.message : "Bağlantı kesilemedi.");
    } finally {
      setBusy(false);
    }
  }

  async function linkRepo(fullName: string) {
    if (!targetProjectId) {
      setError("Bu repoyu bağlamak için önce bir JokerAI projesi seçin.");
      return;
    }
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      const res = await api<{ project: ProjectDetail; workflow_error: string | null }>(
        `/projects/${targetProjectId}/github/link`,
        {
          method: "POST",
          body: { repo_full_name: fullName, install_workflow: true },
        },
      );
      onUpdated?.(res.project);
      onStatusChanged?.();
      if (res.workflow_error) {
        setNotice(`Repo bağlandı (${fullName}), ancak workflow kurulumu uyarı verdi: ${res.workflow_error}`);
      } else {
        setNotice(`'${fullName}' bağlandı ve .github/workflows/jokerai-claude.yml otomatik kuruldu!`);
      }
    } catch (err) {
      setError(err instanceof ApiError ? err.message : "Repo bağlanamadı.");
    } finally {
      setBusy(false);
    }
  }

  async function createAndLinkRepo(e: FormEvent) {
    e.preventDefault();
    if (!newName.trim()) return;
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      const res = await api<{ repo: GithubRepo; project: ProjectDetail | null }>("/github/repos", {
        method: "POST",
        body: {
          name: newName.trim(),
          description: newDesc.trim(),
          private: newPrivate,
          project_id: targetProjectId,
        },
      });
      if (res.project) onUpdated?.(res.project);
      onStatusChanged?.();
      await mutateRepos();
      setNotice(
        targetProjectId
          ? `Yeni repo '${res.repo.full_name}' oluşturuldu, projeye bağlandı ve Claude Code workflow'u kuruldu!`
          : `Yeni GitHub reposu '${res.repo.full_name}' başarıyla oluşturuldu!`,
      );
    } catch (err) {
      setError(err instanceof ApiError ? err.message : "Yeni GitHub reposu oluşturulamadı.");
    } finally {
      setBusy(false);
    }
  }

  async function reinstallWorkflow() {
    if (!project) return;
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      const res = await api<{ project: ProjectDetail }>(`/projects/${project.id}/github/install_workflow`, {
        method: "POST",
      });
      onUpdated?.(res.project);
      setNotice(".github/workflows/jokerai-claude.yml başarıyla güncellendi.");
    } catch (err) {
      setError(err instanceof ApiError ? err.message : "Workflow kurulamadı.");
    } finally {
      setBusy(false);
    }
  }

  async function unlinkRepo() {
    if (!project) return;
    if (!confirm("Bu projenin GitHub repo bağlantısı kaldırılsın mı?")) return;
    setBusy(true);
    setError(null);
    try {
      const res = await api<{ project: ProjectDetail }>(`/projects/${project.id}/github/link`, {
        method: "DELETE",
      });
      onUpdated?.(res.project);
      onStatusChanged?.();
      setNotice("Projenin GitHub repo bağlantısı kaldırıldı.");
    } catch (err) {
      setError(err instanceof ApiError ? err.message : "Bağlantı kaldırılamadı.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-4" onClick={onClose}>
      <div
        onClick={(e) => e.stopPropagation()}
        className="flex max-h-[90vh] w-full max-w-2xl flex-col overflow-hidden rounded-2xl border border-zinc-200 bg-white shadow-2xl"
      >
        <div className="flex items-center justify-between border-b border-zinc-200 bg-zinc-900 px-5 py-4 text-white">
          <div className="flex items-center gap-2.5">
            <GitBranch size={18} className="text-lime-400" />
            <div>
              <h2 className="text-sm font-semibold">GitHub &amp; Claude Code Actions Entegrasyonu</h2>
              <p className="text-xs text-zinc-400">
                Terminal açmadan repoyu bağlayın; onaylanan planlar GitHub bulutunda Claude Code ile otomatik PR&apos;a dönüşsün.
              </p>
            </div>
          </div>
          <button onClick={onClose} className="rounded p-1 text-zinc-400 hover:bg-white/10 hover:text-white" aria-label="Kapat">
            <X size={18} />
          </button>
        </div>

        <div className="flex-1 space-y-4 overflow-y-auto p-5 text-sm">
          {error && (
            <div className="rounded-lg border border-red-200 bg-red-50 px-3 py-2 text-xs text-red-800">{error}</div>
          )}
          {notice && (
            <div className="flex items-center gap-2 rounded-lg border border-emerald-200 bg-emerald-50 px-3 py-2 text-xs text-emerald-900">
              <CheckCircle2 size={14} className="shrink-0 text-emerald-600" />
              <span>{notice}</span>
            </div>
          )}

          {project?.github_repo_full_name && (
            <div className="space-y-2.5 rounded-xl border border-emerald-200 bg-emerald-50/60 p-3.5 text-xs">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div className="flex flex-wrap items-center gap-2">
                  <span className="inline-flex items-center gap-1 rounded-full bg-emerald-600 px-2 py-0.5 text-[10px] font-semibold text-white">
                    Bağlı Repo
                  </span>
                  <a
                    href={project.github_repo_url ?? `https://github.com/${project.github_repo_full_name}`}
                    target="_blank"
                    rel="noreferrer"
                    className="inline-flex items-center gap-1 font-semibold text-zinc-900 hover:underline"
                  >
                    {project.github_repo_full_name} <ExternalLink size={12} />
                  </a>
                  <code className="rounded bg-white px-1.5 py-0.5 text-[10px] text-zinc-600">
                    {project.github_default_branch || "main"}
                  </code>
                </div>
                <div className="flex items-center gap-1.5">
                  <Button size="sm" variant="secondary" disabled={busy} onClick={reinstallWorkflow}>
                    <RefreshCw size={12} /> Workflow Kur/Güncelle
                  </Button>
                  <Button size="sm" variant="ghost" disabled={busy} onClick={unlinkRepo} className="text-red-600">
                    <Link2Off size={12} /> Ayır
                  </Button>
                </div>
              </div>

              <div className="flex flex-wrap items-center justify-between gap-2 border-t border-emerald-200/70 pt-2 text-[11px] text-emerald-900">
                <span>
                  {project.github_workflow_installed
                    ? "✅ .github/workflows/jokerai-claude.yml kurulu. Bulut Claude Code için repo Secrets'a ANTHROPIC_API_KEY ekleyin:"
                    : "⚠️ Workflow henüz kurulmadı; yukarıdan 'Workflow Kur/Güncelle' butonuna basın."}
                </span>
                <a
                  href={`https://github.com/${project.github_repo_full_name}/settings/secrets/actions/new`}
                  target="_blank"
                  rel="noreferrer"
                  className="inline-flex items-center gap-1 rounded-md border border-emerald-300 bg-white px-2 py-1 font-medium text-emerald-800 hover:bg-emerald-50"
                >
                  <KeyRound size={11} /> ANTHROPIC_API_KEY Ekle <ExternalLink size={11} />
                </a>
              </div>
            </div>
          )}

          {!statusData ? (
            <Spinner label="GitHub bağlantı durumu kontrol ediliyor..." />
          ) : !connected ? (
            <div className="space-y-4 rounded-xl border border-zinc-200 bg-zinc-50 p-5 text-center">
              <div className="mx-auto flex h-11 w-11 items-center justify-center rounded-full bg-zinc-900 text-lime-400">
                <GitBranch size={20} />
              </div>
              <div>
                <h3 className="text-base font-semibold text-zinc-900">GitHub Hesabını Bağla</h3>
                <p className="mt-1 text-xs text-zinc-500">
                  Better Auth GitHub OAuth ile bağlanarak mevcut repolarını seçebilir veya JokerAI içinden tek tıkla yeni GitHub reposu oluşturabilirsin.
                </p>
              </div>
              <div className="flex flex-wrap justify-center gap-2">
                <Button variant="primary" disabled={oauthBusy || busy} onClick={startBetterAuthGithub}>
                  {oauthBusy ? <Loader2 size={14} className="animate-spin" /> : <GitBranch size={14} />}
                  {oauthBusy ? "GitHub'a yönlendiriliyor..." : "Better Auth ile GitHub'a Bağlan"}
                </Button>
                <Button variant="secondary" disabled={busy} onClick={() => setShowPat((v) => !v)}>
                  <KeyRound size={14} /> Token (PAT) ile Bağlan
                </Button>
              </div>

              {showPat && (
                <form onSubmit={connectPat} className="mx-auto mt-3 max-w-md space-y-2 text-left">
                  <label className="block text-[11px] font-medium text-zinc-600">
                    GitHub Personal Access Token (repo + workflow izinli)
                  </label>
                  <div className="flex gap-2">
                    <input
                      type="password"
                      required
                      className="input h-9 flex-1 font-mono text-xs"
                      placeholder="ghp_... veya github_pat_..."
                      value={patToken}
                      onChange={(e) => setPatToken(e.target.value)}
                    />
                    <Button type="submit" size="sm" variant="agent" disabled={busy}>
                      Bağla
                    </Button>
                  </div>
                </form>
              )}
            </div>
          ) : (
            <div className="space-y-4">
              <div className="flex items-center justify-between rounded-lg border border-zinc-200 bg-zinc-50 px-3.5 py-2 text-xs">
                <span className="text-zinc-700">
                  Bağlı GitHub hesabı: <strong className="text-zinc-900">@{statusData.username}</strong>
                </span>
                <button
                  type="button"
                  onClick={disconnectGithub}
                  disabled={busy}
                  className="text-zinc-500 hover:text-red-600 hover:underline"
                >
                  Bağlantıyı kes
                </button>
              </div>

              {!project && manageableProjects.length > 0 && (
                <div className="rounded-lg border border-zinc-200 bg-white px-3.5 py-2.5 text-xs">
                  <label className="mb-1 block font-medium text-zinc-700">
                    Bağlanacak JokerAI Projesi (isteğe bağlı)
                  </label>
                  <select
                    className="input h-9 text-xs"
                    value={selectedProjectId}
                    onChange={(e) => setSelectedProjectId(e.target.value)}
                  >
                    <option value="">Sadece GitHub repolarını yönet (projeye bağlama)</option>
                    {manageableProjects.map((p) => (
                      <option key={p.id} value={String(p.id)}>
                        {p.name} {p.github_repo_full_name ? `(${p.github_repo_full_name})` : ""}
                      </option>
                    ))}
                  </select>
                </div>
              )}

              <div className="grid grid-cols-2 gap-2 rounded-xl bg-zinc-100 p-1 text-xs">
                <button
                  type="button"
                  onClick={() => setTab("select")}
                  className={cx(
                    "rounded-lg py-2 font-medium transition-colors",
                    tab === "select" ? "bg-white text-zinc-900 shadow-sm" : "text-zinc-500 hover:text-zinc-800",
                  )}
                >
                  Mevcut Repoyu Seç ({repos.length})
                </button>
                <button
                  type="button"
                  onClick={() => setTab("create")}
                  className={cx(
                    "flex items-center justify-center gap-1 rounded-lg py-2 font-medium transition-colors",
                    tab === "create" ? "bg-white text-zinc-900 shadow-sm" : "text-zinc-500 hover:text-zinc-800",
                  )}
                >
                  <Plus size={13} /> Yeni GitHub Reposu Oluştur
                </button>
              </div>

              {tab === "select" ? (
                <div className="space-y-3">
                  <div className="relative">
                    <Search size={14} className="absolute left-3 top-1/2 -translate-y-1/2 text-zinc-400" />
                    <input
                      className="input h-9 pl-9 text-xs"
                      placeholder="Repo ara (ör: yilan-oyunu, jokerai)..."
                      value={search}
                      onChange={(e) => setSearch(e.target.value)}
                    />
                  </div>

                  {loadingRepos ? (
                    <Spinner label="GitHub repoları yükleniyor..." />
                  ) : filteredRepos.length === 0 ? (
                    <p className="py-6 text-center text-xs text-zinc-400">Eşleşen repo bulunamadı.</p>
                  ) : (
                    <ul className="max-h-72 divide-y divide-zinc-100 overflow-y-auto rounded-xl border border-zinc-200">
                      {filteredRepos.map((repo) => {
                        const selectedSummary = !project
                          ? manageableProjects.find((p) => p.id === targetProjectId)
                          : null;
                        const isLinked =
                          project?.github_repo_full_name === repo.full_name ||
                          selectedSummary?.github_repo_full_name === repo.full_name;
                        return (
                          <li
                            key={repo.id}
                            className="flex items-center justify-between gap-3 px-3.5 py-2.5 text-xs hover:bg-zinc-50"
                          >
                            <div className="min-w-0">
                              <div className="flex items-center gap-1.5 font-medium text-zinc-900">
                                {repo.private ? (
                                  <Lock size={12} className="shrink-0 text-zinc-400" />
                                ) : (
                                  <Unlock size={12} className="shrink-0 text-zinc-400" />
                                )}
                                <a
                                  href={repo.html_url}
                                  target="_blank"
                                  rel="noreferrer"
                                  className="truncate hover:underline"
                                >
                                  {repo.full_name}
                                </a>
                              </div>
                              {repo.description && (
                                <p className="mt-0.5 truncate text-[11px] text-zinc-500">{repo.description}</p>
                              )}
                            </div>
                            {targetProjectId ? (
                              <Button
                                size="sm"
                                variant={isLinked ? "secondary" : "primary"}
                                disabled={busy || isLinked}
                                onClick={() => linkRepo(repo.full_name)}
                              >
                                {isLinked ? "Bağlı" : "Seç & Workflow Kur"}
                              </Button>
                            ) : (
                              <a
                                href={repo.html_url}
                                target="_blank"
                                rel="noreferrer"
                                className="inline-flex items-center gap-1 rounded-md border border-zinc-200 px-2 py-1 text-[11px] font-medium text-zinc-700 hover:bg-zinc-100"
                              >
                                GitHub&apos;da Aç <ExternalLink size={11} />
                              </a>
                            )}
                          </li>
                        );
                      })}
                    </ul>
                  )}
                </div>
              ) : (
                <form onSubmit={createAndLinkRepo} className="space-y-3 rounded-xl border border-zinc-200 p-4 text-xs">
                  <div>
                    <label className="mb-1 block font-medium text-zinc-700">Yeni Repo Adı *</label>
                    <input
                      required
                      className="input h-9 font-mono text-xs"
                      placeholder="yilan-oyunu-arge"
                      value={newName}
                      onChange={(e) => setNewName(e.target.value)}
                    />
                  </div>
                  <div>
                    <label className="mb-1 block font-medium text-zinc-700">Açıklama</label>
                    <input
                      className="input h-9 text-xs"
                      placeholder="JokerAI + Claude Code ile geliştirilen proje"
                      value={newDesc}
                      onChange={(e) => setNewDesc(e.target.value)}
                    />
                  </div>
                  <label className="flex items-center gap-2 text-zinc-700">
                    <input
                      type="checkbox"
                      checked={newPrivate}
                      onChange={(e) => setNewPrivate(e.target.checked)}
                    />
                    Gizli (Private) repo olarak oluştur
                  </label>
                  <div className="flex justify-end pt-1">
                    <Button type="submit" size="sm" variant="agent" disabled={busy}>
                      <Sparkles size={13} />
                      {busy
                        ? "Oluşturuluyor..."
                        : targetProjectId
                          ? "GitHub'da Oluştur, Bağla & Workflow Kur"
                          : "GitHub'da Yeni Repo Oluştur"}
                    </Button>
                  </div>
                </form>
              )}
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
