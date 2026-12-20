# Idempotent: safe to run repeatedly (bin/rails db:seed). For a clean slate use bin/rails demo:reset.
result = DemoSeed.run!
default_agent = Agent.ensure_system_default!
puts "Demo verisi hazır: #{result} | Varsayılan ajan: #{default_agent.name} (#{default_agent.status})"
