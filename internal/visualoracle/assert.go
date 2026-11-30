package visualoracle

import (
	"fmt"
	"strconv"
	"strings"
)

// AssertionResult reports the outcome of a single declarative visual assertion.
type AssertionResult struct {
	Expression string  `json:"expression"`
	Passed     bool    `json:"passed"`
	Reason     string  `json:"reason,omitempty"`
	FailRect   *[4]int `json:"fail_rect,omitempty"`
}

// EvaluateAssertions evaluates declarative visual assertion expressions against
// an AuditReport, optional DiffReport, and accessibility nodes.
//
// Supported assertions:
//   - "not_blank"
//   - "has_marks"
//   - "no_placeholders"
//   - "no_black_bars"
//   - "no_overlaps"
//   - "no_clipping"
//   - "changed_from_prev"
//   - "colored_pixels >= <N>" (and >, <=, <)
//   - "content_coverage >= <N>" (and >, <=, <)
//   - "contrast >= <N>" (and >, <=, <)
//   - "text '<substr>' visible"
//   - "role '<role>' exists"
//   - "ssim >= <N>" (and >, <=, <)
//   - "delta_e <= <N>" (and <, >=, >)
//   - "changed_pct <= <N>" (and <, >=, >)
func EvaluateAssertions(exprs []string, audit AuditReport, diff *DiffReport, nodes []Node, scale float64) []AssertionResult {
	if scale <= 0 {
		scale = 1.0
	}
	results := make([]AssertionResult, 0, len(exprs))
	for _, raw := range exprs {
		results = append(results, evalOne(raw, audit, diff, nodes, scale))
	}
	return results
}

