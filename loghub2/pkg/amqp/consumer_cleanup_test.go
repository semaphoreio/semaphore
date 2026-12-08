package amqp

import (
	"context"
	"errors"
	"io"
	"os"
	"testing"

	"github.com/google/uuid"
	"github.com/renderedtext/go-tackle"
	protos "github.com/semaphoreio/semaphore/loghub2/pkg/protos/server_farm.mq.job_state_exchange"
	"github.com/stretchr/testify/assert"
	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/types/known/timestamppb"
)

type fakeCloudStorage struct {
	saveErr    error
	savedFiles []string
}

func (s *fakeCloudStorage) SaveFile(_ context.Context, fileName, _ string) error {
	if _, err := os.Stat(fileName); err != nil {
		return err
	}

	s.savedFiles = append(s.savedFiles, fileName)
	return s.saveErr
}

func (s *fakeCloudStorage) Exists(context.Context, string) (bool, error) { return false, nil }
func (s *fakeCloudStorage) ReadFile(context.Context, string) ([]byte, error) {
	return nil, nil
}
func (s *fakeCloudStorage) ReadFileAsReader(context.Context, string) (io.ReadCloser, error) {
	return nil, nil
}
func (s *fakeCloudStorage) DeleteFile(context.Context, string) error { return nil }

func Test__ProcessMessageRemovesTempFiles(t *testing.T) {
	t.Run("UploadSucceeds", func(t *testing.T) {
		tmp := t.TempDir()
		t.Setenv("TMPDIR", tmp)

		cloud := &fakeCloudStorage{}
		consumer := NewAmqpConsumer(redisStorage, cloud)
		jobId := uuid.NewString()
		assert.Nil(t, redisStorage.AppendLogs(jobId, 0, []string{"line1", "line2"}))

		assert.Nil(t, consumer.processMessage(jobFinishedDelivery(t, jobId)))
		assert.Len(t, cloud.savedFiles, 1)
		assertNoFilesIn(t, tmp)
	})

	t.Run("UploadFailsLeavesNoFile", func(t *testing.T) {
		tmp := t.TempDir()
		t.Setenv("TMPDIR", tmp)

		cloud := &fakeCloudStorage{saveErr: errors.New("upload failed")}
		consumer := NewAmqpConsumer(redisStorage, cloud)
		jobId := uuid.NewString()
		assert.Nil(t, redisStorage.AppendLogs(jobId, 0, []string{"line1", "line2"}))
		defer func() { _, _ = redisStorage.DeleteLogs(context.Background(), jobId) }()

		err := consumer.processMessage(jobFinishedDelivery(t, jobId))
		assert.ErrorContains(t, err, "upload failed")
		assert.Len(t, cloud.savedFiles, 1)
		assertNoFilesIn(t, tmp)
	})
}

func jobFinishedDelivery(t *testing.T, jobId string) tackle.Delivery {
	t.Helper()
	body, err := proto.Marshal(&protos.JobFinished{
		JobId:      jobId,
		SelfHosted: true,
		Timestamp:  timestamppb.Now(),
	})
	assert.Nil(t, err)
	return tackle.NewFakeDelivery(body)
}

func assertNoFilesIn(t *testing.T, dir string) {
	t.Helper()
	entries, err := os.ReadDir(dir)
	assert.Nil(t, err)
	assert.Empty(t, entries)
}
