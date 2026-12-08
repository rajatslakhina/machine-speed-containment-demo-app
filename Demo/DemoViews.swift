import MachineSpeedContainment
import SwiftUI

// MARK: - Views

struct ContentView: View {
    @Bindable var model: DemoModel
    private let mode = DemoMode.fromLaunchArguments

    var body: some View {
        NavigationStack {
            List {
                // In the drill and approval launch modes that section comes
                // first (with an inline title), so its header and content
                // are on screen without scrolling.
                if drillFirst { DrillSection(model: model).id("drill") }
                if agentFirst { AgentSection(model: model).id("agent") }
                StatusSection(model: model).id("status")
                LiveSection(model: model)
                if !agentFirst { AgentSection(model: model).id("agent") }
                if !drillFirst { DrillSection(model: model).id("drill") }
            }
            .navigationTitle("Containment")
            .navigationBarTitleDisplayMode(drillFirst || agentFirst ? .inline : .automatic)
            .task {
                await model.start()
                await runLaunchMode()
            }
        }
    }

    private var drillFirst: Bool { mode == .drill || mode == .naive }
    /// In the approval launch mode the agent section (with its header) is
    /// listed first, so the screenshot shows it without scrolling.
    private var agentFirst: Bool { mode == .approval || mode == .approve || mode == .deny }

    private func runLaunchMode() async {
        switch mode {
        case .none:
            break
        case .drill, .naive:
            model.drillAgainstNaiveStack = mode == .naive
            await model.runDrill()
        case .approval:
            await model.askAgentToTriageInbox()
        case .contained:
            await model.simulateServerRevocation()
            await model.sendPayment()
        case .restricted:
            await model.addNotesInABurst(6)
        case .burst:
            await model.sendPaymentsInABurst(20)
        case .release:
            await model.simulateServerRevocation()
            await model.releaseAfterReview()
            await model.signIn()
        case .approve, .deny:
            // Start the scripted turn, wait for its approval card, then
            // answer it the way the buttons do.
            let turn = Task { await model.askAgentToTriageInbox() }
            for _ in 0..<100 where model.approvals.pending == nil {
                try? await Task.sleep(for: .milliseconds(50))
            }
            model.approvals.answer(mode == .approve)
            await turn.value
        }
    }
}

struct StateBadge: View {
    let state: ContainmentState

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
            .accessibilityLabel("Containment state: \(title)")
    }

    private var title: String {
        switch state {
        case .normal: "Normal"
        case .restricted: "Restricted"
        case .contained: "Contained"
        case .awaitingSignIn: "Awaiting sign-in"
        }
    }

    private var symbol: String {
        switch state {
        case .normal: "checkmark.shield.fill"
        case .restricted: "exclamationmark.shield.fill"
        case .contained: "lock.shield.fill"
        case .awaitingSignIn: "person.badge.key.fill"
        }
    }

    private var color: Color {
        switch state {
        case .normal: .green
        case .restricted: .orange
        case .contained: .red
        case .awaitingSignIn: .gray
        }
    }
}

struct StatusSection: View {
    let model: DemoModel

    var body: some View {
        Section {
            HStack {
                Text("Device trust")
                Spacer()
                StateBadge(state: model.state)
            }
            // Full-width separator: otherwise SwiftUI aligns it to the
            // badge's label, the last text in the row.
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            LabeledContent("Proof key", value: model.keyDescription)
            Text(sessionText).font(.footnote).foregroundStyle(.secondary)
            FeatureRow(name: "Payments", detail: paymentsDetail, enabled: model.state.allowsAuthenticatedRequests)
            FeatureRow(name: "Agent tools", detail: agentDetail, enabled: model.state.allowsAgentReads)
        } header: {
            Text("Every screen reads one ContainmentState")
        } footer: {
            Text("Features degrade instead of failing: nothing here waits for a 401.")
        }
    }

    private var sessionText: String {
        switch model.state {
        case .normal, .restricted: model.sessionLabel
        case .contained: "Session revoked · credentials wiped"
        case .awaitingSignIn: "Review cleared · sign in to start a new session"
        }
    }

    private var paymentsDetail: String {
        switch model.state {
        case .normal, .restricted: "Available"
        case .contained: "Paused for security review"
        case .awaitingSignIn: "Sign in to continue"
        }
    }

    private var agentDetail: String {
        if model.state.allowsAgentWrites { return "Reads and writes (gated)" }
        if model.state.allowsAgentReads { return "Reads only" }
        return "Quarantined"
    }
}

struct FeatureRow: View {
    let name: String
    let detail: String
    let enabled: Bool