func evalOne(raw string, audit AuditReport, diff *DiffReport, nodes []Node, scale float64) AssertionResult {
	expr := strings.TrimSpace(raw)
	lower := strings.ToLower(expr)

	switch lower {
	case "not_blank":
		if !audit.Blank {
			return AssertionResult{Expression: expr, Passed: true}
		}
		return AssertionResult{
			Expression: expr,
			Passed:     false,
			Reason:     fmt.Sprintf("frame is blank (%d colored pixels)", audit.ColoredPixels),
		}

	case "has_marks":
		const minMarkPixels = 120
		if !audit.Blank && audit.ColoredPixels >= minMarkPixels {
			return AssertionResult{Expression: expr, Passed: true}
		}
		return AssertionResult{
			Expression: expr,
			Passed:     false,
			Reason:     fmt.Sprintf("no colored marks detected (%d colored pixels < %d; possible empty Chart3D/RealityKit plot)", audit.ColoredPixels, minMarkPixels),
		}

	case "no_placeholders":
		if audit.PlaceholderYellowPixels <= 40 && findIssue(audit.Issues, "placeholder_yellow") == nil {
			return AssertionResult{Expression: expr, Passed: true}
		}
		return AssertionResult{
			Expression: expr,
			Passed:     false,
			Reason:     fmt.Sprintf("detected %d placeholder-yellow pixels", audit.PlaceholderYellowPixels),
		}

	case "no_black_bars":
		if iss := findIssue(audit.Issues, "large_black_region"); iss != nil {
			r := iss.Rect
			return AssertionResult{
				Expression: expr,
				Passed:     false,
				Reason:     iss.Message,
				FailRect:   rectPtrIfNonZero(r),
			}
		}
		return AssertionResult{Expression: expr, Passed: true}

	case "no_overlaps":
		if iss := findIssue(audit.Issues, "sibling_overlap"); iss != nil {
			r := iss.Rect
			return AssertionResult{
				Expression: expr,
				Passed:     false,
				Reason:     iss.Message,
				FailRect:   rectPtrIfNonZero(r),
			}
		}
		return AssertionResult{Expression: expr, Passed: true}

	case "no_clipping":
		if iss := findIssue(audit.Issues, "out_of_bounds"); iss != nil {
			r := iss.Rect
			return AssertionResult{
				Expression: expr,
				Passed:     false,
				Reason:     iss.Message,
				FailRect:   rectPtrIfNonZero(r),
			}
		}
		if iss := findIssue(audit.Issues, "intrinsic_overflow"); iss != nil {
			return AssertionResult{
				Expression: expr,
				Passed:     false,
				Reason:     iss.Message,
			}
		}
		return AssertionResult{Expression: expr, Passed: true}

	case "changed_from_prev":
		if diff == nil {
			return AssertionResult{
				Expression: expr,
				Passed:     false,
				Reason:     "no previous diff available",
			}
		}
		if diff.ChangedPct > 0 {
			return AssertionResult{Expression: expr, Passed: true}
		}
		return AssertionResult{
			Expression: expr,
			Passed:     false,
			Reason:     "frame is identical to previous frame (0.00% changed)",
		}
	}

	// "text '...' visible"
	if strings.HasPrefix(lower, "text ") && strings.HasSuffix(lower, " visible") {
		inner := strings.TrimSpace(expr[len("text ") : len(expr)-len(" visible")])
		want, ok := unquoteAssertionArg(inner)
		if !ok {
			return AssertionResult{Expression: expr, Passed: false, Reason: "expected quoted text argument"}
		}
		for _, n := range nodes {
			if n.Width <= 0 || n.Height <= 0 {
				continue
			}
			if strings.Contains(n.Label, want) || strings.Contains(n.Title, want) || strings.Contains(n.Value, want) {
				return AssertionResult{Expression: expr, Passed: true}
			}
		}
		return AssertionResult{
			Expression: expr,
			Passed:     false,
			Reason:     fmt.Sprintf("text %q not visible in %d accessibility nodes", want, len(nodes)),
		}
	}

	// "role '...' exists"
	if strings.HasPrefix(lower, "role ") && strings.HasSuffix(lower, " exists") {
		inner := strings.TrimSpace(expr[len("role ") : len(expr)-len(" exists")])
		want, ok := unquoteAssertionArg(inner)
		if !ok {
			return AssertionResult{Expression: expr, Passed: false, Reason: "expected quoted role argument"}
		}
		wantLower := strings.ToLower(want)
		wantAX := wantLower
		if !strings.HasPrefix(wantAX, "ax") {
			wantAX = "ax" + wantLower
		}
		for _, n := range nodes {
			rl := strings.ToLower(n.Role)
			if rl == wantLower || rl == wantAX {
				return AssertionResult{Expression: expr, Passed: true}
			}
		}
		return AssertionResult{
			Expression: expr,
			Passed:     false,
			Reason:     fmt.Sprintf("role %q not found in %d accessibility nodes", want, len(nodes)),
		}
	}

	// Numeric metric comparisons: "<metric> <op> <value>"
	if metric, op, val, ok := parseMetricComparison(lower); ok {
		switch metric {
		case "colored_pixels":
			if compareFloat(float64(audit.ColoredPixels), op, val) {
				return AssertionResult{Expression: expr, Passed: true}
			}
			return AssertionResult{
				Expression: expr,
				Passed:     false,
				Reason:     fmt.Sprintf("colored_pixels %d fails %s %.0f", audit.ColoredPixels, op, val),
			}
		case "content_coverage":
			if compareFloat(audit.ContentCoveragePct, op, val) {
				return AssertionResult{Expression: expr, Passed: true}
			}
			return AssertionResult{
				Expression: expr,
				Passed:     false,
				Reason:     fmt.Sprintf("content_coverage %.2f%% fails %s %.2f%%", audit.ContentCoveragePct, op, val),
			}
		case "contrast":
			for _, iss := range audit.Issues {
				if iss.Code != "low_contrast" {
					continue
				}
				// Parse measured ratio from message if present, else treat as failing.
				if ratio, parsed := parseContrastFromMessage(iss.Message); parsed {
					if !compareFloat(ratio, op, val) {
						r := iss.Rect
						return AssertionResult{
							Expression: expr,
							Passed:     false,
							Reason:     fmt.Sprintf("measured contrast %.2f fails %s %.2f (%s)", ratio, op, val, iss.Message),
							FailRect:   rectPtrIfNonZero(r),
						}
					}
				} else {
					r := iss.Rect
					return AssertionResult{
						Expression: expr,
						Passed:     false,
						Reason:     iss.Message,
						FailRect:   rectPtrIfNonZero(r),
					}
				}
			}
			return AssertionResult{Expression: expr, Passed: true}

		case "ssim":
			if diff == nil {
				return AssertionResult{Expression: expr, Passed: false, Reason: "no diff report available"}
			}
			if compareFloat(diff.SSIM, op, val) {
				return AssertionResult{Expression: expr, Passed: true}
			}
			r := diff.ChangedRect
			return AssertionResult{
				Expression: expr,
				Passed:     false,
				Reason:     fmt.Sprintf("SSIM %.4f fails %s %.4f", diff.SSIM, op, val),
				FailRect:   rectPtrIfNonZero(r),
			}

		case "delta_e":
			if diff == nil {
				return AssertionResult{Expression: expr, Passed: false, Reason: "no diff report available"}
			}
			if compareFloat(diff.MeanDeltaE, op, val) {
				return AssertionResult{Expression: expr, Passed: true}
			}
			r := diff.ChangedRect
			return AssertionResult{
				Expression: expr,
				Passed:     false,
				Reason:     fmt.Sprintf("mean deltaE %.2f fails %s %.2f", diff.MeanDeltaE, op, val),
				FailRect:   rectPtrIfNonZero(r),
			}

		case "changed_pct":
			if diff == nil {
				return AssertionResult{Expression: expr, Passed: false, Reason: "no diff report available"}
			}
			if compareFloat(diff.ChangedPct, op, val) {
				return AssertionResult{Expression: expr, Passed: true}
			}
			r := diff.ChangedRect
			return AssertionResult{
				Expression: expr,
				Passed:     false,
				Reason:     fmt.Sprintf("changed_pct %.2f%% fails %s %.2f%%", diff.ChangedPct, op, val),
				FailRect:   rectPtrIfNonZero(r),
			}
		}
	}

	return AssertionResult{
		Expression: expr,
		Passed:     false,
		Reason:     fmt.Sprintf("unknown assertion %q", expr),
	}
}

