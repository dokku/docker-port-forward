package main

import (
	"context"
	"os"
	"strings"

	"github.com/dokku/docker-port-forward/commands"

	"github.com/josegonzalez/cli-skeleton/command"
	"github.com/mitchellh/cli"
	flag "github.com/spf13/pflag"
)

// AppName is the binary / plugin name.
var AppName = "docker-port-forward"

// Version is injected at build time.
var Version string

func main() {
	os.Exit(Run(os.Args[1:]))
}

// Run executes the specified subcommand and returns an exit code.
func Run(args []string) int {
	// When invoked by `docker pf ...`, Docker CLI prepends the
	// plugin name as argv[1] and sets DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND.
	// Strip "pf" and implicitly route to the "port-forward" subcommand so
	// users type `docker pf TARGET ...` instead of `docker pf port-forward TARGET ...`.
	if os.Getenv("DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND") != "" &&
		len(args) > 0 && args[0] == "pf" {
		args = append([]string{"port-forward"}, args[1:]...)
	}

	args = normalizePortForwardShorthands(args)

	return command.Main(context.Background(), AppName, Version, args, Commands,
		command.WithUi(func(u cli.Ui) cli.Ui {
			return command.HumanZerologUiWithFields(u, make(map[string]interface{}, 0))
		}),
		// wait for attached helpers to be removed after an interrupt
		command.WithGracePeriod(0),
	)
}

// Commands returns the subcommand factory map for the CLI.
func Commands(ctx context.Context, meta command.Meta) map[string]cli.CommandFactory {
	return map[string]cli.CommandFactory{
		"port-forward": func() (cli.Command, error) {
			return &commands.PortForwardCommand{Meta: meta}, nil
		},
		"port-forward cleanup": func() (cli.Command, error) {
			return &commands.PortForwardCleanupCommand{Meta: meta}, nil
		},
		"port-forward list": func() (cli.Command, error) {
			return &commands.PortForwardListCommand{Meta: meta}, nil
		},
		"docker-cli-plugin-metadata": func() (cli.Command, error) {
			return &commands.DockerCliPluginMetadataCommand{Meta: meta}, nil
		},
		"version": func() (cli.Command, error) {
			return &command.VersionCommand{Meta: meta}, nil
		},
	}
}

// portForwardShorthands maps the short flags of `port-forward` to their long
// names.
var portForwardShorthands = map[byte]string{
	'd': "detach",
	'f': "file",
	'p': "project-name",
	'q': "quiet",
}

// normalizePortForwardShorthands rewrites the short flags of `port-forward`
// to their long form, and joins value-taking long flags to their value.
//
// The cli framework scans every argument for its own flags before any
// command parses them, and reads `-d` as `--debug`. On `port-forward`, `-d`
// means `--detach`, so it is rewritten before the framework sees it. A `-d`
// placed before the command keeps its framework meaning.
func normalizePortForwardShorthands(args []string) []string {
	commandIndex := -1
	for i, arg := range args {
		if !strings.HasPrefix(arg, "-") {
			commandIndex = i
			break
		}
	}
	if commandIndex == -1 || args[commandIndex] != "port-forward" {
		return args
	}
	if commandIndex+1 < len(args) {
		switch args[commandIndex+1] {
		case "cleanup", "list":
			return args
		}
	}

	flags := (&commands.PortForwardCommand{}).FlagSet()

	result := make([]string, 0, len(args))
	for _, arg := range args[:commandIndex] {
		if arg == "-d" {
			arg = "--debug"
		}
		result = append(result, arg)
	}
	result = append(result, args[commandIndex])

	rest := args[commandIndex+1:]
	for i := 0; i < len(rest); i++ {
		arg := rest[i]
		if arg == "--" {
			result = append(result, rest[i:]...)
			break
		}

		if strings.HasPrefix(arg, "--") {
			name, _, hasValue := strings.Cut(arg[2:], "=")
			if f := flags.Lookup(name); f != nil && takesValue(f) && !hasValue && i+1 < len(rest) {
				result = append(result, arg+"="+rest[i+1])
				i++
				continue
			}
			result = append(result, arg)
			continue
		}

		if !strings.HasPrefix(arg, "-") || arg == "-" {
			result = append(result, arg)
			continue
		}

		expanded, consumedNext, ok := expandShorthandCluster(arg[1:], rest[i+1:], flags)
		if !ok {
			result = append(result, arg)
			continue
		}
		result = append(result, expanded...)
		if consumedNext {
			i++
		}
	}

	return result
}

// expandShorthandCluster expands a cluster of short flags, such as `qd` or
// `pdev`, into long flags. It reports whether the next argument was used as
// a value, and false when the cluster holds an unknown short flag.
func expandShorthandCluster(cluster string, next []string, flags *flag.FlagSet) ([]string, bool, bool) {
	var expanded []string
	for j := 0; j < len(cluster); j++ {
		name, ok := portForwardShorthands[cluster[j]]
		if !ok {
			return nil, false, false
		}

		f := flags.Lookup(name)
		if f == nil || !takesValue(f) {
			expanded = append(expanded, "--"+name)
			continue
		}

		value := strings.TrimPrefix(cluster[j+1:], "=")
		if j+1 < len(cluster) {
			return append(expanded, "--"+name+"="+value), false, true
		}
		if len(next) > 0 {
			return append(expanded, "--"+name+"="+next[0]), true, true
		}
		return append(expanded, "--"+name), false, true
	}
	return expanded, false, true
}

// takesValue reports whether a flag requires a value.
func takesValue(f *flag.Flag) bool {
	return f.NoOptDefVal == ""
}
