package commands

import (
	"fmt"

	"github.com/dokku/docker-port-forward/portforward"
	"github.com/josegonzalez/cli-skeleton/command"
	"github.com/posener/complete"
	flag "github.com/spf13/pflag"
)

// PortForwardListCommand lists helper sidecar containers and whether they
// can still reach their target.
type PortForwardListCommand struct {
	command.Meta

	name   string
	stale  bool
	target string
}

func (c *PortForwardListCommand) Name() string {
	return "port-forward list"
}

func (c *PortForwardListCommand) Synopsis() string {
	return "List port-forward helper containers"
}

func (c *PortForwardListCommand) Help() string {
	return command.CommandHelp(c)
}

func (c *PortForwardListCommand) Examples() []command.Example {
	return []command.Example{
		{
			Description: "List all helpers",
			Command:     fmt.Sprintf("%s %s", c.AppName(), c.Name()),
		},
		{
			Description: "List helpers for a specific target",
			Command:     fmt.Sprintf("%s %s --target abc123", c.AppName(), c.Name()),
		},
		{
			Description: "Show a specific helper by name",
			Command:     fmt.Sprintf("%s %s --name port-forward-mydb-a9c2", c.AppName(), c.Name()),
		},
		{
			Description: "List helpers that can't reach their target",
			Command:     fmt.Sprintf("%s %s --stale", c.AppName(), c.Name()),
		},
	}
}

func (c *PortForwardListCommand) Arguments() []command.Argument {
	return []command.Argument{}
}

func (c *PortForwardListCommand) AutocompleteArgs() complete.Predictor {
	return complete.PredictNothing
}

func (c *PortForwardListCommand) FlagSet() *flag.FlagSet {
	f := c.Meta.FlagSet(c.Name(), command.FlagSetClient)
	f.StringVar(&c.name, "name", "", "only show the helper with this container name")
	f.BoolVar(&c.stale, "stale", false, "only show helpers that can no longer reach their target")
	f.StringVar(&c.target, "target", "", "only show helpers for the given target container id or name")
	return f
}

func (c *PortForwardListCommand) AutocompleteFlags() complete.Flags {
	return command.MergeAutocompleteFlags(
		c.Meta.AutocompleteFlags(command.FlagSetClient),
		complete.Flags{
			"--name":   complete.PredictAnything,
			"--stale":  complete.PredictNothing,
			"--target": complete.PredictAnything,
		},
	)
}

func (c *PortForwardListCommand) Run(args []string) int {
	return command.Execute(c, args, c.run)
}

func (c *PortForwardListCommand) run(arguments map[string]command.Argument) error {
	helpers, err := portforward.List(c.Context, portforward.ListOptions{
		Name:   c.name,
		Stale:  c.stale,
		Target: c.target,
	})
	if err != nil {
		return err
	}

	if len(helpers) == 0 {
		c.Ui.Info("No helper containers found.")
		return nil
	}
	for _, h := range helpers {
		c.Ui.Output(formatHelperRow(h, true))
	}
	return nil
}
