
#!/bin/bash
set -e

# Rails initializes the config gem and loads all Medusa settings,
# including config/settings.yml and environment-specific overrides.
# Do not load settings before Rails initialization because
# settings.yml contains Rails-dependent expressions.

# Execute the original Docker command.
exec "$@"
