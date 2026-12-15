//go:build darwin && arm64

package main

import (
	"bytes"
	"encoding/json"
	"encoding/xml"
	"flag"
	"fmt"
	"image/png"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/tmc/swiftpreview/internal/visualoracle"
	ui "github.com/tmc/swiftui"
	"github.com/tmc/swiftui/preview"
)

type previewPragmas struct {
	Assertions  []string
	Variants    []string
	Audit       bool
	AuditLevel  string // "AA" or "AAA"
	Width       float64
	Height      float64
	Transparent bool
}

type testCaseResult struct {
	File       string                         `json:"file"`
	Preview    string                         `json:"preview"`
	Variant    string                         `json:"variant,omitempty"`
	Passed     bool                           `json:"passed"`
	DurationMS int64                          `json:"duration_ms"`
	PNGPath    string                         `json:"png_path,omitempty"`
	GoldenPath string                         `json:"golden_path,omitempty"`
	GoldenDiff *visualoracle.DiffReport       `json:"golden_diff,omitempty"`
	Audit      *visualoracle.AuditReport      `json:"audit,omitempty"`
	Assertions []visualoracle.AssertionResult `json:"assertions,omitempty"`
	Failures   []string                       `json:"failures,omitempty"`
}

type testSuiteReport struct {
	Total      int              `json:"total"`
	Passed     int              `json:"passed"`
	Failed     int              `json:"failed"`
	DurationMS int64            `json:"duration_ms"`
	Cases      []testCaseResult `json:"cases"`
}

type junitTestSuites struct {
	XMLName  xml.Name         `xml:"testsuites"`
	Tests    int              `xml:"tests,attr"`
	Failures int              `xml:"failures,attr"`
	Time     string           `xml:"time,attr"`
	Suites   []junitTestSuite `xml:"testsuite"`
}

type junitTestSuite struct {
	Name     string          `xml:"name,attr"`
	Tests    int             `xml:"tests,attr"`
	Failures int             `xml:"failures,attr"`
	Time     string          `xml:"time,attr"`
	Cases    []junitTestCase `xml:"testcase"`
}

type junitTestCase struct {
	Name      string        `xml:"name,attr"`
	Classname string        `xml:"classname,attr"`
	Time      string        `xml:"time,attr"`
	Failure   *junitFailure `xml:"failure,omitempty"`
}

type junitFailure struct {
	Message string `xml:"message,attr"`
	Body    string `xml:",chardata"`
}

