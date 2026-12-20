module Api
  class SessionsController < ApplicationController
    allow_unauthenticated_access only: %i[create github_login]
    rate_limit to: 10, within: 3.minutes, only: %i[create github_login],
      with: -> { render json: { error: "Çok fazla deneme. Birkaç dakika sonra tekrar deneyin." }, status: :too_many_requests }

    def show
      render json: { user: ApiJson.me(current_user) }
    end

    def create
      user = User.authenticate_by(email: params.require(:email), password: params.require(:password))
      if user
        start_new_session_for(user)
        render json: { user: ApiJson.me(user) }, status: :created
      else
        render json: { error: "E-posta veya parola hatalı" }, status: :unauthorized
      end
    end

    # POST /api/session/github
    # Verifies a GitHub OAuth access token obtained via Better Auth, finds or creates
    # the corresponding JokerAI user, stores the encrypted token for repo/workflow access,
    # and starts a standard Rails session cookie.
    def github_login
      token = params.require(:access_token).to_s.strip
      raise ActionController::ParameterMissing, :access_token if token.blank?

      client = Github::Client.new(access_token: token)
      viewer = client.viewer
      username = viewer["login"].to_s.strip
      raise Github::Client::Error, "GitHub kullanıcı bilgisi alınamadı" if username.blank?

      email = resolve_github_email(client, viewer, username)
      display_name = viewer["name"].to_s.strip.presence || username

      user = User.find_by(github_username: username) || User.find_by(email: email.downcase)
      if user
        user.update!(
          github_username: username,
          github_access_token_encrypted: token,
          github_connected_at: Time.current
        )
      else
        user = User.create!(
          name: display_name.first(80),
          email: email.downcase,
          password: SecureRandom.urlsafe_base64(24),
          team: Team.first,
          title: "GitHub Geliştiricisi",
          github_username: username,
          github_access_token_encrypted: token,
          github_connected_at: Time.current
        )
      end

      start_new_session_for(user)
      render json: { user: ApiJson.me(user) }, status: :created
    rescue Github::Client::Error => e
      render json: { error: e.message }, status: :unauthorized
    end

    def destroy
      terminate_session
      head :no_content
    end

    private

    def resolve_github_email(client, viewer, username)
      direct = viewer["email"].to_s.strip
      return direct if direct.present?

      emails = Array(client.viewer_emails)
      primary = emails.find { |e| e.is_a?(Hash) && e["primary"] && e["verified"] && e["email"].present? }
      verified = emails.find { |e| e.is_a?(Hash) && e["verified"] && e["email"].present? }
      (primary || verified)&.dig("email").to_s.strip.presence || "#{username.downcase}@users.noreply.github.com"
    end
  end
end
