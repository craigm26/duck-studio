import SwiftUI
import DuckKit
import DuckEvidence
import StudioKit

/// A bridge on the robot's own computer, and the one thing this app can put
/// through it today: a policy file, onto the robot's disk.
///
/// WHY THIS SCREEN EXISTS, AND WHAT CHANGED UNDER IT. `bridge/microduck-bridge.py`
/// has relayed robotd's socket to TCP since build 46. This screen was the first
/// door in the app that reached a real duck's disk, and it used to be the only
/// one that dialled the bridge at all — the Play tab's drive loop was typed
/// to a bench, so nothing else could. That is no longer true: the loop takes
/// `any DuckPeer`, and the link this screen opens is the link that tab drives.
///
/// SO THE CONNECTION IS NOT THIS SCREEN'S ANY MORE. It lives in `BridgeLink`,
/// owned by the app, and this screen opens and closes it on somebody's behalf
/// rather than owning it — which is why leaving this screen no longer hangs up
/// on a robot. What this screen still owns is the one thing only it does:
/// putting a file on the robot's disk. It says exactly what that does not do:
/// it does not run the network, it does not restart robotd, and it cannot
/// install anything on a bridge started without `--policy-dir`.
///
/// THE SECURE GATEWAY FIRST (2026-12). Since daemon 0.19 a stock duck serves nothing on the
/// network but `duck-gateway`, which wants the duck's setup code proved over Noise. So Connect
/// tries the gateway's Wi-Fi lane first with the saved code, and falls back to the bridge only
/// when the duck refuses the gateway's port, which is what a duck on an older daemon does. A code
/// the duck did not accept never falls back (`DuckGatewayLane.next`). The path in use is said in
/// the Connected section.
///
/// THE TOKEN IS THE BRIDGE'S, NOT HUGGING FACE'S. `BridgeTokenStore` keeps it
/// under its own Keychain name so the two credentials cannot overwrite each
/// other; `BridgeHandshake.tokenIsNotSecurity` says what it is for.
struct RobotBridgeView: View {
    @ObservedObject var library: LibraryModel
    /// The app's one link. NOT A `@State` HERE — see the file comment.
    @ObservedObject var robot: BridgeLink
    @AppStorage("bridge.host") private var host = ""
    @AppStorage("bridge.port") private var port = BridgeHandshake.defaultPort
    @State private var token = ""
    @State private var setupCode = ""
    @State private var savedCodeFor: String?
    @State private var codeProblem: String?
    @State private var scanning = false
    @State private var notice: String?
    @State private var busy = false
    @State private var failure: String?
    @State private var chosenID: String?
    @State private var slot: DuckOfficialPolicies.Slot?
    @State private var confirming = false
    @State private var outcome: String?

    private var candidates: [PolicyLibrary.Entry] {
        library.library.entries.filter(\.isRunnable)
    }
    private var chosen: PolicyLibrary.Entry? {
        chosenID.flatMap { id in candidates.first { $0.id == id } }
    }