func findIssue(issues []AuditIssue, code string) *AuditIssue {
	for i := range issues {
		if issues[i].Code == code {
			return &issues[i]
		}
	}
	return nil
}

func rectPtrIfNonZero(r [4]int) *[4]int {
	if r[2] <= 0 || r[3] <= 0 {
		return nil
	}
	cp := r
	return &cp
}

func unquoteAssertionArg(s string) (string, bool) {
	if len(s) >= 2 && ((s[0] == '\'' && s[len(s)-1] == '\'') || (s[0] == '"' && s[len(s)-1] == '"')) {
		return s[1 : len(s)-1], true
	}
	return "", false
}

func parseMetricComparison(s string) (metric, op string, val float64, ok bool) {
	for _, candidateOp := range []string{">=", "<=", ">", "<", "=="} {
		idx := strings.Index(s, candidateOp)
		if idx < 0 {
			continue
		}
		lhs := strings.TrimSpace(s[:idx])
		rhs := strings.TrimSpace(s[idx+len(candidateOp):])
		rhs = strings.TrimSuffix(rhs, "%")
		v, err := strconv.ParseFloat(rhs, 64)
		if err != nil || lhs == "" {
			return "", "", 0, false
		}
		return lhs, candidateOp, v, true
	}
	return "", "", 0, false
}

func compareFloat(lhs float64, op string, rhs float64) bool {
	switch op {
	case ">=":
		return lhs >= rhs
	case ">":
		return lhs > rhs
	case "<=":
		return lhs <= rhs
	case "<":
		return lhs < rhs
	case "==":
		return lhs == rhs
	}
	return false
}

func parseContrastFromMessage(msg string) (float64, bool) {
	// Matches "low contrast 2.15:1 ..."
	idx := strings.Index(msg, ":1")
	if idx <= 0 {
		return 0, false
	}
	start := idx - 1
	for start >= 0 && ((msg[start] >= '0' && msg[start] <= '9') || msg[start] == '.') {
		start--
	}
	numStr := msg[start+1 : idx]
	v, err := strconv.ParseFloat(numStr, 64)
	if err != nil {
		return 0, false
	}
	return v, true
}
