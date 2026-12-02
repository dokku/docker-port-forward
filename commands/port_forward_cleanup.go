package commands

import (
	"fmt"

	"github.com/dokku/docker-port-forward/portforward"
	"github.com/josegonzalez/cli-skeleton/command"
	"github.com/posener/complete"
	flag "github.com/spf13/pflag"
)

// PortForwardCleanupCommand removes leftover helper sidecar containers.
type PortForwardCleanupCommand struct {
	command.Meta

	dryRun bool
	name   string
	stale  bool
	target string
}

func (c *PortForwardCleanupCommand) Name() string {
	return "port-forward cleanup"
}

func (c *PortForwardCleanupCommand) Synopsis() string {
	return "Remove leftover port-forward helper containers"
}

func (c *PortForwardCleanupCommand) Help() string {
	return command.CommandHelp(c)
}

func (c *PortForwardCleanupCommand) Examples() []command.Example {
	return []command.Example{
		{
			Description: "Remove all stale helpers",
			Command:     fmt.Sprintf("%s %s", c.AppName(), c.Name()),
		},
		{
			Description: "Preview what would be removed",
			Command:     fmt.Sprintf("%s %s --dry-run", c.AppName(), c.Name()),
		},
		{
			Description: "Remove only helpers for a specific target",
			Command:     fmt.Sprintf("%s %s --target abc123", c.AppName(), c.Name()),
		},
		{
			Description: "Remove a specific helper by name",
			Command:     fmt.Sprintf("%s %s --name port-forward-mydb-a9c2", c.AppName(), c.Name()),
		},
		{
			Description: "Remove helpers that can't reach their target",
			Command:     fmt.Sprintf("%s %s --stale", c.AppName(), c.Name()),
		},
	}
}

func (c *PortForwardCleanupCommand) Arguments() []command.Argument {
	return []command.Argument{}
}

func (c *PortForwardCleanupCommand) AutocompleteArgs() complete.Predictor {
	return complete.PredictNothing
}

func (c *PortForwardCleanupCommand) FlagSet() *flag.FlagSet {
	f := c.Meta.FlagSet(c.Name(), command.FlagSetClient)
	f.BoolVar(&c.dryRun, "dry-run", false, "list helpers that would be removed without removing them")
	f.StringVar(&c.name, "name", "", "only act on the helper with this container name")
	f.BoolVar(&c.stale, "stale", false, "only act on helpers that can no longer reach their target")
	f.StringVar(&c.target, "target", "", "only act on helpers for the given target container id or name")
	return f
}

func (c *PortForwardCleanupCommand) AutocompleteFlags() complete.Flags {
	return command.MergeAutocompleteFlags(
		c.Meta.AutocompleteFlags(command.FlagSetClient),
		complete.Flags{
			"--dry-run": complete.PredictNothing,
			"--name":    complete.PredictAnything,
			"--stale":   complete.PredictNothing,
			"--target":  complete.PredictAnything,
		},
	)
}

func (c *PortForwardCleanupCommand) Run(args []string) int {
	return command.Execute(c, args, c.run)
}

func (c *PortForwardCleanupCommand) run(arguments map[string]command.Argument) error {
	result, err := portforward.Cleanup(c.Context, portforward.CleanupOptions{
		DryRun: c.dryRun,
		Name:   c.name,
		Stale:  c.stale,
		Target: c.target,
		Logger: c.Ui,
	})
	if err != nil {
		return err
	}

	if len(result.Helpers) == 0 {
		c.Ui.Info("No helper containers found.")
		return nil
	}

	for _, h := range result.Helpers {
		c.Ui.Output(formatHelperRow(h, false))
	}

	if c.dryRun {
		c.Ui.Output(fmt.Sprintf("--dry-run: would remove %d helper container(s)", len(result.Helpers)))
		return nil
	}

	c.Ui.Output(fmt.Sprintf("Removed %d of %d helper container(s).", result.Removed, len(result.Helpers)))
	if result.Removed != len(result.Helpers) {
		// the summary above already reports the failure
		return &command.ExitStatus{Code: 1}
	}
	return nil
}

// formatHelperRow renders one helper for `cleanup` and `list` output. The
// detailed form adds the network and address the helper dials, and the
// source range when the helper has one. A stale helper always ends with its
// stale reason.
func formatHelperRow(h portforward.Helper, detailed bool) string {
	row := fmt.Sprintf("%s  name=%s target=%s ports=%s",
		truncateID(h.ID), h.Name, truncateID(h.Target), h.Ports)
	if detailed {
		row += fmt.Sprintf(" bindings=%s network=%s address=%s", h.Bindings, h.TargetNetwork, h.TargetAddress)
		if h.SourceRange != "" {
			row += fmt.Sprintf(" source-range=%s", h.SourceRange)
		}
	}
	if h.Stale {
		row += fmt.Sprintf(" stale=%q", h.StaleReason)
	}
	return row
}

func truncateID(id string) string {
	if len(id) > 12 {
		return id[:12]
	}
	return id
}
