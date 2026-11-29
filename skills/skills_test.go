package skills

import (
	"reflect"
	"strings"
	"testing"
)

func TestLoad(t *testing.T) {
	cat, err := load()
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, s := range cat {
		names = append(names, s.Name)
		if s.Frontmatter["name"] != s.Name {
			t.Errorf("%s: frontmatter name = %q", s.Name, s.Frontmatter["name"])
		}
		if !strings.Contains(s.Description, "Use when") {
			t.Errorf("%s: description does not say when to use it: %q", s.Name, s.Description)
		}
		if len(s.Files) == 0 || s.Files[0] != "SKILL.md" {
			t.Errorf("%s: Files = %v, want SKILL.md first", s.Name, s.Files)
		}
		body, err := Read(s.Name)
		if err != nil {
			t.Errorf("Read(%q): %v", s.Name, err)
		}
		if body == "" || strings.HasPrefix(body, "---") {
			t.Errorf("Read(%q) = %.40q, want body without frontmatter", s.Name, body)
		}
	}
	want := []string{
		"preview-rules",
		"rapid-preview-workflow",
		"swift-charts-design",
		"swift-conventions",
		"swiftui-gallery-annotations",
		"swiftui-visual-qa",
	}
	if !reflect.DeepEqual(names, want) {
		t.Errorf("names = %v, want %v", names, want)
	}
	if !reflect.DeepEqual(Catalog(), cat) {
		t.Error("Catalog() differs from load()")
	}
}

func TestReadFile(t *testing.T) {
	tests := []struct {
		name, file string
		ok         bool
	}{
		{"preview-rules", "SKILL.md", true},
		{"preview-rules", "missing.md", false},
		{"does-not-exist", "SKILL.md", false},
		{"preview-rules", "../swift-conventions/SKILL.md", false},
		{"preview-rules/..", "swift-conventions/SKILL.md", false},
		{"", "preview-rules/SKILL.md", false},
	}
	for _, tt := range tests {
		data, err := ReadFile(tt.name, tt.file)
		if (err == nil) != tt.ok {
			t.Errorf("ReadFile(%q, %q) error = %v, want ok=%v", tt.name, tt.file, err, tt.ok)
		}
		if tt.ok && !strings.HasPrefix(string(data), "---\n") {
			t.Errorf("ReadFile(%q, %q) does not start with frontmatter", tt.name, tt.file)
		}
	}
}

func TestParseFrontmatter(t *testing.T) {
	tests := []struct {
		name    string
		in      string
		want    map[string]string
		body    string
		wantErr bool
	}{
		{
			name: "plain",
			in:   "---\nname: x\ndescription: y\n---\nbody\n",
			want: map[string]string{"name": "x", "description": "y"},
			body: "body\n",
		},
		{
			name: "quoted",
			in:   "---\nname: 'it''s'\ndescription: \"a: b #c\"\n---\n",
			want: map[string]string{"name": "it's", "description": "a: b #c"},
		},
		{
			name: "comments and blanks",
			in:   "---\n# note\n\nname: x\n---\n",
			want: map[string]string{"name": "x"},
		},
		{name: "missing", in: "# title\n", wantErr: true},
		{name: "unterminated", in: "---\nname: x\n", wantErr: true},
		{name: "not key value", in: "---\njust text\n---\n", wantErr: true},
		{name: "nested", in: "---\nmeta:\n  a: b\n---\n", wantErr: true},
		{name: "bad quote", in: "---\nname: \"x\\q\"\n---\n", wantErr: true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			fm, body, err := parseFrontmatter([]byte(tt.in))
			if (err != nil) != tt.wantErr {
				t.Fatalf("err = %v, wantErr %v", err, tt.wantErr)
			}
			if tt.wantErr {
				return
			}
			if !reflect.DeepEqual(fm, tt.want) {
				t.Errorf("fields = %v, want %v", fm, tt.want)
			}
			if string(body) != tt.body {
				t.Errorf("body = %q, want %q", body, tt.body)
			}
		})
	}
}

func TestLookup(t *testing.T) {
	tests := []struct {
		in, want string
	}{
		{"preview-rules", "preview-rules"},
		{"preview_rules", "preview-rules"},
		{"preview-rules.md", "preview-rules"},
		{" swift_charts_design ", "swift-charts-design"},
		{"nope", ""},
		{"", ""},
	}
	for _, tt := range tests {
		sk, ok := Lookup(tt.in)
		if ok != (tt.want != "") || sk.Name != tt.want {
			t.Errorf("Lookup(%q) = %q, %v; want %q", tt.in, sk.Name, ok, tt.want)
		}
	}
}
