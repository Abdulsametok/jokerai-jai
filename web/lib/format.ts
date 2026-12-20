import type {
  AgentCostTier,
  AgentProvider,
  AgentStatus,
  ExecutionMode,
  ExternalExecutionStatus,
  OrchestratorRole,
  Priority,
} from "./types";

const dateFmt = new Intl.DateTimeFormat("tr-TR", { day: "numeric", month: "short" });
const dateTimeFmt = new Intl.DateTimeFormat("tr-TR", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });

function parseDate(value: string) {
  return value.length === 10 ? new Date(`${value}T00:00:00`) : new Date(value);
}

export function formatDate(value: string | null | undefined) {
  if (!value) return "";
  return dateFmt.format(parseDate(value));
}

export function formatDateTime(value: string | null | undefined) {
  if (!value) return "";
  return dateTimeFmt.format(parseDate(value));
}

export function todayISO() {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}

export function dueTone(due: string | null, completed: boolean) {
  if (!due || completed) return "text-zinc-500";
  const today = todayISO();
  if (due < today) return "text-red-600";
  if (due === today) return "text-amber-600";
  return "text-zinc-500";
}

export function relativeDue(due: string | null) {
  if (!due) return "";
  const today = todayISO();
  if (due === today) return "Bugün";
  const diff = Math.round((parseDate(due).getTime() - parseDate(today).getTime()) / 86400000);
  if (diff === 1) return "Yarın";
  if (diff === -1) return "Dün";
  return formatDate(due);
}

export const PRIORITY_LABEL: Record<Priority, string> = {
  low: "Düşük",
  medium: "Orta",
  high: "Yüksek",
  urgent: "Acil",
};

export const PRIORITY_STYLE: Record<Priority, string> = {
  low: "bg-zinc-100 text-zinc-600",
  medium: "bg-sky-100 text-sky-700",
  high: "bg-amber-100 text-amber-800",
  urgent: "bg-red-100 text-red-700",
};

export const AGENT_KIND_LABEL: Record<string, string> = {
  content: "İçerik",
  analysis: "Analiz",
  draft: "Taslak",
  integration: "Entegrasyon",
  checklist: "Kontrol listesi",
};

export const ACTIVITY_LABEL: Record<string, string> = {
  project_created: "projeyi oluşturdu",
  task_created: "görevi oluşturdu",
  subtask_created: "alt görev ekledi",
  task_updated: "görevi güncelledi",
  task_assigned: "görevi atadı",
  task_completed: "görevi tamamladı",
  task_reopened: "görevi yeniden açtı",
  task_moved: "görevi taşıdı",
  task_deleted: "görevi sildi",
  comment_added: "yorum yaptı",
  member_added: "üye ekledi",
  agent_queued: "ajan işi sıraya aldı",
  artifact_generated: "çıktı üretti, onay bekliyor",
  artifact_approved: "ajan çıktısını onayladı",
  artifact_rejected: "geri bildirimle reddetti",
  agent_failed: "ajan işi başarısız oldu",
  agent_blocked: "güvenlik kalkanıyla işlemi engelledi",
  agent_handoff: "eksik bilgi/yetki nedeniyle insana devretti",
  next_step_prepared: "sonraki adımı hazırladı",
  project_from_goal: "hedeften projeyi kurdu",
};

export const EXECUTION_MODE_META: Record<
  ExecutionMode,
  { label: string; badgeClass: string; boxClass: string }
> = {
  repeatable: {
    label: "Tekrarlanabilir Motor (0 Token)",
    badgeClass: "bg-emerald-100 text-emerald-800 border-emerald-200",
    boxClass: "border-emerald-200 bg-emerald-50/60",
  },
  light_generative: {
    label: "Hafif Üretim (HF Free Model)",
    badgeClass: "bg-sky-100 text-sky-800 border-sky-200",
    boxClass: "border-sky-200 bg-sky-50/60",
  },
  deep_generative: {
    label: "Yoğun Üretim (OpenAI)",
    badgeClass: "bg-purple-100 text-purple-800 border-purple-200",
    boxClass: "border-purple-200 bg-purple-50/60",
  },
  human_handoff: {
    label: "İnsan Devri (Yetki/Bilgi Sınırı)",
    badgeClass: "bg-amber-100 text-amber-900 border-amber-300",
    boxClass: "border-amber-200 bg-amber-50/70",
  },
  blocked_injection: {
    label: "Güvenlik Engeli (Prompt Injection)",
    badgeClass: "bg-red-100 text-red-800 border-red-200",
    boxClass: "border-red-200 bg-red-50/70",
  },
  external_worker: {
    label: "Harici Ajan (IDE / Local Worker)",
    badgeClass: "bg-indigo-100 text-indigo-800 border-indigo-200",
    boxClass: "border-indigo-200 bg-indigo-50/60",
  },
};

export const AGENT_PROVIDER_LABEL: Record<AgentProvider, string> = {
  anthropic: "Anthropic Claude",
  gemini: "Google Gemini",
  openai: "OpenAI",
  groq: "Groq",
  openrouter: "OpenRouter",
  huggingface: "Hugging Face",
  custom_api: "Custom API",
};

