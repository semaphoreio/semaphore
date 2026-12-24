package jobs

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/mark3labs/mcp-go/mcp"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// writeNumberedLog streams a loghub2-style response of lineCount fixed-width lines.
func writeNumberedLog(w io.Writer, lineCount int) {
	padding := strings.Repeat("x", 1000)
	_, _ = io.WriteString(w, `{"events":[`)
	for i := 0; i < lineCount; i++ {
		if i > 0 {
			_, _ = io.WriteString(w, ",")
		}
		_, _ = fmt.Fprintf(w, `{"event":"cmd_output","output":"line-%d %s\n"}`, i, padding)
	}
	_, _ = io.WriteString(w, `],"next": null}`)
}

func TestSelfHostedLogsServesLogsLargerThanTenMegabytes(t *testing.T) {
	const lineCount = 15000

	testCases := []struct {
		name       string
		cursor     string
		firstLine  int
		nextCursor string
	}{
		{name: "latest", cursor: "", firstLine: lineCount - 200, nextCursor: "14600"},
		{name: "cursor", cursor: "14000", firstLine: 14000, nextCursor: "13800"},
	}

	for _, tc := range testCases {
		t.Run(tc.name, func(t *testing.T) {
			env := newSelfHostedTestEnv(t, func(w http.ResponseWriter, _ *http.Request) {
				writeNumberedLog(w, lineCount)
			})
			args := map[string]any{"job_id": selfHostedTestJobID}
			if tc.cursor != "" {
				args["cursor"] = tc.cursor
			}

			_, result := callLogsHandler(t, env.Handler, args)

			require.Len(t, result.Preview, maxLogPreviewLines)
			assert.Equal(t, tc.firstLine, result.StartLine)
			assert.True(t, strings.HasPrefix(result.Preview[0], fmt.Sprintf("line-%d ", tc.firstLine)))
			assert.True(t, strings.HasPrefix(result.Preview[199], fmt.Sprintf("line-%d ", tc.firstLine+199)))
			assert.Equal(t, tc.nextCursor, result.NextCursor)
			assert.True(t, result.PreviewTruncated)
		})
	}
}

func TestSelfHostedLogsTruncatesVeryLongLines(t *testing.T) {
	env := newSelfHostedTestEnv(t, func(w http.ResponseWriter, _ *http.Request) {
		chunk := strings.Repeat("é", 5000)
		_ = json.NewEncoder(w).Encode(logResponse{Events: []logEvent{
			{Output: chunk}, {Output: chunk}, {Output: chunk + "\nnext\n"},
		}})
	})

	_, result := callLogsHandler(t, env.Handler, map[string]any{"job_id": selfHostedTestJobID})

	require.Len(t, result.Preview, 2)
	assert.Less(t, len(result.Preview[0]), 17<<10)
	assert.True(t, strings.HasPrefix(result.Preview[0], "éé"))
	assert.Contains(t, result.Preview[0], "[line truncated]")
	assert.NotContains(t, result.Preview[0], "\ufffd")
	assert.Equal(t, "next", result.Preview[1])
}

func TestSelfHostedLogsLimitsParallelDownloadsPerUser(t *testing.T) {
	var active, peak atomic.Int32
	downloader := func(context.Context, string, int) (selfHostedLog, error) {
		current := active.Add(1)
		defer active.Add(-1)
		seen := peak.Load()
		for current > seen && !peak.CompareAndSwap(seen, current) {
			seen = peak.Load()
		}
		time.Sleep(20 * time.Millisecond)
		return selfHostedLog{preview: []string{"ok"}, totalLines: 1}, nil
	}
	limiter := newDownloadLimiter(maxParallelDownloads, maxParallelDownloadsPerUser, time.Minute)

	var wg sync.WaitGroup
	for range 12 {
		// The stubs record requests without locking, so each caller gets its own.
		provider := newSelfHostedTestEnv(t, func(http.ResponseWriter, *http.Request) {}).Provider
		wg.Go(func() {
			req := mcp.CallToolRequest{Params: mcp.CallToolParams{Arguments: map[string]any{"job_id": selfHostedTestJobID}}}
			req.Header = http.Header{"X-Semaphore-User-Id": []string{selfHostedTestUser}}
			res, err := limitedLogsHandler(provider, downloader, limiter)(context.Background(), req)
			assert.NoError(t, err)
			assert.False(t, res.IsError)
		})
	}
	wg.Wait()

	assert.Equal(t, int32(maxParallelDownloadsPerUser), peak.Load())
}

