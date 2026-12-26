package cleaner_test

import (
	"testing"

	"github.com/magiconair/properties/assert"
	cleaner "github.com/semaphoreio/semaphore/repohub/pkg/cleaner"
	gitrekt "github.com/semaphoreio/semaphore/repohub/pkg/gitrekt"
	support "github.com/semaphoreio/semaphore/repohub/test/support"
)

func Test__Check(t *testing.T) {
	support.PurgeDB()

	support.CreateRepository().ToGitrektRepository()

	cleaner.Check(support.DB)
}

func Test__Check__KeepsQuarantineOfExistingRepository(t *testing.T) {
	support.PurgeDB()

	repo := support.CreateRepository().ToGitrektRepository()
	assert.Equal(t, repo.PutInQuarantine(gitrekt.QuarantineReasonNotFound), nil)

	cleaner.Check(support.DB)

	assert.Equal(t, repo.IsQuarantined(), true)
}

func Test__Check__RemovesQuarantineOfDeletedRepository(t *testing.T) {
	support.PurgeDB()

	repo := support.CreateRepository().ToGitrektRepository()
	assert.Equal(t, repo.PutInQuarantine(gitrekt.QuarantineReasonNotFound), nil)

	support.PurgeDB()
	cleaner.Check(support.DB)

	assert.Equal(t, repo.IsQuarantined(), false)
}