export const AGENT_PROVIDER_DEFAULTS: Record<
  AgentProvider,
  { endpoint_url: string; llm_model: string; cost_tier: AgentCostTier }
> = {
  anthropic: {
    endpoint_url: "https://api.anthropic.com/v1/messages",
    llm_model: "claude-sonnet-4-5",
    cost_tier: "high",
  },
  gemini: {
    endpoint_url: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent",
    llm_model: "gemini-2.0-flash",
    cost_tier: "free",
  },
  openai: {
    endpoint_url: "https://api.openai.com/v1/chat/completions",
    llm_model: "gpt-4o-mini",
    cost_tier: "low",
  },
  groq: {
    endpoint_url: "https://api.groq.com/openai/v1/chat/completions",
    llm_model: "llama-3.3-70b-versatile",
    cost_tier: "free",
  },
  openrouter: {
    endpoint_url: "https://openrouter.ai/api/v1/chat/completions",
    llm_model: "meta-llama/llama-3.3-70b-instruct:free",
    cost_tier: "free",
  },
  huggingface: {
    endpoint_url: "https://router.huggingface.co/v1/chat/completions",
    llm_model: "Qwen/Qwen2.5-7B-Instruct",
    cost_tier: "free",
  },
  custom_api: {
    endpoint_url: "https://api.example.com/v1/chat/completions",
    llm_model: "custom-model",
    cost_tier: "low",
  },
};

export const ORCHESTRATOR_ROLE_META: Record<
  OrchestratorRole,
  { label: string; badgeClass: string }
> = {
  primary: {
    label: "Ana Orchestrator",
    badgeClass: "bg-purple-100 text-purple-900 border-purple-300",
  },
  assistant: {
    label: "Yardımcı",
    badgeClass: "bg-sky-100 text-sky-800 border-sky-200",
  },
  worker: {
    label: "Uzman",
    badgeClass: "bg-zinc-100 text-zinc-700 border-zinc-200",
  },
};

export const AGENT_COST_TIER_META: Record<
  AgentCostTier,
  { label: string; shortLabel: string; badgeClass: string }
> = {
  free: {
    label: "Ücretsiz (free)",
    shortLabel: "free",
    badgeClass: "bg-emerald-100 text-emerald-800 border-emerald-200",
  },
  low: {
    label: "Düşük Maliyet (low)",
    shortLabel: "low",
    badgeClass: "bg-sky-100 text-sky-800 border-sky-200",
  },
  high: {
    label: "Yüksek Kapasite (high)",
    shortLabel: "high",
    badgeClass: "bg-purple-100 text-purple-800 border-purple-200",
  },
};

export const AGENT_STATUS_META: Record<
  AgentStatus,
  { label: string; badgeClass: string; dotClass: string }
> = {
  online: {
    label: "Çevrimiçi",
    badgeClass: "bg-emerald-100 text-emerald-800 border-emerald-200",
    dotClass: "bg-emerald-500",
  },
  busy: {
    label: "Çalışıyor",
    badgeClass: "bg-blue-100 text-blue-800 border-blue-200",
    dotClass: "bg-blue-500",
  },
  offline: {
    label: "Çevrimdışı",
    badgeClass: "bg-zinc-100 text-zinc-600 border-zinc-200",
    dotClass: "bg-zinc-400",
  },
  disabled: {
    label: "Devre Dışı",
    badgeClass: "bg-red-50 text-red-700 border-red-200",
    dotClass: "bg-red-400",
  },
  active: {
    label: "Aktif",
    badgeClass: "bg-emerald-100 text-emerald-800 border-emerald-200",
    dotClass: "bg-emerald-500",
  },
  pending_test: {
    label: "Test Bekliyor",
    badgeClass: "bg-amber-100 text-amber-900 border-amber-200",
    dotClass: "bg-amber-500",
  },
  error: {
    label: "Hata",
    badgeClass: "bg-red-100 text-red-800 border-red-200",
    dotClass: "bg-red-500",
  },
  inactive: {
    label: "Pasif",
    badgeClass: "bg-zinc-100 text-zinc-600 border-zinc-200",
    dotClass: "bg-zinc-400",
  },
};

export const EXTERNAL_EXECUTION_STATUS_META: Record<
  ExternalExecutionStatus,
  { label: string; badgeClass: string }
> = {
  unassigned: {
    label: "Atanmadı",
    badgeClass: "bg-zinc-100 text-zinc-600 border-zinc-200",
  },
  queued_for_agent: {
    label: "Sırada",
    badgeClass: "bg-amber-100 text-amber-900 border-amber-200",
  },
  in_progress_by_agent: {
    label: "Çalışıyor",
    badgeClass: "bg-blue-100 text-blue-800 border-blue-200",
  },
  awaiting_review: {
    label: "İnsan Onayı Bekliyor",
    badgeClass: "bg-lime-100 text-lime-900 border-lime-300",
  },
  failed: {
    label: "Başarısız / İnsan Devri",
    badgeClass: "bg-red-100 text-red-800 border-red-200",
  },
};
