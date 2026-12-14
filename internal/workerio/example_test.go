package workerio_test

import (
	"bufio"
	"bytes"
	"context"
	"fmt"
	"strings"

	"github.com/tmc/swiftpreview/internal/workerio"
)

func ExampleExchange() {
	var in bytes.Buffer
	out := bufio.NewReader(strings.NewReader("{\"ok\":true}\n"))
	reply, err := workerio.Exchange(context.Background(), &in, out, []byte("{\"op\":\"ping\"}\n"))
	fmt.Printf("%s%s%v\n", in.String(), reply, err)
	// Output:
	// {"op":"ping"}
	// {"ok":true}
	// <nil>
}
