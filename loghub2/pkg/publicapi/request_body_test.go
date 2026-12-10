package publicapi

import (
	"bytes"
	"compress/gzip"
	"fmt"
	"net/http"
	"strings"
	"testing"

	assert "github.com/stretchr/testify/assert"
	require "github.com/stretchr/testify/require"
)

func Test__PushGzipLogs(t *testing.T) {
	t.Run("plain body => response advertises gzip", func(t *testing.T) {
		jobId := "PlainPushAdvertisesGzip"
		request, _ := http.NewRequest("POST", fmt.Sprintf("/api/v1/logs/%s?start_from=0", jobId), strings.NewReader(LOGS))
		response := executeRequest(request, generateJwtToken(jobId, "PUSH"))
		assert.Equal(t, 200, response.Code)
		assert.Equal(t, "gzip", response.Header().Get("Accept-Encoding"))
	})

	t.Run("gzip body => 200 and logs are stored decoded", func(t *testing.T) {
		jobId := "GzipPushIsStoredDecoded"
		request := gzipPushRequest(t, jobId, gzipBytes(t, []byte(LOGS)))
		response := executeRequest(request, generateJwtToken(jobId, "PUSH"))
		assert.Equal(t, 200, response.Code)
		assert.Equal(t, "gzip", response.Header().Get("Accept-Encoding"))

		request, _ = http.NewRequest("GET", fmt.Sprintf("/api/v1/logs/%s", jobId), nil)
		response = executeRequest(request, generateJwtToken(jobId, "PULL"))
		assert.Equal(t, 200, response.Code)
		assert.Equal(t, expectedResponse(LOGS, 0), response.Body.String())
	})

	t.Run("gzip and plain batches of one job => stored in order", func(t *testing.T) {
		jobId := "GzipAndPlainPushesMix"
		token := generateJwtToken(jobId, "PUSH")

		request := gzipPushRequest(t, jobId, gzipBytes(t, []byte(LOGS)))
		assert.Equal(t, 200, executeRequest(request, token).Code)

		request, _ = http.NewRequest("POST", fmt.Sprintf("/api/v1/logs/%s?start_from=5", jobId), strings.NewReader(LOGS))
		assert.Equal(t, 200, executeRequest(request, token).Code)

		request, _ = http.NewRequest("GET", fmt.Sprintf("/api/v1/logs/%s", jobId), nil)
		response := executeRequest(request, generateJwtToken(jobId, "PULL"))
		assert.Equal(t, 200, response.Code)
		assert.Equal(t, expectedResponse(LOGS+LOGS, 0), response.Body.String())
	})

	t.Run("unsupported encoding => 415", func(t *testing.T) {
		jobId := "UnsupportedEncodingYields415"
		request, _ := http.NewRequest("POST", fmt.Sprintf("/api/v1/logs/%s?start_from=0", jobId), strings.NewReader(LOGS))
		request.Header.Set("Content-Encoding", "br")
		response := executeRequest(request, generateJwtToken(jobId, "PUSH"))
		assert.Equal(t, 415, response.Code)
		assert.Equal(t, "gzip", response.Header().Get("Accept-Encoding"))
		assertNoLogsStored(t, jobId)
	})

	t.Run("body that is not gzip => 400", func(t *testing.T) {
		jobId := "NotGzipBodyYields400"
		request := gzipPushRequest(t, jobId, []byte(LOGS))
		response := executeRequest(request, generateJwtToken(jobId, "PUSH"))
		assert.Equal(t, 400, response.Code)
		assertNoLogsStored(t, jobId)
	})

	t.Run("truncated gzip body => 400", func(t *testing.T) {
		jobId := "TruncatedGzipBodyYields400"
		compressed := gzipBytes(t, []byte(LOGS))
		request := gzipPushRequest(t, jobId, compressed[:len(compressed)-10])
		response := executeRequest(request, generateJwtToken(jobId, "PUSH"))
		assert.Equal(t, 400, response.Code)
		assertNoLogsStored(t, jobId)
	})

	t.Run("decoded body larger than the job's log space => 413", func(t *testing.T) {
		jobId := "OversizedDecodedBodyYields413"
		decoded := bytes.Repeat([]byte("a"), int(redisStorage.MaxKeySize)+1)
		request := gzipPushRequest(t, jobId, gzipBytes(t, decoded))
		response := executeRequest(request, generateJwtToken(jobId, "PUSH"))
		assert.Equal(t, 413, response.Code)
		assertNoLogsStored(t, jobId)
	})
}

func gzipPushRequest(t *testing.T, jobId string, body []byte) *http.Request {
	request, err := http.NewRequest("POST", fmt.Sprintf("/api/v1/logs/%s?start_from=0", jobId), bytes.NewReader(body))
	require.NoError(t, err)
	request.Header.Set("Content-Encoding", "gzip")
	return request
}

func gzipBytes(t *testing.T, data []byte) []byte {
	buf := bytes.Buffer{}
	writer := gzip.NewWriter(&buf)
	_, err := writer.Write(data)
	require.NoError(t, err)
	require.NoError(t, writer.Close())
	return buf.Bytes()
}

func assertNoLogsStored(t *testing.T, jobId string) {
	request, _ := http.NewRequest("GET", fmt.Sprintf("/api/v1/logs/%s", jobId), nil)
	response := executeRequest(request, generateJwtToken(jobId, "PULL"))
	assert.Equal(t, 404, response.Code)
}
