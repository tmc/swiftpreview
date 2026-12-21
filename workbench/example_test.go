//go:build darwin && arm64

package workbench_test

import (
	"context"
	"fmt"

	"github.com/tmc/swiftpreview/workbench"
	ui "github.com/tmc/swiftui"
)

func Example() {
	s, err := workbench.Open(context.Background(), workbench.Options{LiveData: true})
	if err != nil {
		fmt.Println(err)
		return
	}
	defer s.Close()
	revision, err := s.SetData("count", 200)
	fmt.Println(revision, err, s.Status().Requested)
	// Output: 1 <nil> 0
}

func ExampleSession_Canvas() {
	s, err := workbench.Open(context.Background(), workbench.Options{})
	if err != nil {
		fmt.Println(err)
		return
	}
	defer s.Close()
	win := ui.WindowConfig{ID: "preview", Render: func() ui.Viewable { return s.Canvas() }}
	fmt.Println(win.ID)
	// Output: preview
}

func ExampleSession_Annotate() {
	s, err := workbench.Open(context.Background(), workbench.Options{})
	if err != nil {
		fmt.Println(err)
		return
	}
	defer s.Close()
	if err := s.Annotate(workbench.Annotation{Note: "Check narrow width"}); err != nil {
		fmt.Println(err)
		return
	}
	fmt.Println(s.Annotations()[0].Note)
	fmt.Println(s.ClearAnnotations(), len(s.Annotations()))
	// Output:
	// Check narrow width
	// <nil> 0
}
