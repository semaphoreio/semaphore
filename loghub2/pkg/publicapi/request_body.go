package publicapi

import (
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"

	"github.com/klauspost/compress/gzip"
	"github.com/renderedtext/go-watchman"
)

var errUnsupportedContentEncoding = errors.New("unsupported content encoding")
var errDecodedBodyTooLarge = errors.New("decoded body too large")

// readLogsBody returns the request body, decoding it if it is gzip-encoded.
// A decoded body is capped at maxDecodedBytes: a job's whole log must fit
// in that space, so a larger body could never be stored.
func readLogsBody(r *http.Request, maxDecodedBytes int64) ([]byte, error) {
	switch strings.ToLower(strings.TrimSpace(r.Header.Get("Content-Encoding"))) {
	case "", "identity":
		return io.ReadAll(r.Body)

	case "gzip", "x-gzip":
		body, err := readGzip(r.Body, maxDecodedBytes)
		if err == nil {
			_ = watchman.Increment("logs.push.gzip")
		}

		return body, err

	default:
		return nil, errUnsupportedContentEncoding
	}
}

func readGzip(body io.Reader, maxDecodedBytes int64) ([]byte, error) {
	reader, err := gzip.NewReader(body)
	if err != nil {
		return nil, fmt.Errorf("bad gzip body: %w", err)
	}

	defer reader.Close()

	decoded, err := io.ReadAll(io.LimitReader(reader, maxDecodedBytes+1))
	if err != nil {
		return nil, fmt.Errorf("bad gzip body: %w", err)
	}

	if int64(len(decoded)) > maxDecodedBytes {
		return nil, errDecodedBodyTooLarge
	}

	return decoded, nil
}
