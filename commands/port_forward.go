package commands

import (
	"fmt"
	"strings"
	"time"

	"github.com/dokku/docker-port-forward/portforward"
	"github.com/josegonzalez/cli-skeleton/command"
	"github.com/posener/complete"
	flag "github.com/spf13/pflag"
)

// PortForwardCommand implements `docker port-forward`.
type PortForwardCommand struct {
	command.Meta

	addresses           []string
	detach              bool
	envFiles            []string
	extraLabels         []string
	files               []string
	helperImage         string
	logDriver           string
	logOpts             []string
	name                string
	network             string
	profiles            []string
	projectDirectory    string
	projectName         string
	pull                string
	restart             string
	skipPreflight       bool
	sourceRange         string
	tcpHalfCloseTimeout time.Duration
	runningTimeout      time.Duration
	udpTimeout          time.Duration
}

func (c *PortForwardCommand) Name() string {
	return "port-forward"
}

func (c *PortForwardCommand) Synopsis() string {
	return "Forward one or more local ports to a container"
}

func (c *PortForwardCommand) Help() string {
	return command.CommandHelp(c)
}

func (c *PortForwardCommand) Examples() []command.Example {
	return []command.Example{
		{
			Description: "Forward localhost:8080 to port 80 on a container",
			Command:     fmt.Sprintf("%s %s my-container 8080:80", c.AppName(), c.Name()),
		},
		{
			Description: "Use the same port locally and remotely",
			Command:     fmt.Sprintf("%s %s my-container 5000", c.AppName(), c.Name()),
		},
		{
			Description: "Forward an auto-allocated local port",
			Command:     fmt.Sprintf("%s %s my-container :5000", c.AppName(), c.Name()),
		},
		{
			Description: "Forward multiple ports at once",
			Command:     fmt.Sprintf("%s %s my-container 8080:80 5432:5432", c.AppName(), c.Name()),
		},
		{
			Description: "Auto-detect listening ports",
			Command:     fmt.Sprintf("%s %s my-container", c.AppName(), c.Name()),
		},
		{
			Description: "Run in the background",
			Command:     fmt.Sprintf("%s %s --detach --name mydb my-container 5432:5432", c.AppName(), c.Name()),
		},
		{
			Description: "Keep a detached helper from restarting",
			Command:     fmt.Sprintf("%s %s --detach --restart no my-container 5432:5432", c.AppName(), c.Name()),
		},
		{
			Description: "Forward to an explicit container by id",
			Command:     fmt.Sprintf("%s %s container/abc123 8080:80", c.AppName(), c.Name()),
		},
		{
			Description: "Forward to a Compose service",
			Command:     fmt.Sprintf("%s %s service/web 8080:80", c.AppName(), c.Name()),
		},
		{
			Description: "Bind all interfaces",
			Command:     fmt.Sprintf("%s %s --address 0.0.0.0 my-container 8080:80", c.AppName(), c.Name()),
		},
		{
			Description: "Add extra labels to the helper",
			Command:     fmt.Sprintf("%s %s --label team=backend --label env=dev my-container 8080:80", c.AppName(), c.Name()),
		},
		{
			Description: "Bind each port on its own address",
			Command:     fmt.Sprintf("%s %s my-container 127.0.0.1:8080:80 0.0.0.0:5432:5432", c.AppName(), c.Name()),
		},
		{
			Description: "Bind all interfaces, IPv4 and IPv6",
			Command:     fmt.Sprintf("%s %s --address '*' my-container 8080:80", c.AppName(), c.Name()),
		},
		{
			Description: "Bind one port on all interfaces",
			Command:     fmt.Sprintf("%s %s my-container :8080:80", c.AppName(), c.Name()),
		},
		{
			Description: "Wait for replies after a client half-closes",
			Command:     fmt.Sprintf("%s %s --detach --tcp-half-close-timeout 100000000s my-container 8080:80", c.AppName(), c.Name()),
		},
		{
			Description: "Forward a privileged port",
			Command:     fmt.Sprintf("%s %s --skip-preflight my-container 80:80", c.AppName(), c.Name()),
		},
		{
			Description: "Only accept clients from one network",
			Command:     fmt.Sprintf("%s %s --address 0.0.0.0 --source-range 10.0.0.0/8 my-container 5432:5432", c.AppName(), c.Name()),
		},
		{
			Description: "Configure the helper's logging",
			Command:     fmt.Sprintf("%s %s --detach --log-driver json-file --log-opt max-size=10m my-container 8080:80", c.AppName(), c.Name()),
		},
		{
			Description: "Forward a UDP port",
			Command:     fmt.Sprintf("%s %s my-container 53:53/udp", c.AppName(), c.Name()),
		},
		{
			Description: "Mix TCP and UDP in one command",
			Command:     fmt.Sprintf("%s %s my-container 8080:80 53:53/udp", c.AppName(), c.Name()),
		},
	}
}

