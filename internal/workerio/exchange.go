// Package workerio exchanges newline-delimited messages with a render worker.
package workerio

import (
	"bufio"
	"context"
	"io"
)

// Exchange writes a complete request line and reads one reply. On error the
// caller must terminate the worker and close both pipes before reusing it.
func Exchange(ctx context.Context, in io.Writer, out *bufio.Reader, request []byte) ([]byte, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	type result struct {
		line []byte
		err  error
	}
	done := make(chan result, 1)
	// A stalled worker can block a large request before we even start
	// reading. Keep both operations under the same deadline.
	go func() {
		if _, err := in.Write(request); err != nil {
			done <- result{err: err}
			return
		}
		line, err := out.ReadBytes('\n')
		done <- result{line, err}
	}()
	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	case r := <-done:
		return r.line, r.err
	}
}
