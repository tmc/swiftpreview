//go:build darwin && arm64

package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"path/filepath"

	"github.com/tmc/swiftpreview/capture"
)

func runReplay(args []string) error {
	fs := flag.NewFlagSet("replay", flag.ContinueOnError)
	root := fs.String("root", ".", "project root for relative fixture inputs")
	out := fs.String("out", "", "new directory for captures and receipts")
	if err := fs.Parse(args); err != nil {
		return err
	}
	if fs.NArg() == 0 || *out == "" {
		return fmt.Errorf("usage: swiftpreview replay -out dir [-root project] record.json ...")
	}
	var recipes []capture.Recipe
	for _, path := range fs.Args() {
		b, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		var record capture.Record
		if err := json.Unmarshal(b, &record); err != nil {
			return fmt.Errorf("%s: %w", path, err)
		}
		recipes = append(recipes, record.Recipe)
	}
	bin, err := os.Executable()
	if err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	results, err := capture.Series(ctx, *root, bin, *out, recipes)
	if err != nil {
		return err
	}
	sheet, err := os.Create(filepath.Join(*out, "contact.png"))
	if err != nil {
		return err
	}
	defer sheet.Close()
	clip, err := os.Create(filepath.Join(*out, "clip.gif"))
	if err != nil {
		return err
	}
	defer clip.Close()
	return capture.Review(sheet, clip, results)
}