func (c *PortForwardCommand) Arguments() []command.Argument {
	return []command.Argument{
		{
			Name:        "target",
			Description: "the target to forward to: container/<id-or-name>, service/<name>, or a bare name",
			Optional:    false,
			Type:        command.ArgumentString,
		},
		{
			Name:        "ports",
			Description: "zero or more port specs in [[ADDRESS:]LOCAL_PORT:]REMOTE_PORT[/udp] form; omit to auto-detect",
			Optional:    true,
			Type:        command.ArgumentList,
		},
	}
}

func (c *PortForwardCommand) AutocompleteArgs() complete.Predictor {
	return complete.PredictNothing
}

func (c *PortForwardCommand) FlagSet() *flag.FlagSet {
	// The framework flags are defined here instead of through
	// command.FlagSetClient, which takes -d for --debug, so that -d keeps
	// meaning --detach. Their values are resolved by the framework before
	// the command runs, and read with c.IsQuiet() and friends.
	f := c.Meta.FlagSet(c.Name(), command.FlagSetNone)
	f.BoolVar(new(bool), "no-color", false, "disable colored output; NO_COLOR or "+command.AppEnv(c.AppName(), "NO_COLOR")+" may also be set")
	f.BoolVar(new(bool), "no-input", false, "never prompt for input; fail instead when input is required")
	f.BoolVarP(new(bool), "quiet", "q", false, "only print essential output")
	f.BoolVar(new(bool), "debug", false, "print debugging output; DEBUG or "+command.AppEnv(c.AppName(), "DEBUG")+" may also be set")
	f.BoolVar(new(bool), "no-pager", false, "do not page long output")

	f.StringSliceVar(&c.addresses, "address", []string{"localhost"}, "addresses to listen on (comma-separated); may be repeated; \"*\" binds all interfaces (IPv4 and IPv6)")
	f.BoolVarP(&c.detach, "detach", "d", false, "run the helper container in the background and return immediately")
	f.DurationVar(&c.runningTimeout, "container-running-timeout", portforward.DefaultRunningTimeout, "how long to wait for the helper container to be running")
	f.StringSliceVar(&c.envFiles, "env-file", []string{}, "one or more paths to environment files (for compose interpolation)")
	f.StringSliceVar(&c.extraLabels, "label", []string{}, "extra labels to add to the helper container, in key=value form; may be repeated")
	f.StringSliceVarP(&c.files, "file", "f", []string{}, "one or more paths to Compose files (for service resolution)")
	f.StringVar(&c.helperImage, "helper-image", portforward.DefaultHelperImage, "image used for the sidecar helper container")
	f.StringVar(&c.logDriver, "log-driver", "", "Logging driver for the container")
	f.StringArrayVar(&c.logOpts, "log-opt", []string{}, "Log driver options")
	f.StringVar(&c.name, "name", "", "name to assign to the helper container; auto-generated when omitted")
	f.StringVar(&c.network, "network", "", "the target network for the helper to join; must not be internal (default: a non-internal network the target is on)")
	f.StringSliceVar(&c.profiles, "profile", []string{}, "one or more compose profiles to enable")
	f.StringVar(&c.projectDirectory, "project-directory", "", "the path to the compose project directory")
	f.StringVarP(&c.projectName, "project-name", "p", "", "the compose project name")
	f.StringVar(&c.pull, "pull", portforward.PullMissing, "pull policy for the helper image (always, missing, never)")
	f.BoolVar(&c.skipPreflight, "skip-preflight", false, "skip checking that host ports are free before creating the helper; needed for ports below 1024 when not running as root")
	f.StringVar(&c.sourceRange, "source-range", "", "only accept connections from clients in this IP address or CIDR; a single range")
	f.StringVar(&c.restart, "restart", "", "Restart policy to apply when a container exits (default \"unless-stopped\" with --detach, \"no\" otherwise)")
	f.DurationVar(&c.tcpHalfCloseTimeout, "tcp-half-close-timeout", 0, "how long each TCP forward waits for the other side after one side closes its write half (socat -t); 0 keeps socat's 0.5s default")
	f.DurationVar(&c.udpTimeout, "udp-timeout", portforward.DefaultUDPTimeout, "idle timeout applied to each UDP forward (socat -T)")
	return f
}

