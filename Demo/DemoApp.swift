import MachineSpeedContainment
import SwiftUI

// MachineSpeedContainment demo.
//
// Everything below the UI is the real library: the edge is the library's
// in-process `EdgeGuard`, the device side is `CredentialVault`,
// `ContainmentController`, `ProtectedClient` and `ToolGate`. Two things are
// stand-ins and are labelled as such on screen: the "server" runs inside the
// app, and the agent's tool calls are scripted (no model is called), so the
// gate's behaviour can be shown deterministically.

@main
struct ContainmentDemoApp: App {
    @State private var model = DemoModel()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
        }
    }
}

/// Launch with `-demo <mode>` to open straight into one scenario
/// (used for the README screenshots).
enum DemoMode: String {
    case none, drill, naive, approval, contained, restricted
    /// Exercise the button flows end to end without tapping: Send $25 twenty
    /// times on the real clock; revoke, review, sign in again; and answer the
    /// approval card with Approve or Deny.
    case burst, release, approve, deny

    static var fromLaunchArguments: DemoMode {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-demo"), index + 1 < arguments.count,
              let mode = DemoMode(rawValue: arguments[index + 1])
        else { return .none }
        return mode
    }
}