    var body: some View {
        List {
            setupCodeSection
            Section {
                Text(BridgeHandshake.whatABridgeIs)
                    .font(.footnote).foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("robot.local or 192.168.1.20", text: $host)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.URL)
                    .disabled(robot.isConnected)
                Stepper("Port \(port)", value: $port, in: 1...65535)
                    .disabled(robot.isConnected)
                SecureField("Bridge token (older daemons only)", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(robot.isConnected)
                if robot.isConnected {
                    // DISCONNECTING HERE HANGS UP ON THE CONTROL TAB TOO, which
                    // is the honest consequence of one link and is said rather
                    // than discovered: the button's own row names it.
                    Button("Disconnect") { robot.disconnect() }
                    Text(BridgeDrive.disconnectEndsDriving)
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Button { Task { await connect() } } label: {
                        HStack(spacing: Theme.spacing(.tight)) {
                            Text("Connect").frame(maxWidth: .infinity)
                            if busy { ProgressView() }
                        }
                    }
                    .buttonStyle(.primaryAction)
                    .disabled(busy || host.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                SectionHeading(text: "The bridge")
            } footer: {
                Text(BridgeHandshake.tokenIsNotSecurity)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Theme.surfacePrimary)

            if robot.path == .gateway(.lane) {
                Section {
                    Label(DuckGateway.Path.gateway(.lane).said, systemImage: "lock")
                        .font(.footnote).foregroundStyle(Theme.success)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(DuckAuthority.provedSetupCode.says)
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if robot.live != nil {
                        Label(DuckLiveVideo.Words.connected, systemImage: "video")
                            .font(.footnote).foregroundStyle(Theme.success)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(DuckLiveVideo.Words.deadman)
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if robot.openingLive {
                        HStack(spacing: Theme.spacing(.tight)) {
                            ProgressView()
                            Text(DuckLiveVideo.Words.opening)
                                .font(.footnote).foregroundStyle(Theme.textSecondary)
                        }
                    } else {
                        if let problem = robot.liveProblem {
                            Label(problem, systemImage: "exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(Theme.warning)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(DuckGateway.Words.laneDoesNotSteer)
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(DuckLiveVideo.Words.retry) {
                            if let code = KeychainDuckSetupCodeStore.current { Task { await robot.openLive(code: code) } }
                        }
                    }
                } header: {
                    SectionHeading(text: "Connected")
                }
                .listRowBackground(Theme.surfacePrimary)
            }

            if let notice {
                Section {
                    Label(notice, systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .listRowBackground(Theme.surfacePrimary)
            }

            if let greeting = robot.greeting {
                Section {
                    Label(DuckGateway.Path.direct.said, systemImage: "lock.open")
                        .font(.footnote).foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    TelemetryRow(label: "Bridge", value: greeting.bridge, unit: "")
                    Text(BridgeHandshake.deadmanSaid(greeting.deadmanMilliseconds))
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if greeting.installsPolicies {
                        Label("This bridge can install policies", systemImage: "checkmark.circle")
                            .font(.footnote).foregroundStyle(Theme.success)
                    } else {
                        Label(DuckPolicyInstall.bridgeCannotInstall, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // THE DOOR TO THE THING THIS LINK IS NOW FOR. A person who
                    // has just connected a robot is one tap from driving it,
                    // and the alternative — finding the Play tab and
                    // switching its venue — is a route nobody would guess.
                    Label(BridgeDrive.driveOnControl, systemImage: "gamecontroller")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } header: {
                    SectionHeading(text: "Connected")
                }
                .listRowBackground(Theme.surfacePrimary)

                if greeting.installsPolicies { installSection }
                if greeting.answersDream { DreamKeySection(robot: robot) }
            }

            if let failure {
                Section {
                    Label(failure, systemImage: "xmark.octagon")
                        .font(.footnote).foregroundStyle(Theme.refused)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .listRowBackground(Theme.surfacePrimary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.backgroundSecondary)
        .navigationTitle("Bridge to a robot")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            token = BridgeTokenStore.load() ?? ""
            savedCodeFor = KeychainDuckSetupCodeStore.current?.robotId
            if chosenID == nil { chosenID = candidates.first?.id }
        }
        // NO `onDisappear` CLOSE. It used to hang up on the way out, which was
        // right while this screen owned the socket and is wrong now that the
        // Control tab drives it: walking to the tab that uses the link must not
        // be what closes it. Disconnect is a button.

        .confirmationDialog("Install on the robot?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Install \(chosen?.title ?? "")", role: .destructive) { Task { await install() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(installMessage)
        }
    }

    private var installSection: some View {
        Section {
            let labels = PolicyLibrary.pickerLabels(candidates)
            Picker("Policy", selection: $chosenID) {
                ForEach(candidates) { entry in
                    Text(labels[entry.id] ?? entry.title).tag(String?.some(entry.id))
                }
            }
            Picker("Point a slot at it", selection: $slot) {
                Text("No slot, just the file").tag(DuckOfficialPolicies.Slot?.none)
                ForEach(DuckOfficialPolicies.Slot.allCases, id: \.rawValue) { one in
                    Text("\(one.title) (\(one.rawValue))").tag(DuckOfficialPolicies.Slot?.some(one))
                }
            }
            if let chosen {
                TelemetryRow(label: "Lands as", value: DuckPolicyInstall.fileName(for: chosen.title) + ".onnx", unit: "")
                if let caveat = chosen.origin.caveat {
                    Text(caveat).font(.caption).foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button { confirming = true } label: {
                HStack(spacing: Theme.spacing(.tight)) {
                    Text("Install it on the robot").frame(maxWidth: .infinity)
                    if busy { ProgressView() }
                }
            }
            .buttonStyle(.primaryActionMoves)
            .disabled(busy || chosen == nil)
            if let outcome {
                Text(outcome).font(.footnote).foregroundStyle(Theme.measured)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        } header: {
            SectionHeading(text: "Install a policy")
        } footer: {
            Text(DuckPolicyInstall.whatInstallDoes)
                .foregroundStyle(Theme.textSecondary)
        }
        .listRowBackground(Theme.surfacePrimary)
    }

    private var installMessage: String {
        var lines = [DuckPolicyInstall.whatInstallDoes]
        if let chosen, chosen.origin.caveat != nil { lines.append(DuckPolicyInstall.neverRunOnHardware) }
        return lines.joined(separator: "\n\n")
    }

    /// The duck's setup code: typed, pasted or scanned once, kept in the Keychain.
    private var setupCodeSection: some View {
        Section {
            if let savedCodeFor {
                Label(DuckSetupCode.Words.saved(savedCodeFor), systemImage: "key")
                    .font(.footnote).foregroundStyle(Theme.success)
                Button(DuckSetupCode.Words.forget, role: .destructive) {
                    try? KeychainDuckSetupCodeStore.shared.forget(robotId: savedCodeFor)
                    self.savedCodeFor = KeychainDuckSetupCodeStore.current?.robotId
                }
                .disabled(robot.isConnected)
            }
            SecureField(DuckSetupCode.Words.placeholder, text: $setupCode)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .disabled(robot.isConnected)
            HStack {
                Button(DuckSetupCode.Words.save) { saveCode(setupCode) }
                    .disabled(setupCode.trimmingCharacters(in: .whitespaces).isEmpty || robot.isConnected)
                Spacer()
#if os(iOS)
                if SetupCodeScanner.canScan {
                    Button { scanning = true } label: {
                        Label(DuckSetupCode.Words.scan, systemImage: "qrcode.viewfinder")
                    }
                    .disabled(robot.isConnected)
                }
#endif
            }
            .buttonStyle(.borderless)
            if let codeProblem {
                Text(codeProblem).font(.caption).foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            SectionHeading(text: DuckSetupCode.Words.heading)
        } footer: {
            Text(DuckSetupCode.Words.footer)
                .foregroundStyle(Theme.textSecondary)
        }
        .listRowBackground(Theme.surfacePrimary)
#if os(iOS)
        .sheet(isPresented: $scanning) {
            SetupCodeScanner { scanned in
                scanning = false
                saveCode(scanned)
            }
            .ignoresSafeArea()
            .stopPill()
        }
#endif
    }

    private func saveCode(_ text: String) {
        do {
            let code = try DuckSetupCode.parse(text)
            try KeychainDuckSetupCodeStore.shared.save(code)
            savedCodeFor = code.robotId
            codeProblem = nil
            setupCode = ""
        } catch let problem as DuckSetupCode.Problem {
            codeProblem = problem.said
        } catch {
            codeProblem = error.localizedDescription
        }
    }

    /// The gateway first; the bridge only for a duck that has no gateway.
    private func connect() async {
        busy = true; failure = nil; outcome = nil; notice = nil
        defer { busy = false }
        let target = host.trimmingCharacters(in: .whitespaces)
        let haveToken = !token.trimmingCharacters(in: .whitespaces).isEmpty
        let tried: DuckGatewayLane.Outcome
        if let code = KeychainDuckSetupCodeStore.current {
            do {
                try await robot.connectGateway(host: target, code: code)
                tried = .opened
            } catch let failure as DuckGateway.Failure {
                tried = DuckGatewayLane.Outcome(failure)
            } catch {
                tried = .failed(.closed)
            }
        } else {
            // No code saved: see whether the duck has a gateway at all before choosing.
            do {
                let probe = try await GatewayStream.connect(host: target, port: DuckGateway.lanePort)
                probe.close()
                tried = .answeredWithoutCode
            } catch let failure as DuckGateway.Failure {
                tried = DuckGatewayLane.Outcome(failure)
            } catch {
                tried = .unreachable
            }
        }
        switch DuckGatewayLane.next(after: tried, directConfigured: haveToken) {
        case .useGateway:
            Haptic.connected()
            return
        case .askForCode:
            failure = DuckGateway.Words.needsCode
            return
        case .stop(let said):
            failure = said
            return
        case .useDirect:
            notice = DuckGateway.Words.fallingBack
        }
        do {
            try await robot.connect(host: target,
                                    port: port,
                                    token: token.trimmingCharacters(in: .whitespaces))
            BridgeTokenStore.save(token)
            Haptic.connected()
        } catch let refusal as BridgeHandshake.Refusal {
            failure = refusal.message
        } catch {
            failure = error.localizedDescription
        }
    }

    private func install() async {
        guard let peer = robot.peer, let chosen,
              let bytes = PolicyStore.data(for: chosen) else { return }
        busy = true; failure = nil; outcome = nil
        defer { busy = false }
        do {
            let request = DuckPolicyInstall(name: DuckPolicyInstall.fileName(for: chosen.title),
                                            bytes: bytes, slot: slot?.rawValue)
            let reply = try await peer.call(.installPolicy(request))
            outcome = try DuckPolicyInstall.read(reply).said
            Haptic.finished()
        } catch let refusal as DuckPolicyInstall.ReadError {
            failure = refusal.message
        } catch let misuse as DuckCall.Misuse {
            failure = misuse.message
        } catch {
            failure = error.localizedDescription
        }
    }
}
