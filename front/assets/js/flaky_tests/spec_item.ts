export const testNumber = (id: number) => ({
  test_id: `t${id}`, test_name: `Test ${id}`, test_group: `cart`, test_runner: `rspec`, test_suite: ``, labels: [`slow`], disruptions_count: 100 - id,
  disruption_history: [{ day: `2026-12-17T00:00:00Z`, count: 2 }, { day: `2026-12-18T00:00:00Z`, count: 0 }], latest_disruption_timestamp: `2026-12-17T08:00:00Z`,
  latest_disruption_hash: `0123456789`, latest_disruption_job_url: `/jobs/1`, resolved: false, ticket_url: ``, first_disruption_at: `2026-11-20T06:00:00Z`, age: 28,
});
