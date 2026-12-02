package main

import (
	"reflect"
	"testing"
)

func TestNormalizePortForwardShorthands(t *testing.T) {
	tests := []struct {
		name string
		args []string
		want []string
	}{
		{
			name: "detach shorthand",
			args: []string{"port-forward", "-d", "my-container", "80"},
			want: []string{"port-forward", "--detach", "my-container", "80"},
		},
		{
			name: "bool cluster",
			args: []string{"port-forward", "-qd", "my-container"},
			want: []string{"port-forward", "--quiet", "--detach", "my-container"},
		},
		{
			name: "value in cluster",
			args: []string{"port-forward", "-pdev", "my-container"},
			want: []string{"port-forward", "--project-name=dev", "my-container"},
		},
		{
			name: "value after cluster",
			args: []string{"port-forward", "-df", "compose.yml", "service/web"},
			want: []string{"port-forward", "--detach", "--file=compose.yml", "service/web"},
		},
		{
			name: "value with equals",
			args: []string{"port-forward", "-p=dev", "my-container"},
			want: []string{"port-forward", "--project-name=dev", "my-container"},
		},
		{
			name: "long flag value is joined",
			args: []string{"port-forward", "--name", "-d", "my-container"},
			want: []string{"port-forward", "--name=-d", "my-container"},
		},
		{
			name: "long bool flag is left alone",
			args: []string{"port-forward", "--detach", "my-container"},
			want: []string{"port-forward", "--detach", "my-container"},
		},
		{
			name: "unknown shorthand is left alone",
			args: []string{"port-forward", "-h"},
			want: []string{"port-forward", "-h"},
		},
		{
			name: "debug before the command",
			args: []string{"-d", "port-forward", "-d", "my-container"},
			want: []string{"--debug", "port-forward", "--detach", "my-container"},
		},
		{
			name: "stops at double dash",
			args: []string{"port-forward", "my-container", "--", "-d"},
			want: []string{"port-forward", "my-container", "--", "-d"},
		},
		{
			name: "cleanup keeps framework flags",
			args: []string{"port-forward", "cleanup", "-d"},
			want: []string{"port-forward", "cleanup", "-d"},
		},
		{
			name: "list keeps framework flags",
			args: []string{"port-forward", "list", "-d"},
			want: []string{"port-forward", "list", "-d"},
		},
		{
			name: "other commands are left alone",
			args: []string{"version", "-d"},
			want: []string{"version", "-d"},
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got := normalizePortForwardShorthands(tt.args)
			if !reflect.DeepEqual(got, tt.want) {
				t.Fatalf("normalizePortForwardShorthands(%q) = %q, want %q", tt.args, got, tt.want)
			}
		})
	}
}
