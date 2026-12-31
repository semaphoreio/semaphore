require "spec_helper"
require Rails.root.join("db/migrate/20261020120000_add_jobs_organization_id_created_at_expiring_index")

# Concurrent index builds cannot run in a transaction, so these examples use
# the truncation strategy (multithreaded) instead of a wrapping transaction.
RSpec.describe AddJobsOrganizationIdCreatedAtExpiringIndex, :multithreaded do
  let(:migration) { described_class.new.tap { |m| m.verbose = false } }
  let(:connection) { ActiveRecord::Base.connection }
  let(:index_name) { described_class::INDEX_NAME }

  def index_row
    connection.select_one(<<~SQL.squish)
      SELECT indexrelid::bigint AS oid, indisvalid AS valid,
             pg_get_indexdef(indexrelid) AS definition
      FROM pg_index
      WHERE indexrelid = to_regclass(#{connection.quote(index_name)})
    SQL
  end

  def build_index_by_hand
    connection.execute(<<~SQL.squish)
      CREATE INDEX #{index_name} ON jobs (organization_id, created_at)
      WHERE expires_at IS NOT NULL
    SQL
  end

  # leaves the schema as db:migrate left it, whatever the example did
  after do
    migration.down
    migration.up
  end

  it "builds a valid partial index when it is missing" do
    migration.down
    expect(index_row).to be_nil

    migration.up

    row = index_row
    expect(row["valid"]).to be(true)
    expect(row["definition"]).to include("(organization_id, created_at)")
    expect(row["definition"]).to include("WHERE (expires_at IS NOT NULL)")
  end

  it "keeps a valid index that was built by hand under the same name" do
    migration.down
    build_index_by_hand
    before = index_row

    migration.up

    expect(index_row).to eq(before)
  end

  it "drops and rebuilds an INVALID index left by an interrupted concurrent build" do
    migration.down
    build_index_by_hand
    connection.execute(<<~SQL.squish)
      UPDATE pg_index SET indisvalid = false
      WHERE indexrelid = to_regclass(#{connection.quote(index_name)})
    SQL
    invalid = index_row
    expect(invalid["valid"]).to be(false)

    migration.up

    row = index_row
    expect(row["valid"]).to be(true)
    expect(row["oid"]).not_to eq(invalid["oid"])
  end

  it "down removes the index and is a no-op when it is already gone" do
    migration.down
    expect(index_row).to be_nil

    expect { migration.down }.not_to raise_error
    expect(index_row).to be_nil
  end
end