func runTest(args []string) error {
	fs := flag.NewFlagSet("test", flag.ExitOnError)
	asJSON := fs.Bool("json", false, "output JSON test report")
	junitPath := fs.String("junit", "", "write JUnit XML report to path (use '-' for stdout)")
	goldenDir := fs.String("golden-dir", "", "directory containing golden reference PNGs")
	updateGolden := fs.Bool("update", false, "update golden PNGs in -golden-dir")
	cacheDir := fs.String("cache-dir", "", "compiled dylib cache directory")
	jobs := fs.Int("jobs", 0, "max swift-frontend parallel jobs (0 = default)")
	autoSPM := fs.Bool("auto-spm", true, "auto-discover SwiftPM package context")
	transparent := fs.Bool("transparent", false, "render previews with a transparent background")
	var depFiles stringSliceFlag
	fs.Var(&depFiles, "dep", "shared Swift dependency file (repeatable)")
	var metalFiles stringSliceFlag
	fs.Var(&metalFiles, "metal", "Metal shader source file (.metal) (repeatable)")
	if err := fs.Parse(args); err != nil {
		return err
	}

	if *asJSON && *junitPath == "-" {
		return fmt.Errorf("test: -json and -junit - both write to stdout")
	}
	roots := fs.Args()
	if len(roots) == 0 {
		roots = []string{"."}
	}
	files, err := discoverPreviewFiles(roots)
	if err != nil {
		return fmt.Errorf("test: discover previews: %w", err)
	}
	if len(files) == 0 {
		return fmt.Errorf("test: no Swift files containing #Preview found in %v", roots)
	}

	if *updateGolden && *goldenDir == "" {
		return fmt.Errorf("test: -update requires -golden-dir")
	}
	if *goldenDir != "" {
		if err := os.MkdirAll(*goldenDir, 0o755); err != nil {
			return fmt.Errorf("test: create golden dir: %w", err)
		}
	}

	outDir, err := os.MkdirTemp("", "swiftpreview-test-*")
	if err != nil {
		return fmt.Errorf("test: create temp dir: %w", err)
	}

	if !*asJSON {
		defer os.RemoveAll(outDir)
	}
	suiteStart := time.Now()
	var cases []testCaseResult

	ui.Main(func() {
		for _, file := range files {
			fail := func(err error) {
				cases = append(cases, testCaseResult{File: file, Preview: filepath.Base(file), Failures: []string{err.Error()}})
			}
			filePragmas, linePragmas, err := parsePreviewPragmasFile(file)
			if err != nil {
				fail(err)
				continue
			}
			directiveDeps, err := parseDepDirectives([]string{file})
			if err != nil {
				fail(err)
				continue
			}
			allDeps := mergeDepFiles(depFiles, directiveDeps, nil)
			directiveMetals, err := parseMetalDirectives(append([]string{file}, allDeps...))
			if err != nil {
				fail(err)
				continue
			}
			allMetals := mergeDepFiles(metalFiles, directiveMetals, nil)

			b, cErr := preview.CompileAndLoadWithOptions(preview.CompileOptions{
				CacheDir:        *cacheDir,
				DepFiles:        allDeps,
				MetalFiles:      allMetals,
				AutoSPM:         *autoSPM,
				Jobs:            *jobs,
				DisableHotPatch: true,
			}, file)
			if cErr != nil {
				fail(enrichCompileError(cErr, []string{file}, allDeps))
				continue
			}

			entries := filterEntriesForFiles(b.Entries(), []string{file}, false)
			if len(entries) == 0 {
				fail(fmt.Errorf("no previews found in %s", file))
				continue
			}
			for _, item := range entries {
				e := item.Entry
				p := mergePragmas(filePragmas, linePragmas[e.Line])
				if *transparent {
					p.Transparent = true
				}
				variants := p.Variants
				if len(variants) == 0 {
					variants = []string{""}
				}
				for _, variant := range variants {
					tc := runSinglePreviewTestCase(file, item.Index, e, p, variant, outDir, *goldenDir, *updateGolden)
					cases = append(cases, tc)
				}
			}
		}
	})

	finishTestCases(cases, *updateGolden)
	rep := testSuiteReport{
		Total:      len(cases),
		DurationMS: time.Since(suiteStart).Milliseconds(),
		Cases:      cases,
	}
	for _, tc := range cases {
		if tc.Passed {
			rep.Passed++
		} else {
			rep.Failed++
		}
	}

	if *junitPath != "" {
		xmlBytes, err := formatJUnitXML(rep)
		if err != nil {
			return fmt.Errorf("test: marshal junit xml: %w", err)
		}
		if *junitPath == "-" {
			if _, err := stdout.Write(xmlBytes); err != nil {
				return fmt.Errorf("test: write junit xml: %w", err)
			}
		} else {
			if err := os.MkdirAll(filepath.Dir(*junitPath), 0o755); err != nil {
				return fmt.Errorf("test: mkdir junit dir: %w", err)
			}
			if err := os.WriteFile(*junitPath, xmlBytes, 0o644); err != nil {
				return fmt.Errorf("test: write junit xml: %w", err)
			}
		}
	}

	if *asJSON {
		enc := json.NewEncoder(stdout)
		enc.SetIndent("", "  ")
		if err := enc.Encode(rep); err != nil {
			return fmt.Errorf("test: write json: %w", err)
		}
	} else if *junitPath != "-" {
		for _, tc := range rep.Cases {
			status := "PASS"
			if !tc.Passed {
				status = "FAIL"
			}
			label := tc.Preview
			if tc.Variant != "" {
				label += " [" + tc.Variant + "]"
			}
			fmt.Fprintf(stdout, "%s  %s (%s, %dms)\n", status, label, filepath.Base(tc.File), tc.DurationMS)
			for _, f := range tc.Failures {
				fmt.Fprintf(stdout, "      %s\n", f)
			}
		}
		fmt.Fprintf(stdout, "\n%d passed, %d failed (%d total) in %dms\n", rep.Passed, rep.Failed, rep.Total, rep.DurationMS)
	}

	if rep.Failed > 0 {
		return fmt.Errorf("test: %d of %d preview checks failed", rep.Failed, rep.Total)
	}
	return nil
}

