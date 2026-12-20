module Github
  # Installs `.github/workflows/jokerai-claude.yml` into a connected GitHub
  # repository so JokerAI can trigger Claude Code directly in GitHub Actions
  # (zero local terminal required) and receive PR/summary callbacks.
  class WorkflowInstaller
    WORKFLOW_FILE = "jokerai-claude.yml".freeze
    WORKFLOW_PATH = ".github/workflows/#{WORKFLOW_FILE}".freeze

    WORKFLOW_YAML = <<~YAML.freeze
      name: JokerAI Claude Code Agent

      on:
        workflow_dispatch:
          inputs:
            task_id:
              description: "JokerAI Task ID"
              required: true
              type: string
            branch_name:
              description: "Target Git branch for PR"
              required: true
              type: string
            jokerai_api_url:
              description: "JokerAI API Base URL"
              required: true
              type: string
            task_token:
              description: "Short-lived signed callback token"
              required: true
              type: string

      permissions:
        contents: write
        pull-requests: write

      jobs:
        run-claude-code:
          runs-on: ubuntu-latest
          steps:
            - name: Checkout repository
              uses: actions/checkout@v4
              with:
                fetch-depth: 0

            - name: Setup Node.js
              uses: actions/setup-node@v4
              with:
                node-version: "22"

            - name: Fetch approved plan and task context from JokerAI
              id: fetch
              env:
                API_URL: ${{ inputs.jokerai_api_url }}
                TASK_ID: ${{ inputs.task_id }}
                TASK_TOKEN: ${{ inputs.task_token }}
              run: |
                node -e '
                  const fs = require("fs");
                  (async () => {
                    const res = await fetch(`${process.env.API_URL}/api/github/actions/tasks/${process.env.TASK_ID}`, {
                      headers: { Authorization: `Bearer ${process.env.TASK_TOKEN}`, Accept: "application/json" }
                    });
                    if (!res.ok) throw new Error(`Task fetch failed: ${res.status} ${await res.text()}`);
                    const data = await res.json();
                    const lines = [
                      `# JokerAI Task #${data.task.id}: ${data.task.title}`,
                      "",
                      "## Görev Açıklaması",
                      data.task.description || "(açıklama yok)",
                      "",
                      "## Onaylı Plan ve Raporlar",
                      data.plan_markdown || "(önceki plan bulunamadı)",
                      "",
                      "## İzole Bağlam",
                      data.untrusted_data || ""
                    ];
                    fs.writeFileSync("JOKERAI_TASK.md", lines.join("\\n"), "utf8");
                    fs.writeFileSync("JOKERAI_META.json", JSON.stringify(data.task), "utf8");
                  })().catch((e) => { console.error(e); process.exit(1); });
                '

            - name: Create working branch
              run: |
                git config user.name "JokerAI Claude Bot"
                git config user.email "bot@jokerai.local"
                git checkout -B "${{ inputs.branch_name }}"

            - name: Install and run Claude Code CLI
              id: claude
              env:
                ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
              run: |
                if [ -z "$ANTHROPIC_API_KEY" ]; then
                  echo "ANTHROPIC_API_KEY secret is missing in this repository's GitHub Actions secrets." > claude_error.txt
                  exit 1
                fi
                npm install -g @anthropic-ai/claude-code
                claude -p "JOKERAI_TASK.md dosyasındaki onaylı plan, rapor ve görev talimatlarını oku. Planı bu repoda çalışan, temiz ve test edilmiş kod olarak uygula. JOKERAI_TASK.md ve JOKERAI_META.json dosyalarını commit etme; sonunda Türkçe kısa özet ver." \
                  --output-format json \
                  --permission-mode acceptEdits > claude_output.json

            - name: Commit, push and open Pull Request
              id: pr
              env:
                GH_TOKEN: ${{ github.token }}
                BRANCH_NAME: ${{ inputs.branch_name }}
                TASK_ID: ${{ inputs.task_id }}
              run: |
                rm -f JOKERAI_TASK.md JOKERAI_META.json claude_error.txt
                git status --short > changed_files.txt
                if [ -s changed_files.txt ]; then
                  git add -A
                  git commit -m "feat(jokerai): implement task #${TASK_ID} via Claude Code"
                  git push -u origin "$BRANCH_NAME" --force-with-lease
                  PR_URL=$(gh pr create \
                    --head "$BRANCH_NAME" \
                    --title "JokerAI #${TASK_ID}: Claude Code Uygulaması" \
                    --body "Bu Pull Request JokerAI onay kapısı (HITL) sonrası GitHub Actions Claude Code ajanı tarafından otomatik oluşturuldu." \
                    2>/dev/null || gh pr view "$BRANCH_NAME" --json url -q .url || true)
                  echo "pr_url=${PR_URL}" >> "$GITHUB_OUTPUT"
                else
                  echo "pr_url=" >> "$GITHUB_OUTPUT"
                fi

            - name: Report completion to JokerAI
              if: always()
              env:
                API_URL: ${{ inputs.jokerai_api_url }}
                TASK_ID: ${{ inputs.task_id }}
                TASK_TOKEN: ${{ inputs.task_token }}
                JOB_STATUS: ${{ job.status }}
                PR_URL: ${{ steps.pr.outputs.pr_url }}
                BRANCH_NAME: ${{ inputs.branch_name }}
                RUN_URL: ${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}
              run: |
                node -e '
                  const fs = require("fs");
                  function readSafe(p) { try { return fs.readFileSync(p, "utf8").trim(); } catch { return ""; } }
                  let claudeSummary = "";
                  const raw = readSafe("claude_output.json");
                  if (raw) {
                    try {
                      const j = JSON.parse(raw);
                      claudeSummary = j.result || j.content || j.message || raw;
                    } catch { claudeSummary = raw; }
                  }
                  const errText = readSafe("claude_error.txt");
                  const changed = readSafe("changed_files.txt").split(/\\r?\\n/).filter(Boolean);
                  const ok = process.env.JOB_STATUS === "success";
                  const artifacts = [];
                  if (process.env.PR_URL) artifacts.push({ kind: "pr", label: "Pull Request", url: process.env.PR_URL });
                  artifacts.push({ kind: "link", label: "GitHub Actions Run", url: process.env.RUN_URL });
                  for (const line of changed.slice(0, 25)) {
                    artifacts.push({ kind: "file", path: line.slice(3).trim() || line, summary: line.slice(0, 2).trim() });
                  }
                  const payload = {
                    status: ok ? "completed" : "failed",
                    summary: ok
                      ? `GitHub Actions (Claude Code) görevi tamamladı.${process.env.PR_URL ? "\\n\\nPR: " + process.env.PR_URL : ""}\\n\\n${String(claudeSummary).slice(0, 2500)}`
                      : (errText || "GitHub Actions Claude Code çalışması başarısız oldu. Actions loglarını kontrol edin."),
                    pr_url: process.env.PR_URL || null,
                    branch: process.env.BRANCH_NAME,
                    run_url: process.env.RUN_URL,
                    artifacts
                  };
                  (async () => {
                    const res = await fetch(`${process.env.API_URL}/api/github/actions/tasks/${process.env.TASK_ID}/callback`, {
                      method: "POST",
                      headers: {
                        Authorization: `Bearer ${process.env.TASK_TOKEN}`,
                        "Content-Type": "application/json",
                        Accept: "application/json"
                      },
                      body: JSON.stringify(payload)
                    });
                    if (!res.ok) console.error("Callback warning:", res.status, await res.text());
                  })();
                '
    YAML

    def initialize(client:, project:)
      @client = client
      @project = project
    end

    def install!
      raise Github::Client::Error, "Projeye bağlı GitHub reposu bulunamadı" if @project.github_repo_full_name.blank?

      @client.upsert_file(
        full_name: @project.github_repo_full_name,
        path: WORKFLOW_PATH,
        content: WORKFLOW_YAML,
        message: "ci(jokerai): add JokerAI Claude Code Actions workflow",
        branch: @project.github_default_branch.presence || "main"
      )
      @project.update!(github_workflow_installed: true)
      true
    end
  end
end