func TestSelfHostedLogsAsksToRetryWhenDownloadsAreBusy(t *testing.T) {
	provider := newSelfHostedTestEnv(t, func(http.ResponseWriter, *http.Request) {}).Provider
	limiter := newDownloadLimiter(1, 1, time.Millisecond)
	_, err := limiter.acquire(context.Background(), selfHostedTestUser)
	require.NoError(t, err)
	downloader := func(context.Context, string, int) (selfHostedLog, error) {
		t.Error("download must not start without a slot")
		return selfHostedLog{}, nil
	}

	req := mcp.CallToolRequest{Params: mcp.CallToolParams{Arguments: map[string]any{"job_id": selfHostedTestJobID}}}
	req.Header = http.Header{"X-Semaphore-User-Id": []string{selfHostedTestUser}}
	res, err := limitedLogsHandler(provider, downloader, limiter)(context.Background(), req)

	require.NoError(t, err)
	assert.Contains(t, requireErrorText(t, res), "retry")
}

func TestSelfHostedLogsDoesNotCacheLargeLogs(t *testing.T) {
	var downloads atomic.Int32
	env := newSelfHostedTestEnv(t, func(w http.ResponseWriter, _ *http.Request) {
		downloads.Add(1)
		writeNumberedLog(w, 2000)
	})

	for range 2 {
		_, result := callLogsHandler(t, env.Handler, map[string]any{"job_id": selfHostedTestJobID})
		require.Len(t, result.Preview, maxLogPreviewLines)
	}

	assert.Equal(t, int32(2), downloads.Load())
}

func TestSelfHostedLogsHandlesMaxIntCursor(t *testing.T) {
	env := newSelfHostedTestEnv(t, func(w http.ResponseWriter, _ *http.Request) {
		writeNumberedLog(w, 50)
	})

	for range 2 { // second call is served from the cache
		_, result := callLogsHandler(t, env.Handler, map[string]any{
			"job_id": selfHostedTestJobID, "cursor": fmt.Sprint(math.MaxInt),
		})
		assert.Empty(t, result.Preview)
		assert.Equal(t, "0", result.NextCursor)
	}
}

func TestScanLogEvents(t *testing.T) {
	testCases := []struct {
		name    string
		body    io.Reader
		want    []string
		wantErr error
	}{
		{
			name: "ignoresOtherFieldsAndEventsWithoutOutput",
			body: strings.NewReader(`{"next":{"a":[1]},"events":[{"event":"cmd_started","directive":"ls"},{"output":"ok"}],"x":null}`),
			want: []string{"", "ok"},
		},
		{
			name:    "rejectsOversizedEvent",
			body:    strings.NewReader(`{"events":[{"output":"` + strings.Repeat("x", maxLogEventBytes) + `"}]}`),
			wantErr: errLogEventTooLarge,
		},
	}

	for _, tc := range testCases {
		t.Run(tc.name, func(t *testing.T) {
			var got []string
			err := scanLogEvents(tc.body, func(output string) bool {
				got = append(got, output)
				return true
			})
			require.ErrorIs(t, err, tc.wantErr)
			assert.Equal(t, tc.want, got)
		})
	}
}

func TestScanLogEventsRejectsResponseCutMidway(t *testing.T) {
	// The error for truncated JSON differs between Go versions.
	require.Error(t, scanLogEvents(strings.NewReader(`{"events":[{"output":"ok"}`), func(string) bool { return true }))
}

func TestScanLogEventsStopsAtTotalSizeLimit(t *testing.T) {
	event := `{"output":"` + strings.Repeat("x", 64<<10) + `"},`
	body := io.MultiReader(
		strings.NewReader(`{"events":[`),
		strings.NewReader(strings.Repeat(event, maxLogScanBytes/len(event)+1)),
	)

	err := scanLogEvents(body, func(string) bool { return true })

	require.ErrorIs(t, err, errLogResponseTooLarge)
}

func TestScanLogEventsStopsWhenPageIsComplete(t *testing.T) {
	collector := newLogCollector(0)
	collector.cacheable = false
	calls := 0

	err := scanLogEvents(strings.NewReader(`{"events":[`+strings.Repeat(`{"output":"a\n"},`, 1000)), func(output string) bool {
		calls++
		return collector.write(output)
	})

	require.NoError(t, err)
	assert.Equal(t, maxLogPreviewLines+1, calls)
	assert.Len(t, collector.finish().preview, maxLogPreviewLines)
}
