# 3D Foundry Module bridge

A small Foundry VTT module for the 3D Foundry Module project. It turns on Foundry's module messaging so the Godot game clients and the rules bot can talk through Foundry's own connection, with no extra ports. It adds nothing to Foundry's interface and does nothing on its own.

## Install

In Foundry's setup screen: Add-on Modules, Install Module, then paste this manifest URL and press Install:

```
https://github.com/TheOtherFawkes/foundry3d/releases/latest/download/module.json
```

Then enable **3D Foundry Module bridge** in your world under Game Settings, Manage Modules.

## Releasing a new version

Publish a GitHub release with a tag like `v0.2.1`. The release workflow builds `module.zip`, sets the version and download link in `module.json`, and attaches both to the release. Foundry picks up the update from the manifest URL.
