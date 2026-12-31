package bucketcleaner

import (
	"testing"
	"time"

	uuid "github.com/satori/go.uuid"
	privateapi "github.com/semaphoreio/semaphore/artifacthub/pkg/api/private"
	"github.com/semaphoreio/semaphore/artifacthub/pkg/db"
	"github.com/semaphoreio/semaphore/artifacthub/pkg/models"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// The age gauge is the only alert this feature has, so what it counts as
// outstanding has to match what is.
func Test__OldestPurgeAge(t *testing.T) {
	withGracePeriod(t, 72*time.Hour)

	t.Run("reads zero when nothing is due", func(t *testing.T) {
		models.PrepareDatabaseForTests()

		age, err := oldestPurgeAgeSeconds()
		require.NoError(t, err)
		assert.Zero(t, age)
	})

	t.Run("a storage still inside its grace period is not counted", func(t *testing.T) {
		models.PrepareDatabaseForTests()

		projectID := uuid.NewV4().String()
		artifact, err := models.CreateArtifact(uuid.NewV4().String(), projectID)
		require.NoError(t, err)

		require.NoError(t, privateapi.PurgeArtifactContents(projectID, time.Now()))
		require.NoError(t, db.Conn().Model(&models.Artifact{}).
			Where("id = ?", artifact.ID).
			Update("purge_requested_at", time.Now().Add(-2*time.Hour)).Error)

		// It is waiting on purpose. Counting it would hold the gauge above any
		// useful threshold for the whole grace period.
		age, err := oldestPurgeAgeSeconds()
		require.NoError(t, err)
		assert.Zero(t, age)
	})

	t.Run("a purge overdue past its grace period is counted", func(t *testing.T) {
		models.PrepareDatabaseForTests()

		projectID := uuid.NewV4().String()
		artifact, err := models.CreateArtifact(uuid.NewV4().String(), projectID)
		require.NoError(t, err)

		require.NoError(t, privateapi.PurgeArtifactContents(projectID, time.Now()))
		require.NoError(t, db.Conn().Model(&models.Artifact{}).
			Where("id = ?", artifact.ID).
			Update("purge_requested_at", time.Now().Add(-74*time.Hour)).Error)

		// Two hours past due, which is the number to alert on, not the 74 hours
		// it has been marked for.
		age, err := oldestPurgeAgeSeconds()
		require.NoError(t, err)
		assert.InDelta(t, 2*time.Hour.Seconds(), float64(age), 60)
	})

	t.Run("a purge cancelled by a restore is not counted", func(t *testing.T) {
		models.PrepareDatabaseForTests()

		projectID := uuid.NewV4().String()
		artifact, err := models.CreateArtifact(uuid.NewV4().String(), projectID)
		require.NoError(t, err)

		require.NoError(t, privateapi.PurgeArtifactContents(projectID, time.Now()))

		// Ten days old, and called off: not outstanding work.
		require.NoError(t, db.Conn().Model(&models.Artifact{}).
			Where("id = ?", artifact.ID).
			Update("purge_requested_at", time.Now().Add(-240*time.Hour)).Error)

		require.NoError(t, privateapi.CancelArtifactPurge(projectID, time.Now()))

		age, err := oldestPurgeAgeSeconds()
		require.NoError(t, err)
		assert.Zero(t, age)
	})

	t.Run("a storage marked for destruction is counted too", func(t *testing.T) {
		models.PrepareDatabaseForTests()

		artifact, err := models.CreateArtifact(uuid.NewV4().String(), uuid.NewV4().String())
		require.NoError(t, err)

		require.NoError(t, db.Conn().Model(&models.Artifact{}).
			Where("id = ?", artifact.ID).
			Update("deleted_at", time.Now().Add(-3*time.Hour)).Error)

		age, err := oldestPurgeAgeSeconds()
		require.NoError(t, err)
		assert.InDelta(t, 3*time.Hour.Seconds(), float64(age), 60)
	})
}

// A mark nobody is going to act on is not overdue work, and counting it would raise the
// alert exactly when purging is turned off.
func Test__OldestPurgeAge__FollowsTheSwitch(t *testing.T) {
	const markedFor = 240 * time.Hour

	cases := []struct {
		name     string
		enabled  bool
		graceEnv string
		expected time.Duration
	}{
		{name: "off, no grace period", enabled: false, graceEnv: "", expected: 0},
		{name: "off here, but given a grace period", enabled: false, graceEnv: "72h", expected: markedFor - 72*time.Hour},
		{name: "off here, but given one that can't be read", enabled: false, graceEnv: "3 days", expected: markedFor - DefaultPurgeGracePeriod},
		{name: "on, no grace period", enabled: true, graceEnv: "", expected: markedFor - DefaultPurgeGracePeriod},
		{name: "on, with a grace period", enabled: true, graceEnv: "72h", expected: markedFor - 72*time.Hour},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			models.PrepareDatabaseForTests()
			withPurgeEnabled(t, tc.enabled)
			withGracePeriodFromEnv(t, tc.graceEnv)

			marked, _ := createBucketWithRetentionPolicy(t)
			require.NoError(t, privateapi.PurgeArtifactContents(marked.IdempotencyToken, time.Now()))
			require.NoError(t, agePurgeMark(marked.ID, markedFor))

			age, err := oldestPurgeAgeSeconds()
			require.NoError(t, err)
			assert.InDelta(t, tc.expected.Seconds(), float64(age), 60)
		})
	}

	t.Run("a destruction is counted while purging is off", func(t *testing.T) {
		models.PrepareDatabaseForTests()
		withPurgeEnabled(t, false)

		destroyed, _ := createBucketWithRetentionPolicy(t)
		require.NoError(t, destroyed.UpdateDeleteAt(db.Conn(), time.Now().Add(-3*time.Hour)))

		age, err := oldestPurgeAgeSeconds()
		require.NoError(t, err)
		assert.InDelta(t, 3*time.Hour.Seconds(), float64(age), 60)
	})
}
