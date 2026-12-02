package commands

import (
	"encoding/json"
	"fmt"

	"github.com/josegonzalez/cli-skeleton/command"
	"github.com/posener/complete"
	flag "github.com/spf13/pflag"
)

// DockerCliPluginMetadataCommand exposes metadata to the Docker CLI plugin host.
type DockerCliPluginMetadataCommand struct {
	command.Meta
}

// PluginMetadata is the JSON structure Docker CLI expects.
type PluginMetadata struct {
	SchemaVersion    string `json:"SchemaVersion"`
	Vendor           string `json:"Vendor"`
	Version          string `json:"Version"`
	ShortDescription string `json:"ShortDescription"`
}

func (c *DockerCliPluginMetadataCommand) Name() string {
	return "docker-cli-plugin-metadata"
}

// Hidden keeps the command out of the command list, since it is meant for
// the Docker CLI rather than for users.
func (c *DockerCliPluginMetadataCommand) Hidden() bool {
	return true
}

func (c *DockerCliPluginMetadataCommand) Synopsis() string {
	return "Prints the metadata for the Docker CLI plugin"
}

func (c *DockerCliPluginMetadataCommand) Help() string {
	return command.CommandHelp(c)
}

func (c *DockerCliPluginMetadataCommand) Examples() []command.Example {
	return []command.Example{
		{
			Description: "Prints the metadata for the Docker CLI plugin",
			Command:     fmt.Sprintf("%s %s", c.AppName(), c.Name()),
		},
	}
}

func (c *DockerCliPluginMetadataCommand) Arguments() []command.Argument {
	return []command.Argument{}
}

func (c *DockerCliPluginMetadataCommand) AutocompleteArgs() complete.Predictor {
	return complete.PredictNothing
}

func (c *DockerCliPluginMetadataCommand) FlagSet() *flag.FlagSet {
	return c.Meta.FlagSet(c.Name(), command.FlagSetClient)
}

func (c *DockerCliPluginMetadataCommand) AutocompleteFlags() complete.Flags {
	return command.MergeAutocompleteFlags(
		c.Meta.AutocompleteFlags(command.FlagSetClient),
		complete.Flags{},
	)
}

func (c *DockerCliPluginMetadataCommand) Run(args []string) int {
	return command.Execute(c, args, c.run)
}

func (c *DockerCliPluginMetadataCommand) run(arguments map[string]command.Argument) error {
	metadata := PluginMetadata{
		SchemaVersion:    "0.1.0",
		Vendor:           "Jose Diaz-Gonzalez",
		Version:          c.Version(),
		ShortDescription: "Forward one or more local ports to a container",
	}

	jsonData, err := json.MarshalIndent(metadata, "", "  ")
	if err != nil {
		return fmt.Errorf("Error marshaling metadata: %w", err)
	}

	fmt.Println(string(jsonData))
	return nil
}