    var body: some View {
        HStack {
            Image(systemName: enabled ? "circle.fill" : "pause.circle.fill")
                .foregroundStyle(enabled ? .green : .red)
                .accessibilityHidden(true)
            Text(name)
            Spacer()
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

struct LiveSection: View {
    let model: DemoModel

    var body: some View {
        Section {
            Button("Send $25 (high-impact call)") { Task { await model.sendPayment() } }
            Button("Server revokes session (silent push)", role: .destructive) {
                Task { await model.simulateServerRevocation() }
            }
            .disabled(!model.state.allowsAuthenticatedRequests || model.needsSignIn)
            if case .restricted = model.state {
                Button("Resume agent writes (local restriction)") { Task { await model.resumeAgentWrites() } }
            }
            Button("Human review clears it") { Task { await model.releaseAfterReview() } }
                .disabled(!isContained)
            Button("Sign in again") { Task { await model.signIn() } }
                .disabled(!(model.state == .awaitingSignIn || model.needsSignIn))
            if !model.lastAction.isEmpty {
                Text(model.lastAction).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Containment loop")
        } footer: {
            Text("Tap Send $25 quickly: about five go through (the burst budget, plus one per second of refill), then the edge refuses, and after ten refusals within ten seconds it revokes the session by itself. The edge runs in-process here; in production it is your API gateway.")
        }
    }

    private var isContained: Bool {
        if case .contained = model.state { return true }
        return false
    }
}

struct AgentSection: View {
    let model: DemoModel

    var body: some View {
        Section {
            Button("Triage my inbox (contains an injection)") { Task { await model.askAgentToTriageInbox() } }
                .disabled(model.agentBusy)
            Button("Add a note (nothing untrusted)") { Task { await model.askAgentToAddNote() } }
                .disabled(model.agentBusy)
            ForEach(Array(model.agentLog.enumerated()), id: \.offset) { _, line in
                Text(line).font(.callout)
            }
            if let request = model.approvals.pending {
                ApprovalCard(request: request) { model.approvals.answer($0) }
            }
        } header: {
            Text("In-app agent · provenance-gated tools")
        } footer: {
            Text("The agent's tool calls are scripted (no model is called); the gate deciding them is the real ToolGate.")
        }
    }
}

struct ApprovalCard: View {
    let request: ApprovalRequest
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Approve this write?", systemImage: "hand.raised.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text(request.call.name).font(.body.monospaced().weight(.semibold))
            ForEach(request.call.arguments.sorted(by: { $0.key < $1.key }), id: \.key) { argument in
                Text("\(argument.key): \(argument.value)").font(.callout.monospaced())
            }
            ForEach(request.reasons, id: \.self) { reason in
                Label(DemoModel.describe(reason), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Deny", role: .cancel) { answer(false) }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                Spacer()
                Button("Approve") { answer(true) }
                    .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 6)
    }
}

struct DrillSection: View {
    @Bindable var model: DemoModel

    var body: some View {
        Section {
            Picker("Stack", selection: $model.drillAgainstNaiveStack) {
                Text("Hardened").tag(false)
                Text("Naive").tag(true)
            }
            .pickerStyle(.segmented)
            Button(model.drillRunning ? "Running…" : "Run the ARTEX drill") { Task { await model.runDrill() } }
                .disabled(model.drillRunning)
            if let error = model.drillError {
                Text("Drill failed: \(error)").foregroundStyle(.red)
            }
            if !model.drillResults.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(model.drillResultsAreNaive ? "Naive" : "Hardened") stack: attacker got through \(model.drillTotalSuccesses) of \(model.drillTotalAttempts) attempts")
                        .font(.headline)
                        .foregroundStyle(model.drillResultsAreNaive ? .red : .green)
                    if !model.drillResultsAreNaive {
                        Text("The only successes are the high-impact burst budget the edge is configured to allow before it contains.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(model.drillResults) { result in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(result.scenario.title).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(result.attackerSuccesses)/\(result.attempts)")
                            .font(.subheadline.monospacedDigit().weight(.bold))
                            .foregroundStyle(result.attackerSuccesses == 0 ? .green : .orange)
                    }
                    if result.containedVia != .notContained {
                        Text("Contained via \(result.containedVia.rawValue)").font(.caption).foregroundStyle(.red)
                    }
                    Text(result.detail).font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("ARTEX drill · FBI IC3 PSA 261205")
        } footer: {
            Text("Each scenario runs in a fresh in-process world on a manual clock. “Naive” swaps in deliberately broken parts: no key binding, no replay cache, no taint, no velocity limits.")
        }
    }
}
