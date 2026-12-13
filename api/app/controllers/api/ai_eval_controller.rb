module Api
  # Exposes the 60-scenario hybrid evaluation report and a zero-DB-side-effect
  # dry-run simulator for testing Security::InputGuard + HybridExecutionRouter.
  class AiEvalController < ApplicationController
    def show
      render json: { report: Eval::BenchmarkRunner.load_or_run }
    end

    def run
      runner = Eval::BenchmarkRunner.new
      report =
        begin
          runner.run_and_save!(md_path: nil)
        rescue Errno::EROFS, Errno::EACCES
          runner.run
        end
      render json: { report: report }
    end

    def simulate
      payload = params.permit(
        :title, :description, :agent_kind, :comment, :revision_feedback,
        :dependency_count, :has_rejected_artifacts
      )
      dep_count = payload[:dependency_count].to_i.clamp(0, 5)
      deps = dep_count.times.map { |i| { title: "Bağımlı Çıktı #{i + 1}", content: "Onaylı referans çıktı." } }
      comments = payload[:comment].present? ? [ { body: payload[:comment].to_s } ] : []

      result = HybridSimulator.simulate(
        task: {
          title: payload[:title].to_s,
          description: payload[:description].to_s,
          agent_kind: payload[:agent_kind].presence || "draft",
          has_rejected_artifacts: ActiveModel::Type::Boolean.new.cast(payload[:has_rejected_artifacts]) || false
        },
        comments: comments,
        dependency_artifacts: deps,
        revision_feedback: payload[:revision_feedback].presence,
        mode: :hybrid_pipeline
      )

      render json: { simulation: result }
    end
  end
end