func runSinglePreviewTestCase(file string, idx int, e *preview.Entry, p previewPragmas, variant, outDir, goldenDir string, updateGolden bool) testCaseResult {
	start := time.Now()
	tc := testCaseResult{
		File:    file,
		Preview: e.Name,
		Variant: variant,
		Passed:  true,
	}

	w, h := p.Width, p.Height
	explicitSize := w > 0 || h > 0
	if w <= 0 {
		w = 640
	}
	if h <= 0 {
		h = 480
	}
	_, scheme, dark := resolveRenderScheme("auto", e.PreferredColorScheme)
	axMode := false
	fit := false
	if !explicitSize && e.Layout == "fixed" && e.FixedWidth > 0 && e.FixedHeight > 0 {
		w, h = e.FixedWidth, e.FixedHeight
	} else if !explicitSize && e.Layout == "sizeThatFits" {
		fit = true
		w, h = 0, 0
	}

	if variant != "" {
		for _, tok := range strings.FieldsFunc(strings.ToLower(variant), func(r rune) bool {
			return r == '+' || r == '-' || r == ' '
		}) {
			switch tok {
			case "light":
				dark = false
				scheme = ui.ColorSchemeLight
			case "dark":
				dark = true
				scheme = ui.ColorSchemeDark
			case "compact", "small":
				w, h = 320, 240
			case "large", "wide":
				w, h = 960, 640
			case "ax", "accessibility", "hc":
				axMode = true
			case "fit":
				fit = true
			default:
				if vw, vh, ok := parseTestWxH(tok); ok {
					w, h = vw, vh
				}
			}
		}
	}

	ov := renderOverrides{
		Variant:           variant,
		AccessibilityMode: axMode,
		Fit:               fit,
	}
	pngName := overrideTaggedFilename(idx, e.Name, ov, ".png")
	pngPath := filepath.Join(outDir, sanitizeName(strings.TrimSuffix(filepath.Base(file), filepath.Ext(file)))+"-"+pngName)
	tc.PNGPath = pngPath

	res, rErr := ui.RenderHostingPNG(pngPath, e.View().ColorScheme(scheme), ui.RenderOptions{
		Width:                    w,
		Height:                   h,
		Scale:                    2,
		Fit:                      fit,
		ColorSpace:               "p3",
		Dark:                     dark,
		IncludeAccessibilityTree: p.Audit || len(p.Assertions) > 0 || goldenDir != "",
		AccessibilityMode:        axMode,
		TransparentBackground:    p.Transparent,
	})
	tc.DurationMS = time.Since(start).Milliseconds()
	if rErr != nil {
		tc.Passed = false
		tc.Failures = append(tc.Failures, fmt.Sprintf("render: %v", rErr))
		return tc
	}

	pngBytes, err := os.ReadFile(pngPath)
	if err != nil {
		tc.Passed = false
		tc.Failures = append(tc.Failures, fmt.Sprintf("read png: %v", err))
		return tc
	}
	img, err := png.Decode(bytes.NewReader(pngBytes))
	if err != nil {
		tc.Passed = false
		tc.Failures = append(tc.Failures, fmt.Sprintf("decode png: %v", err))
		return tc
	}

	nodes := make([]visualoracle.Node, len(res.AccessibilityNodes))
	for i, n := range res.AccessibilityNodes {
		nodes[i] = visualoracle.Node{
			Role: n.Role, Label: n.Label, Title: n.Title, Value: n.Value,
			X: n.X, Y: n.Y, Width: n.Width, Height: n.Height, Depth: n.Depth,
		}
	}

	level := p.AuditLevel
	if level == "" {
		level = "AA"
	}
	auditRep := visualoracle.Audit(img, pngBytes, nodes, 2, level)
	auditRep.RecordOverflow(res.Width, res.Height, res.FittingWidth, res.FittingHeight)
	if p.Audit {
		tc.Audit = &auditRep
		for _, iss := range auditRep.Issues {
			if iss.Severity == "warning" {
				continue
			}
			tc.Passed = false
			tc.Failures = append(tc.Failures, fmt.Sprintf("audit [%s]: %s", iss.Code, iss.Message))
		}
	}

	var diffPtr *visualoracle.DiffReport
	if goldenDir != "" {
		goldenPath := filepath.Join(goldenDir, filepath.Base(pngPath))
		tc.GoldenPath = goldenPath
		if !updateGolden {
			gBytes, gErr := os.ReadFile(goldenPath)
			if gErr != nil && !os.IsNotExist(gErr) {
				tc.Passed = false
				tc.Failures = append(tc.Failures, fmt.Sprintf("read golden: %v", gErr))
			} else if gErr != nil {
				tc.Passed = false
				tc.Failures = append(tc.Failures, fmt.Sprintf("missing golden %s (run with -update to create)", goldenPath))
			} else if gImg, dErr := png.Decode(bytes.NewReader(gBytes)); dErr != nil {
				tc.Passed = false
				tc.Failures = append(tc.Failures, fmt.Sprintf("decode golden %s: %v", goldenPath, dErr))
			} else {
				dr := visualoracle.CompareImages(gImg, img, nodes, 2, 2, 0.5)
				diffPtr = &dr
				tc.GoldenDiff = &dr
				if !dr.Passed {
					tc.Passed = false
					tc.Failures = append(tc.Failures, fmt.Sprintf("golden diff failed: changed=%.2f%% ssim=%.4f delta_e=%.2f", dr.ChangedPct, dr.SSIM, dr.MeanDeltaE))
				}
			}
		}
	}

	if len(p.Assertions) > 0 {
		results := visualoracle.EvaluateAssertions(p.Assertions, auditRep, diffPtr, nodes, 2)
		tc.Assertions = results
		for _, a := range results {
			if !a.Passed {
				tc.Passed = false
				tc.Failures = append(tc.Failures, fmt.Sprintf("assert %q: %s", a.Expression, a.Reason))
			}
		}
	}

	return tc
}

