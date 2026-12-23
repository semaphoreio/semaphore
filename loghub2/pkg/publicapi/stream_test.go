package publicapi

import (
	"bufio"
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"runtime/pprof"
	"strings"
	"testing"
	"time"

	"github.com/go-redis/redis/v8"
	"github.com/google/uuid"
	"github.com/semaphoreio/semaphore/loghub2/pkg/storage"
	"github.com/stretchr/testify/require"
)

// fakeS3 serves a gzipped log the way S3 would, with the body produced by
// writeBody. It closes ctxDone once the request's context is cancelled.
type fakeS3 struct {
	server  *httptest.Server
	ctxDone chan struct{}
}

func newFakeS3(t *testing.T, writeBody func(ctx context.Context, gz *gzip.Writer, flush func()) error) *fakeS3 {
	f := &fakeS3{ctxDone: make(chan struct{})}
	f.server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		go func() {
			<-r.Context().Done()
			close(f.ctxDone)
		}()

		gz := gzip.NewWriter(w)
		flush := func() {
			_ = gz.Flush()
			w.(http.Flusher).Flush()
		}

		if err := writeBody(r.Context(), gz, flush); err != nil {
			return
		}

		_ = gz.Close()
	}))

	t.Cleanup(f.server.Close)
	return f
}

// fakeS3Storage reads logs from a fakeS3 with a request bound to ctx,
// like the AWS SDK's GetObject does.
type fakeS3Storage struct {
	url string
}

func (s *fakeS3Storage) Exists(ctx context.Context, fileName string) (bool, error) {
	return true, nil
}

func (s *fakeS3Storage) ReadFileAsReader(ctx context.Context, fileName string) (io.ReadCloser, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, s.url+"/"+fileName, nil)
	if err != nil {
		return nil, err
	}

	res, err := http.DefaultTransport.RoundTrip(req)
	if err != nil {
		return nil, err
	}

	return res.Body, nil
}

func (s *fakeS3Storage) SaveFile(ctx context.Context, fileName, key string) error {
	return errors.New("not implemented")
}

func (s *fakeS3Storage) ReadFile(ctx context.Context, fileName string) ([]byte, error) {
	return nil, errors.New("not implemented")
}

func (s *fakeS3Storage) DeleteFile(ctx context.Context, fileName string) error {
	return errors.New("not implemented")
}

// streamTestServer runs Server.Handler() behind a real HTTP server with the
// given WriteTimeout and a 1s TimeoutHandler. Redis is unreachable, so every
// GET falls through to the fake S3. handlerDone receives once per request,
// after the handler chain returns.
type streamTestServer struct {
	url         string
	jobID       string
	handlerDone chan struct{}
}

func newStreamTestServer(t *testing.T, s3 *fakeS3, writeTimeout time.Duration) *streamTestServer {
	unreachableRedis := &storage.RedisStorage{
		Client: redis.NewClient(&redis.Options{Addr: "127.0.0.1:1", MaxRetries: -1}),
	}

	server, err := NewServer(unreachableRedis, &fakeS3Storage{url: s3.server.URL}, privateKey)
	require.NoError(t, err)
	server.SetTimeoutHandlerTimeout(time.Second)

	handlerDone := make(chan struct{}, 1)
	handler := server.Handler()
	ts := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		handler.ServeHTTP(w, r)
		handlerDone <- struct{}{}
	}))
	ts.Config.WriteTimeout = writeTimeout
	ts.Start()
	t.Cleanup(ts.Close)

	return &streamTestServer{url: ts.URL, jobID: uuid.NewString(), handlerDone: handlerDone}
}

func (s *streamTestServer) logsPath() string {
	return fmt.Sprintf("/api/v1/logs/%s?jwt=%s", s.jobID, generateJwtToken(s.jobID, "PULL"))
}

func (s *streamTestServer) get(t *testing.T) *http.Response {
	req, err := http.NewRequest(http.MethodGet, s.url+s.logsPath(), nil)
	require.NoError(t, err)
	req.Header.Set("x-semaphore-org-id", uuid.NewString())

	res, err := http.DefaultClient.Do(req)
	require.NoError(t, err)
	t.Cleanup(func() { res.Body.Close() })
	require.Equal(t, http.StatusOK, res.StatusCode)

	return res
}

// dialGet sends the GET over a raw connection, so the test controls
// when the client reads and when it drops the connection.
func (s *streamTestServer) dialGet(t *testing.T) *net.TCPConn {
	conn, err := net.Dial("tcp", strings.TrimPrefix(s.url, "http://"))
	require.NoError(t, err)
	t.Cleanup(func() { conn.Close() })

	_, err = fmt.Fprintf(conn, "GET %s HTTP/1.1\r\nHost: loghub2\r\nX-Semaphore-Org-Id: %s\r\n\r\n", s.logsPath(), uuid.NewString())
	require.NoError(t, err)

	return conn.(*net.TCPConn)
}

func logLine(i int) string {
	return fmt.Sprintf(`{"event":"cmd_output","timestamp":%d,"output":"line %08d %s\n"}`+"\n", i, i, strings.Repeat("x", 80))
}

// writeLines writes logLine events starting at index first
// until at least minBytes have been written, and returns the next index.
func writeLines(gz *gzip.Writer, first, minBytes int) (int, error) {
	written := 0
	i := first
	for ; written < minBytes; i++ {
		n, err := io.WriteString(gz, logLine(i))
		if err != nil {
			return i, err
		}
		written += n
	}

	return i, nil
}

type logsResponse struct {
	Events []json.RawMessage `json:"events"`
	Next   *int64            `json:"next"`
}

