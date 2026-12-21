package capture_test

import (
	"context"
	"errors"
	"fmt"

	"github.com/tmc/swiftpreview/capture"
)

func ExampleNewRecipe() {
	r, err := capture.NewRecipe("../examples/devloop", "Still.swift", capture.Options{
		Name: "Handoff", Assets: []string{"Sources/Routes/Fixtures/handoff.json"},
	})
	if err != nil {
		fmt.Println(err)
		return
	}
	fmt.Println(r.File, len(r.Inputs))
	// Output: Still.swift 3
}

func ExampleRender() {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	_, err := capture.Render(ctx, "Card.swift", capture.Options{Names: []string{"Ready", "Empty"}})
	fmt.Println(errors.Is(err, context.Canceled))
	// Output: true
}
