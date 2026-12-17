# plugin-composition Specification

## Purpose

Lets plugins build on each other (for example, Obsidian using the Knowledge plugin's search) through declared services. Dependencies are validated, and when a dependency is missing, the dependent plugin degrades predictably instead of breaking.

## Requirements

### Requirement: Plugins can provide and require services
A plugin MAY declare services it provides and services it requires. A plugin that requires a service SHALL receive the provider's implementation when the providing plugin is enabled.

#### Scenario: Required service is resolved
- **WHEN** plugin A provides a service and plugin B requires it, and both are enabled
- **THEN** plugin B can use plugin A's service

### Requirement: Dependency problems are detected at startup
At startup the app SHALL validate the plugin dependency graph. A plugin whose required service has no provider, or whose dependencies form a cycle, SHALL be loaded in a degraded state, and its features that need the service SHALL be unavailable.

#### Scenario: Missing provider
- **WHEN** a plugin requires a service that no registered plugin provides
- **THEN** the plugin is marked degraded with the reason "missing service <name>"

#### Scenario: Dependency cycle
- **WHEN** plugins require each other's services in a cycle
- **THEN** every plugin in the cycle is marked degraded with the reason "dependency cycle"
- **AND** the app still starts

### Requirement: Disabling a provider degrades its dependents gracefully
When the user disables a plugin that provides a service, the plugins that require that service SHALL keep working without the features that need it. Settings SHALL explain what is unavailable and why.

#### Scenario: Provider disabled
- **WHEN** plugin A provides a service required by plugin B, and the user disables plugin A
- **THEN** plugin B stays enabled, its features that need the service become unavailable, and Settings explains this

#### Scenario: Provider re-enabled
- **WHEN** the user re-enables plugin A
- **THEN** plugin B's dependent features become available again without restarting the app
