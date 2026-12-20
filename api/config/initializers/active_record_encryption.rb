# Configure Active Record Encryption keys during initializer load (before
# eager_load! loads models with `encrypts`). Explicit ENV variables or Rails
# credentials always take precedence; otherwise deterministic keys are derived
# from SECRET_KEY_BASE so environments like Render (without RAILS_MASTER_KEY or
# active_record_encryption credentials) boot cleanly.
#
# Note: Never call `ActiveRecord::Encryption.config.primary_key` as a getter to
# check presence — in Rails 8 it raises Errors::Configuration when unset.
begin
  read_credential = lambda do |key|
    Rails.application.credentials.dig(:active_record_encryption, key).presence
  rescue StandardError
    nil
  end

  primary = ENV["ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY"].presence || read_credential.call(:primary_key)
  deterministic = ENV["ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY"].presence || read_credential.call(:deterministic_key)
  salt = ENV["ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT"].presence || read_credential.call(:key_derivation_salt)

  if primary.blank? || deterministic.blank? || salt.blank?
    secret = ENV["SECRET_KEY_BASE"].presence ||
      (begin
        Rails.application.secret_key_base.presence
      rescue StandardError
        nil
      end) ||
      "jokerai-development-fallback-secret-key-base"

    generator = ActiveSupport::KeyGenerator.new(secret, iterations: 1000)

    primary ||= generator.generate_key("jokerai_ar_enc_primary", 32).unpack1("H*")
    deterministic ||= generator.generate_key("jokerai_ar_enc_deterministic", 32).unpack1("H*")
    salt ||= generator.generate_key("jokerai_ar_enc_salt", 32).unpack1("H*")
  end

  ActiveRecord::Encryption.configure(
    primary_key: primary,
    deterministic_key: deterministic,
    key_derivation_salt: salt,
    support_unencrypted_data: true
  )
end
