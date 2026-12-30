namespace :hooks do
  desc "Verify and record GitHub hooks taken from the RabbitMQ intake queue"
  task :intake => :environment do
    # Unbuffered, so the log still names the hook that was being processed when the process is killed.
    $stdout.sync = true

    Semaphore::RepoHost::Hooks::Intake::Consumer.new.run
  end
end
