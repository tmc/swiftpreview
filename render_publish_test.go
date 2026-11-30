package main

import (
	"slices"
	"testing"
)

func TestPreviewsIn(t *testing.T) {
	results := []cliRenderedPreview{
		{Index: 0, Name: "Session", Location: "/x/AgentSession.swift:10"},
		{Index: 1, Name: "Chat", Location: "/x/agentui/Chat.swift:571"},
		{Index: 2, Name: "Primitives", Location: "Primitives.swift:3"},
		{Index: 3, Name: "Unknown"},
	}
	tests := []struct {
		name  string
		files []string
		want  []string
	}{
		{"drops dep previews", []string{"examples/AgentSession.swift"}, []string{"Session", "Unknown"}},
		{"keeps every listed file", []string{"AgentSession.swift", "Chat.swift"}, []string{"Session", "Chat", "Unknown"}},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var got []string
			for _, r := range previewsIn(tt.files, results) {
				got = append(got, r.Name)
			}
			if !slices.Equal(got, tt.want) {
				t.Errorf("previewsIn = %q, want %q", got, tt.want)
			}
		})
	}
}
