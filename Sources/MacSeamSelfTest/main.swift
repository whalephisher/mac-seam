import Foundation

let mode = CommandLine.arguments.dropFirst().first ?? "engine"
switch mode {
case "engine":
    exit(runEngineChecks() ? 0 : 1)
case "live":
    exit(runLiveChecks() ? 0 : 1)
case "dock":
    exit(runDockChecks() ? 0 : 1)
case "boundaries":
    exit(runRealBoundaryChecks() ? 0 : 1)
default:
    print("usage: MacSeamSelfTest engine|live|dock|boundaries")
    exit(2)
}
