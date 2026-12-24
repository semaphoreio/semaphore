package jobs

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

const (
	maxLogScanBytes      = 64 << 20
	maxLogEventBytes     = 1 << 20
	maxLogLineBytes      = 16 << 10
	maxCacheableLogBytes = 1 << 20
	stringHeaderBytes    = 16
	lineTruncatedSuffix  = "… [line truncated]"
)

var (
	errLogResponseTooLarge = fmt.Errorf("log response exceeded %d bytes size limit", maxLogScanBytes)
	errLogEventTooLarge    = fmt.Errorf("log event exceeded %d bytes size limit", maxLogEventBytes)
)

// selfHostedHTTPClient is reused across download calls to enable connection
// pooling and avoid creating a new transport per invocation.
var selfHostedHTTPClient = &http.Client{Timeout: 30 * time.Second}

type logEvent struct {
	Output string `json:"output"`
}

type logResponse struct {
	Events []logEvent `json:"events"`
}

type selfHostedLog struct {
	preview []string
	// totalLines is a lower bound when the scan stopped right after the requested page.
	totalLines int
	// allLines is nil when the log is too large to cache.
	allLines []string
}

// downloadSelfHostedLogs streams the log and keeps only the page at
// startingLine (-1 means the latest lines), so memory does not grow with log size.
func downloadSelfHostedLogs(ctx context.Context, logsURL string, startingLine int) (selfHostedLog, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, logsURL, nil) // #nosec G107 -- URL is constructed from trusted internal sources
	if err != nil {
		return selfHostedLog{}, fmt.Errorf("failed to create log download request: %w", err)
	}

	resp, err := selfHostedHTTPClient.Do(req)
	if err != nil {
		return selfHostedLog{}, fmt.Errorf("failed to download logs: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		_, _ = io.Copy(io.Discard, resp.Body) // drain body so the connection can be reused
		return selfHostedLog{}, fmt.Errorf("log download returned HTTP %d", resp.StatusCode)
	}

	collector := newLogCollector(startingLine)
	if err := scanLogEvents(resp.Body, collector.write); err != nil {
		return selfHostedLog{}, fmt.Errorf("failed to parse log response JSON: %w", err)
	}
	return collector.finish(), nil
}

// scanLogEvents decodes {"events":[...]} one event at a time until onOutput returns false.
func scanLogEvents(body io.Reader, onOutput func(string) bool) error {
	reader := &boundedLogReader{reader: body, totalLeft: maxLogScanBytes, eventLeft: maxLogEventBytes}
	decoder := json.NewDecoder(reader)

	if err := expectDelim(decoder, '{'); err != nil {
		return err
	}
	for decoder.More() {
		key, err := decoder.Token()
		if err != nil {
			return err
		}
		if key != "events" {
			var ignored json.RawMessage
			if err := decoder.Decode(&ignored); err != nil {
				return err
			}
			continue
		}

		if err := expectDelim(decoder, '['); err != nil {
			return err
		}
		for decoder.More() {
			var event logEvent
			if err := decoder.Decode(&event); err != nil {
				return err
			}
			reader.eventLeft = maxLogEventBytes
			if !onOutput(event.Output) {
				return nil
			}
		}
		if err := expectDelim(decoder, ']'); err != nil {
			return err
		}
	}
	return expectDelim(decoder, '}')
}

func expectDelim(decoder *json.Decoder, want json.Delim) error {
	token, err := decoder.Token()
	if errors.Is(err, io.EOF) {
		return io.ErrUnexpectedEOF
	}
	if err != nil {
		return err
	}
	if token != want {
		return fmt.Errorf("expected %q, got %v", want.String(), token)
	}
	return nil
}

// boundedLogReader caps the whole response and, because json.Decoder buffers
// a full value before decoding it, the bytes read for any single event.
type boundedLogReader struct {
	reader    io.Reader
	totalLeft int
	eventLeft int
}

func (r *boundedLogReader) Read(p []byte) (int, error) {
	if r.totalLeft <= 0 {
		return 0, errLogResponseTooLarge
	}
	if r.eventLeft <= 0 {
		return 0, errLogEventTooLarge
	}
	n, err := r.reader.Read(p[:min(len(p), r.totalLeft, r.eventLeft)])
	r.totalLeft -= n
	r.eventLeft -= n
	return n, err
}

type logCollector struct {
	startingLine int
	page         []string
	totalLines   int

	allLines  []string
	allBytes  int
	cacheable bool

	line          []byte
	lineTruncated bool
}

func newLogCollector(startingLine int) *logCollector {
	return &logCollector{startingLine: startingLine, cacheable: true}
}

// write consumes a chunk of output and reports whether more is needed.
func (c *logCollector) write(output string) bool {
	for {
		chunk, rest, foundNewline := strings.Cut(output, "\n")
		c.appendToLine(chunk)
		if !foundNewline {
			break
		}
		c.endLine()
		output = rest
	}
	return c.cacheable || c.startingLine < 0 || c.totalLines-c.startingLine <= maxLogPreviewLines
}

func (c *logCollector) appendToLine(chunk string) {
	if room := maxLogLineBytes - len(c.line); len(chunk) > room {
		chunk = chunk[:room]
		c.lineTruncated = true
	}
	c.line = append(c.line, chunk...)
}

func (c *logCollector) endLine() {
	index := c.totalLines
	inPage := c.startingLine < 0 || (index >= c.startingLine && index-c.startingLine < maxLogPreviewLines)

	if inPage || c.cacheable {
		line := string(c.line)
		if c.lineTruncated {
			line = strings.ToValidUTF8(line, "") + lineTruncatedSuffix
		}
		if inPage {
			c.addToPage(index, line)
		}
		c.addToCacheable(line)
	}

	c.totalLines++
	c.line = c.line[:0]
	c.lineTruncated = false
}

// addToPage uses page as a ring buffer when collecting the latest lines.
func (c *logCollector) addToPage(index int, line string) {
	if len(c.page) < maxLogPreviewLines {
		c.page = append(c.page, line)
		return
	}
	c.page[index%maxLogPreviewLines] = line
}

func (c *logCollector) addToCacheable(line string) {
	if !c.cacheable {
		return
	}
	c.allBytes += len(line) + stringHeaderBytes
	if c.allBytes > maxCacheableLogBytes {
		c.cacheable = false
		c.allLines = nil
		return
	}
	c.allLines = append(c.allLines, line)
}

func (c *logCollector) finish() selfHostedLog {
	if len(c.line) > 0 {
		c.endLine()
	}

	preview := c.page
	if c.startingLine < 0 && c.totalLines > maxLogPreviewLines {
		oldest := c.totalLines % maxLogPreviewLines
		preview = append(append([]string(nil), c.page[oldest:]...), c.page[:oldest]...)
	}
	return selfHostedLog{preview: preview, totalLines: c.totalLines, allLines: c.allLines}
}