func (c *PortForwardCommand) AutocompleteFlags() complete.Flags {
	return command.MergeAutocompleteFlags(
		complete.Flags{
			"--no-color": complete.PredictNothing,
			"--no-input": complete.PredictNothing,
			"--quiet":    complete.PredictNothing,
			"-q":         complete.PredictNothing,
			"--debug":    complete.PredictNothing,
			"--no-pager": complete.PredictNothing,
		},
		complete.Flags{
			"--address":                   complete.PredictAnything,
			"--container-running-timeout": complete.PredictAnything,
			"--detach":                    complete.PredictNothing,
			"--env-file":                  complete.PredictFiles("*"),
			"--file":                      complete.PredictFiles("*"),
			"--helper-image":              complete.PredictAnything,
			"--label":                     complete.PredictAnything,
			"--log-driver":                complete.PredictAnything,
			"--log-opt":                   complete.PredictAnything,
			"--name":                      complete.PredictAnything,
			"--profile":                   complete.PredictAnything,
			"--network":                   complete.PredictAnything,
			"--project-directory":         complete.PredictDirs("*"),
			"--project-name":              complete.PredictAnything,
			"--pull":                      complete.PredictSet("always", "missing", "never"),
			"--restart":                   complete.PredictSet("no", "always", "unless-stopped", "on-failure"),
			"--skip-preflight":            complete.PredictNothing,
			"--source-range":              complete.PredictAnything,
			"--tcp-half-close-timeout":    complete.PredictAnything,
			"--udp-timeout":               complete.PredictAnything,
		},
	)
}

func (c *PortForwardCommand) Run(args []string) int {
	return command.Execute(c, args, c.run)
}

func (c *PortForwardCommand) run(arguments map[string]command.Argument) error {
	var ports []string
	if argument, ok := arguments["ports"]; ok {
		ports = argument.ListValue()
	}

	extraLabels, err := parseLabelFlags(c.extraLabels)
	if err != nil {
		return err
	}

	// c.Context is cancelled on SIGINT and SIGTERM
	_, err = portforward.Forward(c.Context, portforward.Options{
		Target:              arguments["target"].StringValue(),
		Ports:               ports,
		Addresses:           c.addresses,
		Detach:              c.detach,
		RestartPolicy:       c.restart,
		RunningTimeout:      c.runningTimeout,
		EnvFiles:            c.envFiles,
		Files:               c.files,
		HelperImage:         c.helperImage,
		Labels:              extraLabels,
		LogDriver:           c.logDriver,
		LogOpts:             parseLogOptFlags(c.logOpts),
		Name:                c.name,
		Network:             c.network,
		Profiles:            c.profiles,
		ProjectDirectory:    c.projectDirectory,
		ProjectName:         c.projectName,
		Pull:                c.pull,
		SkipPreflight:       c.skipPreflight,
		SourceRange:         c.sourceRange,
		TCPHalfCloseTimeout: c.tcpHalfCloseTimeout,
		UDPTimeout:          c.udpTimeout,
		Logger:              c.Ui,
	})
	return err
}

// parseLogOptFlags converts --log-opt key=value flags to a map the way
// `docker container create --log-opt` does: each value is cut on the first
// "=", and an entry without "=" maps to an empty value.
func parseLogOptFlags(in []string) map[string]string {
	if len(in) == 0 {
		return nil
	}
	out := make(map[string]string, len(in))
	for _, entry := range in {
		k, v, _ := strings.Cut(entry, "=")
		out[k] = v
	}
	return out
}

// parseLabelFlags parses --label key=value flags into a map, returning a clear
// error when a value is malformed.
func parseLabelFlags(in []string) (map[string]string, error) {
	if len(in) == 0 {
		return nil, nil
	}
	out := make(map[string]string, len(in))
	for _, entry := range in {
		parts := strings.SplitN(entry, "=", 2)
		if len(parts) != 2 || parts[0] == "" {
			return nil, fmt.Errorf("invalid --label value %q: expected key=value", entry)
		}
		out[parts[0]] = parts[1]
	}
	return out, nil
}
