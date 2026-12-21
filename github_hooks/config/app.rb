require "semaphore_config"
require "amqp_url"

class App < Configurable # :nodoc:
  # Settings in config/app/* take precedence over those specified here.
  config.base_domain             = SemaphoreConfig.base_domain || raise("Base domain must be set")
  config.amqp_url                = AmqpUrl.for_ruby_client(SemaphoreConfig.amqp_url)
  config.watchman_host           = SemaphoreConfig.metrics_host || SemaphoreConfig.watchman_host || "0.0.0.0"
  config.watchman_port           = (SemaphoreConfig.metrics_port || SemaphoreConfig.watchman_port || 8125).to_i
  config.watchman_prefix         = SemaphoreConfig.metrics_prefix || ["front", SemaphoreConfig.metrics_namespace || "dev"].join(".")
  config.watchman_do_filter      = SemaphoreConfig.limit_metrics == "true"
  config.redis_sidekiq_url       = SemaphoreConfig.redis_sidekiq_url || "redis://localhost:6379"
  config.redis_sidekiq_password  = SemaphoreConfig.redis_sidekiq_password
  config.redis_job_logs_url      = SemaphoreConfig.redis_job_logs_url || "redis://localhost:6379"
  config.rbac_internal_url       = SemaphoreConfig.internal_api_url_rbac
  config.plumber_internal_url    = SemaphoreConfig.internal_api_url_plumber
  config.repository_hub_url      = SemaphoreConfig.internal_api_url_repository
  config.hooks_api_url           = SemaphoreConfig.internal_api_url_hooks
  config.user_api_url            = SemaphoreConfig.internal_api_url_user
  config.feature_api_url         = SemaphoreConfig.internal_api_url_feature
  config.instance_config_url     = SemaphoreConfig.internal_api_url_instance_config
  config.encryptor_url           = SemaphoreConfig.encryptor_url
  config.license_checker_url     = SemaphoreConfig.license_checker_url || "license-checker:50051"
  config.enforce_whitelist       = SemaphoreConfig.enforce_whitelist == "true"
  config.trusted_proxies         = SemaphoreConfig.load_balancer_ip.to_s.split(",").map(&:strip).select(&:present?).compact
  config.trused_hosts = [
    IPAddr.new("0.0.0.0/0"),           # All IPv4 addresses, used for healthchecks.
    ".#{SemaphoreConfig.base_domain}"  # All subdomains within base domain.
  ]
  config.always_filter_skip_ci = (SemaphoreConfig.always_filter_skip_ci || "false") == "true"
  config.collaborators_api_rate_limit = (SemaphoreConfig.collaborators_api_rate_limit || 4000).to_i

  config.disable_collaborator_webhook_sync =
    (SemaphoreConfig.disable_collaborator_webhook_sync || "false") == "true"
  config.use_github_app_to_check_permissions =
    (SemaphoreConfig.use_github_app_to_check_permissions || "false") == "true"
  config.semaphore_edition = (SemaphoreConfig.semaphore_edition || "").downcase

  config.worker_max_retries    = (SemaphoreConfig.worker_max_retries || 10).to_i
  config.worker_lock_ttl       = (SemaphoreConfig.worker_lock_ttl || 86_400).to_i
  config.worker_base_delay     = (SemaphoreConfig.worker_base_delay || 900).to_i
  config.worker_jitter_max     = (SemaphoreConfig.worker_jitter_max || 300).to_i
  config.worker_max_delay      = (SemaphoreConfig.worker_max_delay || 7_200).to_i

  # How often a PR with unknown mergeability is re-checked, and how many requests must
  # be left in the GitHub rate-limit window to schedule a re-check (0 never blocks).
  config.mergeable_unknown_max_retries        = (SemaphoreConfig.mergeable_unknown_max_retries.presence || 10).to_i
  config.mergeable_unknown_rate_limit_reserve = (SemaphoreConfig.mergeable_unknown_rate_limit_reserve.presence || 0).to_i

  # How often a PR whose merge commit does not contain the pushed head yet is re-checked.
  config.stale_merge_commit_max_retries = (SemaphoreConfig.stale_merge_commit_max_retries.presence || 5).to_i

  # Hand accepted GitHub hooks to the intake consumer through RabbitMQ, instead of to Sidekiq.
  config.rabbitmq_hook_intake = (SemaphoreConfig.rabbitmq_hook_intake.presence || "false") == "true"

  # Share GitHub results (merge commit per PR event, commit lookups) between hook workers through Redis.
  config.github_shared_cache_enabled = (SemaphoreConfig.github_shared_cache_enabled.presence || "true") == "true"

  def self.ee?
    config.semaphore_edition == "ee"
  end
end
