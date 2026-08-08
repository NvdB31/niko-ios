import Foundation
import Observation
import NHCKit
import WidgetKit

/// App-wide state: onboarding status, the live controller session, and the
/// lights snapshot mirrored into the App Group for the widgets.
@Observable @MainActor
final class AppModel {
    enum Phase {
        case onboarding
        case running
    }

    var phase: Phase = .onboarding
    var connectionState: NHCControllerSession.State = .idle
    var lights: [NHCLight] = []
    var lastError: String?

    let store = NHCSharedStore()
    private var session: NHCControllerSession?
    private var observeTask: Task<Void, Never>?

    var tokenExpiry: Date? {
        store?.loadToken().flatMap(JWT.expiry(of:))
    }

    var rooms: [(name: String, lights: [NHCLight])] {
        let grouped = Dictionary(grouping: lights) { $0.roomName ?? "Other" }
        return grouped
            .map { (name: $0.key, lights: $0.value.sorted { $0.name < $1.name }) }
            .sorted { $0.name < $1.name }
    }

    init() {
        if let store, store.controllerConfig != nil, store.loadToken() != nil {
            phase = .running
        }
    }

    // MARK: Session lifecycle

    func startSession() {
        guard let store, let configuration = store.mqttConfiguration(clientID: "nikolights-app") else {
            phase = .onboarding
            return
        }
        observeTask?.cancel()
        let session = NHCControllerSession(configuration: configuration)
        self.session = session

        observeTask = Task {
            let updates = await session.updates()
            for await update in updates {
                self.connectionState = update.state
                self.lights = update.lights
                store.updateLights(update.lights)
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
        Task {
            do {
                try await session.start()
            } catch {
                self.lastError = friendlyMessage(for: error)
            }
        }
    }

    func stopSession() async {
        observeTask?.cancel()
        observeTask = nil
        await session?.stop()
        session = nil
    }

    // MARK: Onboarding

    /// Validates host + token by connecting and loading the device list, then persists.
    func completeOnboarding(host: String, token: String) async throws {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let configuration = MQTTSession.Configuration(
            host: trimmedHost,
            password: trimmedToken,
            clientID: "nikolights-setup",
            tlsValidation: .acceptAny
        )

        let probe = MQTTSession(configuration: configuration)
        try await probe.connect(subscribingTo: [NHCTopic.devicesRsp])
        try await probe.publishJSON(NHCListCommand(), to: NHCTopic.devicesCmd)

        // Wait for the devices.list response to prove the token works end-to-end.
        let messages = await probe.messages
        let received: Bool = await withTimeoutOrDefault(seconds: 10, default: false) {
            for await message in messages where message.topic == NHCTopic.devicesRsp {
                return true
            }
            return false
        }
        let fingerprint = await probe.observedFingerprint
        await probe.disconnect()
        guard received else { throw MQTTSessionError.timeout }

        guard let store else { throw MQTTSessionError.connectionFailed("App Group unavailable") }
        store.controllerConfig = .init(host: trimmedHost, certificateFingerprint: fingerprint)
        store.saveToken(trimmedToken)
        phase = .running
        startSession()
    }

    func signOut() async {
        await stopSession()
        store?.controllerConfig = nil
        store?.snapshot = nil
        store?.deleteToken()
        lights = []
        phase = .onboarding
    }

    // MARK: Control

    func toggle(_ light: NHCLight) {
        setOptimistically(id: light.id) { $0.isOn.toggle() }
        Task { [session] in
            do { try await session?.setLight(light.id, on: !light.isOn) }
            catch { self.lastError = friendlyMessage(for: error) }
        }
    }

    func setBrightness(_ light: NHCLight, level: Int) {
        setOptimistically(id: light.id) {
            $0.brightness = level
            $0.isOn = level > 0
        }
        Task { [session] in
            do { try await session?.setBrightness(light.id, level: level) }
            catch { self.lastError = friendlyMessage(for: error) }
        }
    }

    func allOff() {
        for index in lights.indices { lights[index].isOn = false }
        Task { [session] in
            do { try await session?.allLightsOff() }
            catch { self.lastError = friendlyMessage(for: error) }
        }
    }

    /// Optimistic local update; the authoritative devices.status event reconciles shortly after.
    private func setOptimistically(id: String, _ mutate: (inout NHCLight) -> Void) {
        guard let index = lights.firstIndex(where: { $0.id == id }) else { return }
        mutate(&lights[index])
    }

    // MARK: Widget configuration

    var widgetLightIDs: [String] {
        get { store?.snapshot?.widgetLightIDs ?? [] }
        set {
            guard let store else { return }
            var snapshot = store.snapshot ?? .init(lights: lights)
            snapshot.widgetLightIDs = newValue
            store.snapshot = snapshot
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func friendlyMessage(for error: Error) -> String {
        switch error {
        case MQTTSessionError.connectionRefused(4), MQTTSessionError.connectionRefused(5):
            return "The controller rejected the token. It may have expired — renew it in your mynikohomecontrol account."
        case MQTTSessionError.timeout:
            return "The controller didn't respond. Check that you're on your home Wi-Fi and the host is correct."
        case let MQTTSessionError.connectionFailed(detail):
            return "Couldn't reach the controller: \(detail)"
        default:
            return String(describing: error)
        }
    }
}
