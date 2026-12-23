# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.2.0] - 2026-12-23

### Added
- MIT license

### Changed
- The app icon shows a hand-drawn light bulb from Doodle Icons on operun magenta

## [0.1.0] - 2026-12-17

### Added
- Menu bar app that recalls Hue scenes and smart scenes and turns rooms and zones off, from a list in `~/.config/operun-hue/config.json`
- Several bridges, for example office and home: the menu shows the items of the bridges that answer on the current network, grouped by room or zone
- "Pair Bridge…" finds the bridges on the network, waits for the link button and writes the bridge with all its scenes into the config file; pairing a bridge again keeps its menu items
- The app checks the bridges at launch, two seconds after a network change or wake from sleep, and when the menu opens if a bridge is not ready or was last checked more than 30 seconds ago
- The app accepts only the certificate a bridge presented when it was paired
- "Open at Login" in the menu
- `bin/build`, `bin/release` and a release workflow that publishes a DMG with install notes for each version tag