// Different source directories and variant labels can produce the same
// sanitized name. Check the entire suite before publishing any baselines.
func finishTestCases(cases []testCaseResult, update bool) {
	count := make(map[string]int)
	for _, tc := range cases {
		count[tc.PNGPath]++
	}
	for i := range cases {
		tc := &cases[i]
		if tc.PNGPath == "" {
			continue
		}
		if count[tc.PNGPath] > 1 {
			tc.Passed = false
			tc.Failures = append(tc.Failures, fmt.Sprintf("multiple test cases write %s", filepath.Base(tc.PNGPath)))
			tc.PNGPath = ""
			continue
		}
		if !update || !tc.Passed {
			continue
		}
		data, err := os.ReadFile(tc.PNGPath)
		if err == nil {
			err = writeGolden(tc.GoldenPath, data)
		}
		if err != nil {
			tc.Passed = false
			tc.Failures = append(tc.Failures, fmt.Sprintf("update golden: %v", err))
		}
	}
}

func writeGolden(path string, data []byte) error {
	f, err := os.CreateTemp(filepath.Dir(path), ".golden-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	if _, err = f.Write(data); err == nil {
		err = f.Chmod(0644)
	}
	if closeErr := f.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return err
	}
	return os.Rename(f.Name(), path)
}

func discoverPreviewFiles(roots []string) ([]string, error) {
	seen := make(map[string]bool)
	var files []string
	for _, root := range roots {
		info, err := os.Stat(root)
		if err != nil {
			return nil, err
		}
		if !info.IsDir() {
			if strings.HasSuffix(root, ".swift") {
				abs, err := filepath.Abs(root)
				if err != nil {
					return nil, err
				}
				if !seen[abs] {
					seen[abs] = true
					files = append(files, abs)
				}
			}
			continue
		}
		err = filepath.WalkDir(root, func(p string, d fs.DirEntry, wErr error) error {
			if wErr != nil {
				return wErr
			}
			if d.IsDir() {
				name := d.Name()
				if name == ".git" || name == ".build" || name == "DerivedData" || name == "node_modules" {
					return filepath.SkipDir
				}
				return nil
			}
			if !strings.HasSuffix(p, ".swift") {
				return nil
			}
			data, rErr := os.ReadFile(p)
			if rErr != nil {
				return rErr
			}
			if !bytes.Contains(data, []byte("#Preview")) {
				return nil
			}
			abs, err := filepath.Abs(p)
			if err != nil {
				return err
			}
			if !seen[abs] {
				seen[abs] = true
				files = append(files, abs)
			}
			return nil
		})
		if err != nil {
			return nil, err
		}
	}
	sort.Strings(files)
	return files, nil
}

// parsePreviewPragmasFile parses `// swiftpreview:...` pragmas from a Swift
// source file. Pragmas in the file header (before any non-comment code) apply
// to all previews in the file; pragmas immediately preceding a `#Preview` line
// apply to that preview's line number.
func parsePreviewPragmasFile(path string) (fileLevel previewPragmas, perLine map[int]previewPragmas, err error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return previewPragmas{}, nil, err
	}
	f, per := parsePreviewPragmas(string(data))
	return f, per, nil
}

