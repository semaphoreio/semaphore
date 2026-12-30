class ProjectsController < ApplicationController
  def repo_host_post_commit_hook
    return head :forbidden if App.ee? && !LicenseVerifier.verify

    Watchman.benchmark("repo_host_post_commit_hooks.controller.duration") do
      new_request = Semaphore::RepoHost::Hooks::Request.new(repo_host_request)

      logger = Logman.new
      logger.add(:delivery_id => new_request.delivery_id)
      logger.info("Request Started")

      Watchman.increment("IncommingHooks.received", { external: true })

      hook_params = Semaphore::RepoHost::Hooks::Request.normalize_params(repo_host_request_params)
      webhook_filter = Semaphore::RepoHost::WebhookFilter.create_webhook_filter(new_request, hook_params[:payload])

      if webhook_filter.unsupported_webhook?
        Watchman.increment("repo_host_post_commit_hooks.controller.unsupported_webhook")
        logger.info("Unsupported Webhook")
        head :ok and return
      end

      if webhook_filter.github_app_webhook? || webhook_filter.github_app_installation_webhook?
        signature = repo_host_request.headers["X-Hub-Signature-256"] || ""
        secret = Semaphore::GithubApp::Credentials.github_app_webhook_secret

        if Semaphore::GithubApp::Hook.webhook_signature_valid?(secret, signature, repo_host_request.body.string) != :ok
          logger.error("Webhook validation failed")
          head :not_found and return
        end
      end

      if webhook_filter.github_app_installation_webhook?
        Watchman.increment("repo_host_post_commit_hooks.controller.github_app_webhook")
        logger.info("Github App Webhook")

        payload = JSON.parse(hook_params[:payload])
        payload["action"] = JSON.parse(repo_host_request.body.string)["action"]

        Semaphore::GithubApp::Hook.process(new_request.event, payload)

        head :ok and return
      end

      if webhook_filter.github_app_webhook?
        Watchman.increment("repo_host_post_commit_hooks.controller.github_app_webhook")

        if webhook_filter.repository_webhook?
          logger.info("GitHub APP Repository Webhook")

          Watchman.increment("repo_host_post_commit_hooks.controller.repository_webhook")
          enqueue_repository_list_sync(webhook_filter.installation_id, logger)

          head :ok and return
        end

        projects = find_github_app_projects(webhook_filter.repository, webhook_filter.installation_id)
      else
        projects = [Project.find_by(:id => repo_host_request_params["hash_id"])].compact
      end

      if projects.empty?
        logger.info("Project Not Found")
        head :not_found and return
      end

      webhooks = []

      projects.each do |project|
        organization = project.organization

        if organization.nil?
          logger.add(:project_id => project.id)
          logger.error("Organization not found for project")

          next
        end

        logger.add(:project_id => project.id, :organization_id => organization.id)

        if organization.suspended
          logger.info("Organization Suspended")

          next
        end

        signature = repo_host_request.headers["X-Hub-Signature-256"]

        # Rubocop insisted on making this a one big if, istead of 2 nested if statements
        # We are validating a signature from each webhook coming from github app above
        # in this function, (currently line 29), and we are validating signatures for every webhook
        # coming from a repository within the hook handler.

        # Only exception to the signature verification checks are repository level webhooks that do not generate
        # a workflow (for example new member added to repo, or repository metadata changed). That will be covered
        # in the following if block.
        if (webhook_filter.repository_webhook? || (webhook_filter.member_webhook? && !webhook_filter.github_app_webhook?)) && !Semaphore::RepoHost::Hooks::Handler.webhook_signature_valid?(logger, project.organization.id, project.repository.id, repo_host_request.raw_post, signature)
          logger.error("Webhook validation for repository changed and repository member events failed")
          next
        end

        if webhook_filter.member_webhook?
          handle_member_webhook(project, logger)

          next
        end

        if webhook_filter.repository_webhook?
          logger.info("Repository Webhook")

          if webhook_filter.github_app_webhook?
            logger.info("Skip for GitHub App")
          else
            Watchman.increment("repo_host_post_commit_hooks.controller.repository_webhook")

            Semaphore::Events::RemoteRepositoryChanged.emit(project.repository.id)
          end

          next
        end

        if Semaphore::RepoHost::Hooks::Intake.enabled?
          webhook = accept_webhook(project, new_request, webhook_filter, signature, logger)
          webhooks << [webhook, project] if webhook

          next
        end

        workflow = Semaphore::RepoHost::Hooks::Recorder.record_hook(hook_params, project)
        logger.add(:post_commit_request_id => workflow.id)
        logger.info("Saved Request")

        if webhook_filter.unavailable_payload?
          Watchman.increment("repo_host_post_commit_hooks.controller.no_payload")

          logger.error("No Payload")

          workflow.update_attribute(:result, Workflow::RESULT_BAD_REQUEST)

          next
        end

        notify_repository_changes(project, webhook_filter, logger)

        workflow.update_attribute(:result, Workflow::RESULT_OK)

        Watchman.increment("IncommingHooks.processed", { external: true })

        sidekiq_job_id = Semaphore::RepoHost::Hooks::Handler::Worker.perform_async(workflow.id, repo_host_request.raw_post, signature, 0)

        logger.info("Enqueud in Sidekiq", :sidekiq_job_id => sidekiq_job_id)
      end

      head(store_webhooks(webhooks, webhook_filter, logger) ? :ok : :service_unavailable)
    end
  end

  private

  # The workflow is recorded by the intake consumer once the signature is verified;
  # the id is chosen here so a hook delivered twice by the broker is recorded once.
  def accept_webhook(project, new_request, webhook_filter, signature, logger)
    if webhook_filter.unavailable_payload?
      Watchman.increment("repo_host_post_commit_hooks.controller.no_payload")
      logger.error("No Payload")

      return
    end

    Semaphore::RepoHost::Hooks::Intake::Webhook.new(
      :workflow_id => SecureRandom.uuid,
      :project_id => project.id,
      :body => repo_host_request.raw_post,
      :signature => signature,
      :content_type => repo_host_request.media_type,
      :received_at => Time.current,
      :hash_id => repo_host_request_params["hash_id"],
      :event => new_request.event,
      :delivery_id => new_request.delivery_id
    )
  end

  # GitHub gets 200 only once every hook of the request is stored, by the broker or, when it
  # cannot take them, by this request. A hook counts as accepted only after that, and an error
  # from then on must not make GitHub report it as failed.
  def store_webhooks(webhooks, webhook_filter, logger)
    return true if webhooks.empty?
    return false unless publish_webhooks(webhooks, logger) || record_webhooks(webhooks, logger)

    webhooks.each do |webhook, project|
      fields = { :post_commit_request_id => webhook.workflow_id, :project_id => project.id, :organization_id => project.organization_id }
      logger.info("Accepted Request", fields)
      Watchman.increment("IncommingHooks.processed", { external: true })
      notify_repository_changes(project, webhook_filter, logger)
    rescue StandardError => e
      logger.error("Reporting repository changes failed", fields.merge(:error => e.class.name))
    end

    true
  end

  def publish_webhooks(webhooks, logger)
    Semaphore::RepoHost::Hooks::Intake::Publisher.publish(webhooks.map(&:first))

    true
  rescue Semaphore::RepoHost::Hooks::Intake::Publisher::Error => e
    Watchman.increment("repo_host_post_commit_hooks.controller.publish_failed")
    logger.error("Publishing failed", :error => e.message)

    false
  end

  # Does the intake consumer's work. A hook that the broker stored after all has the same
  # workflow id, so whichever comes second skips it.
  def record_webhooks(webhooks, logger)
    webhooks.map(&:first).each { |webhook| Semaphore::RepoHost::Hooks::Intake::Processor.process(webhook) }

    true
  rescue StandardError => e
    Watchman.increment("repo_host_post_commit_hooks.controller.record_failed")
    logger.error("Recording failed", :error => e.class.name)

    false
  end

  def notify_repository_changes(project, webhook_filter, logger)
    repository_comparator = RepoHost::Github::RepositoryComparator.new(project.repository, webhook_filter.repository)
    return unless repository_comparator.different?

    logger.info("Repository Changed", :changes => repository_comparator.changes)
    Watchman.increment("repo_host_post_commit_hooks.controller.repository_changed")

    Semaphore::Events::RemoteRepositoryChanged.emit(project.repository.id)
  end

  # Sync a repo's collaborators on a GitHub "member" webhook. When
  # DISABLE_COLLABORATOR_WEBHOOK_SYNC is set, the sync and the changed event are
  # both suppressed, so this kill switch also covers member events.
  def handle_member_webhook(project, logger)
    Watchman.increment("repo_host_post_commit_hooks.controller.member_webhook")
    logger.info("Member Webhook")

    if App.disable_collaborator_webhook_sync
      Watchman.increment("repo_host_post_commit_hooks.controller.collaborator_webhook_sync_disabled")
      logger.info("Collaborator webhook sync disabled via env; skipping member webhook sync")
      return
    end

    Semaphore::Events::ProjectCollaboratorsChanged.emit(project.id)
    Semaphore::GithubApp::Collaborators::Worker.perform_async(project.repo_owner_and_name, project.repository.remote_id)
  end

  # Re-syncs the installation's repository list on every webhook. When
  # DISABLE_COLLABORATOR_WEBHOOK_SYNC is set, the list is still synced — only the
  # per-repo collaborator fan-out is suppressed.
  def enqueue_repository_list_sync(installation_id, logger)
    sync_collaborators = !App.disable_collaborator_webhook_sync

    unless sync_collaborators
      Watchman.increment("repo_host_post_commit_hooks.controller.collaborator_webhook_sync_disabled")
      logger.info("Collaborator webhook sync disabled via env; syncing repository list only")
    end

    Semaphore::GithubApp::Repositories::Worker.perform_async(installation_id, sync_collaborators)
  end

  def find_github_app_projects(repository, installation_id)
    if repository
      owner = repository["owner"]["login"]
      names = repository["name"]
    else
      installation = GithubAppInstallation.find_by(:installation_id => installation_id)
      return [] if installation.nil?

      repository_slugs = installation.installation_repositories.pluck(:slug)
      return [] if repository_slugs.empty?

      owner = repository_slugs.first.split("/").first
      names = repository_slugs.map { |repo| repo.split("/").last }
    end

    Repository.includes(:project).where(
      :integration_type => "github_app", :name => names, :owner => owner
    ).map(&:project)
  end

  def repo_host_request
    request
  end

  def repo_host_request_params
    params
  end
end
