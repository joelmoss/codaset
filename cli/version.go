package main

// version is the release tag without its leading "v". GoReleaser sets it with
// -ldflags "-X main.version={{ .Version }}"; local builds report "dev".
var version = "dev"