func parsePreviewPragmas(src string) (fileLevel previewPragmas, perLine map[int]previewPragmas) {
	perLine = make(map[int]previewPragmas)

	var pending previewPragmas
	hasPending := false
	inHeader := true
	lineNum := 0

	for line := range strings.Lines(src) {
		lineNum++
		trimmed := strings.TrimSpace(line)
		if trimmed == "" {
			if inHeader && hasPending {
				fileLevel = mergePragmas(fileLevel, pending)
				pending = previewPragmas{}
				hasPending = false
			}
			continue
		}
		if strings.HasPrefix(trimmed, "//") {
			rest := strings.TrimSpace(strings.TrimPrefix(trimmed, "//"))
			if strings.HasPrefix(rest, "swiftpreview:") {
				applyPragmaLine(&pending, strings.TrimSpace(strings.TrimPrefix(rest, "swiftpreview:")))
				hasPending = true
			}
			continue
		}
		if strings.HasPrefix(trimmed, "#Preview") {
			inHeader = false
			if hasPending {
				perLine[lineNum] = pending
				pending = previewPragmas{}
				hasPending = false
			}
			continue
		}
		// Non-comment code line.
		if inHeader && hasPending {
			fileLevel = mergePragmas(fileLevel, pending)
		}
		inHeader = false
		pending = previewPragmas{}
		hasPending = false
	}
	return fileLevel, perLine
}

func applyPragmaLine(p *previewPragmas, directive string) {
	key, val, _ := strings.Cut(directive, " ")
	key = strings.ToLower(strings.TrimSpace(key))
	val = strings.TrimSpace(val)
	switch key {
	case "assert":
		if val != "" {
			p.Assertions = append(p.Assertions, val)
		}
	case "variants":
		for _, tok := range strings.Split(val, ",") {
			tok = strings.TrimSpace(tok)
			if tok != "" {
				p.Variants = append(p.Variants, tok)
			}
		}
	case "audit":
		p.Audit = true
		if strings.EqualFold(val, "AAA") {
			p.AuditLevel = "AAA"
		} else if p.AuditLevel == "" {
			p.AuditLevel = "AA"
		}
	case "size":
		if w, h, ok := parseTestWxH(strings.ToLower(val)); ok {
			p.Width = w
			p.Height = h
		}
	case "transparent":
		switch strings.ToLower(val) {
		case "false", "0", "off", "no":
			p.Transparent = false
		default:
			p.Transparent = true
		}
	}
}

func mergePragmas(base, over previewPragmas) previewPragmas {
	out := previewPragmas{
		Assertions:  append(append([]string(nil), base.Assertions...), over.Assertions...),
		Variants:    append(append([]string(nil), base.Variants...), over.Variants...),
		Audit:       base.Audit || over.Audit,
		AuditLevel:  base.AuditLevel,
		Width:       base.Width,
		Height:      base.Height,
		Transparent: base.Transparent || over.Transparent,
	}
	if over.AuditLevel != "" {
		out.AuditLevel = over.AuditLevel
	}
	if over.Width > 0 {
		out.Width = over.Width
	}
	if over.Height > 0 {
		out.Height = over.Height
	}
	return out
}

func parseTestWxH(s string) (float64, float64, bool) {
	wStr, hStr, ok := strings.Cut(s, "x")
	if !ok {
		return 0, 0, false
	}
	w, err1 := strconv.ParseFloat(strings.TrimSpace(wStr), 64)
	h, err2 := strconv.ParseFloat(strings.TrimSpace(hStr), 64)
	if err1 != nil || err2 != nil || w <= 0 || h <= 0 {
		return 0, 0, false
	}
	return w, h, true
}

func formatJUnitXML(rep testSuiteReport) ([]byte, error) {
	suite := junitTestSuite{
		Name:     "swiftpreview",
		Tests:    rep.Total,
		Failures: rep.Failed,
		Time:     fmt.Sprintf("%.3f", float64(rep.DurationMS)/1000.0),
		Cases:    make([]junitTestCase, 0, len(rep.Cases)),
	}
	for _, tc := range rep.Cases {
		name := tc.Preview
		if tc.Variant != "" {
			name += " [" + tc.Variant + "]"
		}
		jc := junitTestCase{
			Name:      name,
			Classname: filepath.Base(tc.File),
			Time:      fmt.Sprintf("%.3f", float64(tc.DurationMS)/1000.0),
		}
		if !tc.Passed {
			msg := "preview check failed"
			if len(tc.Failures) > 0 {
				msg = tc.Failures[0]
			}
			jc.Failure = &junitFailure{
				Message: msg,
				Body:    strings.Join(tc.Failures, "\n"),
			}
		}
		suite.Cases = append(suite.Cases, jc)
	}
	root := junitTestSuites{
		Tests:    rep.Total,
		Failures: rep.Failed,
		Time:     suite.Time,
		Suites:   []junitTestSuite{suite},
	}
	body, err := xml.MarshalIndent(root, "", "  ")
	if err != nil {
		return nil, err
	}
	return append([]byte(xml.Header), append(body, '\n')...), nil
}
