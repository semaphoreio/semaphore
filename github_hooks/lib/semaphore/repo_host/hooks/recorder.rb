class Semaphore::RepoHost::Hooks::Recorder

  def self.record_hook(params, project)
    params[:payload] = encoded_params_payload(params)

    request = create_post_commit_request(params, project)

    set_commit_sha(request)
    set_commit_author(request)
    set_git_ref(request)

    request

  rescue Exception => ex
    Exceptions.notify(ex, :project_hash_id => project.id)
  end

  # Records a hook whose signature was verified, under the id it was accepted with,
  # together with its delivery. Nil when that id was recorded already.
  def self.record_verified_hook(id, request, project, received_at)
    return if Workflow.exists?(id)

    payload = ::RepoHost::Github::Payload.new(request["payload"])

    Workflow.transaction(:requires_new => true) do
      workflow = Workflow.create!(
        :id => id,
        :project_id => project.id,
        :repository_id => project.repository.id,
        :organization_id => project.organization_id,
        :request => request,
        :provider => "github",
        :state => Workflow::STATE_PROCESSING,
        :result => Workflow::RESULT_OK,
        # Written with the row, because an update would encode the whole request again.
        :commit_sha => payload.head,
        :commit_author => payload.commit_author,
        :git_ref => payload.ref,
        :received_at => received_at,
        # Hooks are compared by created_at as the order they arrived in, not recorded in.
        :created_at => received_at
      )

      [workflow, HookDelivery.start(workflow.id)]
    end
  rescue ActiveRecord::RecordNotUnique
    nil
  end

  def self.create_post_commit_request(params, project)
    Workflow.create!(
      :project_id => project.id,
      :repository_id => project.repository.id,
      :organization_id => project.organization_id,
      :request => params,
      :provider => "github",
      :state => Workflow::STATE_PROCESSING
    )
  end

  def self.encoded_params_payload(params)
    params[:payload].try(:super_encode_to_utf8)
  end

  def self.set_commit_sha(workflow)
    commit_sha = workflow.payload.head

    workflow.update(:commit_sha => commit_sha)
  end

  def self.set_commit_author(workflow)
    commit_author = workflow.payload.commit_author

    workflow.update(:commit_author => commit_author)
  end

  def self.set_git_ref(workflow)
    ref = workflow.payload.ref

    workflow.update(:git_ref => ref)
  end
end