func decodeLogs(t *testing.T, body []byte) logsResponse {
	var response logsResponse
	require.NoError(t, json.Unmarshal(body, &response), "body is not well-formed JSON")
	require.Nil(t, response.Next)
	return response
}

func readAheadGoroutines() int {
	var buf bytes.Buffer
	_ = pprof.Lookup("goroutine").WriteTo(&buf, 2)
	return strings.Count(buf.String(), "pgzip.(*Reader).doReadAhead")
}

func requireClosedWithin(t *testing.T, ch <-chan struct{}, d time.Duration, msg string) {
	select {
	case <-ch:
	case <-time.After(d):
		require.FailNow(t, msg)
	}
}

func Test__PullLogs__FinishedLogIsStreamed(t *testing.T) {
	// pgzip decompresses in 1 MiB blocks, so send more than one block before stalling.
	const firstBatch = 2 << 20
	release := make(chan struct{})
	lines := 0
	s3 := newFakeS3(t, func(ctx context.Context, gz *gzip.Writer, flush func()) error {
		next, err := writeLines(gz, 0, firstBatch)
		if err != nil {
			return err
		}
		flush()

		select {
		case <-release:
		case <-ctx.Done():
			return ctx.Err()
		}

		_, err = io.WriteString(gz, logLine(next))
		lines = next + 1
		return err
	})
	server := newStreamTestServer(t, s3, 30*time.Second)

	res := server.get(t)
	reader := bufio.NewReader(res.Body)

	firstEvent := make(chan error, 1)
	go func() {
		prefix := []byte(`{"events":[{"event":"cmd_output"`)
		got := make([]byte, len(prefix))
		_, err := io.ReadFull(reader, got)
		if err == nil && !bytes.Equal(got, prefix) {
			err = fmt.Errorf("unexpected response start %q", got)
		}
		firstEvent <- err
	}()

	select {
	case err := <-firstEvent:
		require.NoError(t, err)
	case <-time.After(5 * time.Second):
		require.FailNow(t, "no event received while the storage read was blocked")
	}

	close(release)
	rest, err := io.ReadAll(reader)
	require.NoError(t, err)

	response := decodeLogs(t, append([]byte(`{"events":[{"event":"cmd_output"`), rest...))
	require.Len(t, response.Events, lines)
}

func Test__PullLogs__NotBoundedByServerTimeouts(t *testing.T) {
	const lines = 25
	s3 := newFakeS3(t, func(ctx context.Context, gz *gzip.Writer, flush func()) error {
		for i := 0; i < lines; i++ {
			if _, err := io.WriteString(gz, logLine(i)); err != nil {
				return err
			}
			flush()
			time.Sleep(100 * time.Millisecond)
		}

		return nil
	})

	// The response outlasts both the server's WriteTimeout and the TimeoutHandler timeout.
	server := newStreamTestServer(t, s3, time.Second)

	res := server.get(t)
	body, err := io.ReadAll(res.Body)
	require.NoError(t, err)

	response := decodeLogs(t, body)
	require.Len(t, response.Events, lines)
}

func Test__PullLogs__ClientStallThenDisconnect(t *testing.T) {
	// A log far larger than the socket buffers, so the handler blocks writing
	// it; then the storage holds the request open until it is cancelled.
	s3 := newFakeS3(t, func(ctx context.Context, gz *gzip.Writer, flush func()) error {
		if _, err := writeLines(gz, 0, 256<<20); err != nil {
			return err
		}
		flush()

		<-ctx.Done()
		return ctx.Err()
	})
	server := newStreamTestServer(t, s3, 30*time.Second)

	conn := server.dialGet(t)
	require.NoError(t, conn.SetReadDeadline(time.Now().Add(5*time.Second)))
	_, err := io.ReadFull(conn, make([]byte, 64<<10))
	require.NoError(t, err)

	// Stall long enough for the handler to block writing to the full connection.
	time.Sleep(time.Second)
	require.NoError(t, conn.SetLinger(0))
	require.NoError(t, conn.Close())

	requireClosedWithin(t, server.handlerDone, 2*time.Second, "handler did not return after the client disconnected")
	requireClosedWithin(t, s3.ctxDone, 2*time.Second, "storage request was not cancelled")
	require.Eventually(t, func() bool { return readAheadGoroutines() == 0 }, 2*time.Second, 50*time.Millisecond,
		"pgzip readahead goroutine still running")
}

func Test__PullLogs__StorageStallThenDisconnect(t *testing.T) {
	s3 := newFakeS3(t, func(ctx context.Context, gz *gzip.Writer, flush func()) error {
		if _, err := writeLines(gz, 0, 2<<20); err != nil {
			return err
		}
		flush()

		<-ctx.Done()
		return ctx.Err()
	})
	server := newStreamTestServer(t, s3, 30*time.Second)

	conn := server.dialGet(t)

	// Keep reading for a second, so only the storage side is stalled.
	require.NoError(t, conn.SetReadDeadline(time.Now().Add(time.Second)))
	n, _ := io.Copy(io.Discard, conn)
	require.Greater(t, n, int64(1<<20), "client should get the first block before the storage stalls")
	require.NoError(t, conn.Close())

	requireClosedWithin(t, s3.ctxDone, 2*time.Second, "storage request was not cancelled")
	requireClosedWithin(t, server.handlerDone, 2*time.Second, "handler did not return after the client disconnected")
	require.Eventually(t, func() bool { return readAheadGoroutines() == 0 }, 2*time.Second, 50*time.Millisecond,
		"pgzip readahead goroutine still running")
}
