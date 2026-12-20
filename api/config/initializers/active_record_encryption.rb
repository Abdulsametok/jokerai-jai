# Ensure Active Record Encryption has keys available across development, test,
# and production environments even if active_record_encryption keys are not
# explicitly set in Rails credentials or ENV. Explicit ENV / credentials always
# take precedence.
Rails.application.config.after_initialize do
  enc = ActiveRecord::Encryption.config

  if enc.primary_key.blank? || enc.deterministic_key.blank? || enc.key_derivation_salt.blank?
    secret = Rails.application.secret_key_base.presence || "jokerai-development-fallback-secret-key-base"
    generator = ActiveSupport::KeyGenerator.new(secret, iterations: 1000)

    primary = ENV["ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY"].presence ||
      enc.primary_key.presence ||
      generator.generate_key("jokerai_ar_enc_primary", 32).unpack1("H*")
    deterministic = ENV["ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY"].presence ||
      enc.deterministic_key.presence ||
      generator.generate_key("jokerai_ar_enc_deterministic", 32).unpack1("H*")
    salt = ENV["ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT"].presence ||
      enc.key_derivation_salt.presence ||
      generator.generate_key("jokerai_ar_enc_salt", 32).unpack1("H*")

    ActiveRecord::Encryption.configure(
      primary_key: primary,
      deterministic_key: deterministic,
      key_derivation_salt: salt,
      support_unencrypted_data: true
    )
  end
end
