import AppKit
import SwiftUI

@main
struct LuthfiEraseWirelessApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 720, minHeight: 620)
        }
    }
}

private struct Candidate: Identifiable, Hashable {
    let uuid: String
    let rssi: Int
    let label: String
    var id: String { uuid }
}

private struct NeutralButtonStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: primary ? .semibold : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(NSColor.controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color(NSColor.separatorColor), lineWidth: 1)
            )
            .opacity(isEnabled ? 1.0 : 0.45)
    }
}

struct ContentView: View {
    @State private var uuid: String = ""
    @State private var candidates: [Candidate] = []
    @State private var code: String = ""
    @State private var isOwner = false
    @StateObject private var license = LicenseGate()
    @State private var log: String = "LUTHFI WIRELES ERASE PASCODE V1.1\n" +
        "For your own devices only. Activation Lock is not bypassed.\n" +
        "Scan the device, enter the 6-digit code from its screen, confirm ownership, then press Verify & Erase.\n"
    @State private var isRunning = false

    private var trimmedUUID: String { uuid.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var uuidValid: Bool { UUID(uuidString: trimmedUUID) != nil }
    private var codeValid: Bool {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        return c.count == 6 && c.allSatisfy { $0.isNumber }
    }
    private var canErase: Bool {
        isOwner && uuidValid && codeValid && license.isCurrentlyValid && !isRunning
    }

    private var statusLine: String {
        if isRunning { return "Running" }
        if license.state == .checking { return "Checking license" }
        if !license.isCurrentlyValid {
            if license.state != .unknown { return license.displayText }
            return "License required"
        }
        if canErase { return "Ready to erase" }
        return "Waiting for input"
    }

    private static func firstCapture(_ pattern: String, _ text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private static func extractCandidates(from text: String) -> [Candidate] {
        var found: [Candidate] = []
        for raw in text.split(separator: "\n") {
            let line = String(raw)
            guard let u = firstCapture(
                "([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12})",
                line
            ) else { continue }
            let r = Int(firstCapture("\"rssi\":(-?\\d+)", line) ?? "") ?? -200
            let name = (firstCapture("\"localName\":\"([^\"]*)\"", line) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let recovery = line.contains("\"actionType\":37") || line.contains("\"actionType\": 37")
            let label = !name.isEmpty ? name
                : (recovery ? "iPhone / iPad - Nearby Recovery" : "Apple device - Nearby")
            if !found.contains(where: { $0.uuid == u }) {
                found.append(Candidate(uuid: u, rssi: r, label: label))
            }
        }
        return found.sorted { $0.rssi > $1.rssi }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    deviceSection
                    codeSection
                    actionSection
                    activitySection
                }
                .padding(20)
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
    }

    private var header: some View {
        HStack(spacing: 12) {
            logoView
                .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 1) {
                Text("LUTHFI WIRELES ERASE PASCODE V1.1")
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("Chipset A17+ suport")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button {
                openWhatsApp()
            } label: {
                whatsappIcon
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help("Contact support on WhatsApp")
            .accessibilityLabel("WhatsApp")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var logoView: some View {
        if let url = Bundle.main.url(forResource: "Logo", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
        } else {
            Image(systemName: "bolt.shield.fill")
                .resizable()
                .scaledToFit()
                .foregroundColor(.secondary)
        }
    }

    @ViewBuilder
    private var whatsappIcon: some View {
        if let url = Bundle.main.url(forResource: "WhatsApp", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
        } else {
            Image(systemName: "phone.fill")
                .resizable()
                .scaledToFit()
        }
    }

    private var deviceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("UUID Device")
                .font(.system(size: 12, weight: .semibold))

            HStack(spacing: 8) {
                TextField("8CB7E9E0-8734-7336-AAEB-3AFC82471EB6", text: $uuid)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))

                Button("Scan") { scan() }
                                        .disabled(isRunning)
            }

            if candidates.count > 1 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nearby devices - select the one you own")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    ForEach(candidates) { c in
                        Button {
                            uuid = c.uuid
                            checkLicense()
                        } label: {
                            HStack {
                                Text(c.label)
                                Spacer()
                                Text("\(c.uuid)   \(c.rssi) dBm")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(uuid == c.uuid ? .primary : .secondary)
                    }
                }
            }

            HStack(spacing: 14) {
                Button("Copy UUID") { copyUUID() }
                                        .disabled(!uuidValid)
                Button("Check License") { checkLicense() }
                                        .disabled(!uuidValid || license.state == .checking)
                Text(statusLine)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }
    }

    private var codeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Six-digit code")
                .font(.system(size: 12, weight: .semibold))
            SecureField("123456", text: $code)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 180)

            Toggle("I am the owner / authorized to erase", isOn: $isOwner)
                .font(.system(size: 11))
        }
    }

    private var actionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                erase()
            } label: {
                Text("VERIFY & ERASE").frame(maxWidth: .infinity)
            }
            .buttonStyle(NeutralButtonStyle(primary: true))
            .disabled(!canErase)

            Button("Clear") {
                uuid = ""
                code = ""
                isOwner = false
                candidates = []
            }
            .buttonStyle(NeutralButtonStyle(primary: false))
            .disabled(isRunning)

            Text("One EACS command. Do not repeat if it times out or the connection drops.")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
    }

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("ACTIVITY")
                .font(.system(size: 11, weight: .semibold))
            ScrollView {
                ScrollViewReader { proxy in
                    Text(log)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id("logBottom")
                        .onAppear {
                            proxy.scrollTo("logBottom", anchor: .bottom)
                        }
                        .onChange(of: log) { _ in
                            DispatchQueue.main.async {
                                proxy.scrollTo("logBottom", anchor: .bottom)
                            }
                        }
                }
            }
            .frame(height: 170)
            .padding(6)
            .background(Color(NSColor.textBackgroundColor))
            .border(Color(NSColor.separatorColor), width: 1)
        }
    }

    private func appendLog(_ s: String) {
        DispatchQueue.main.async { self.log += s }
    }

    private func toolsDirectory() -> String {
        let fm = FileManager.default
        let exeDir = Bundle.main.executableURL?.deletingLastPathComponent().path ?? ""
        let embedded = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Resources/tools").path
        let candidates = [
            embedded,
            fm.currentDirectoryPath + "/build",
            exeDir + "/../../build",
            exeDir + "/build"
        ]
        for c in candidates where fm.isExecutableFile(atPath: c + "/luthfi_probe") { return c }
        return candidates[0]
    }

    private func run(_ tool: String, args: [String], env: [String: String]? = nil, onFinish: ((String) -> Void)? = nil) {
        guard !isRunning else { return }
        isRunning = true
        let exe = URL(fileURLWithPath: toolsDirectory()).appendingPathComponent(tool)

        guard FileManager.default.isExecutableFile(atPath: exe.path) else {
            appendLog("\n[ERROR] Binary not found: \(exe.path)\nRun the build script first.\n")
            DispatchQueue.main.async { self.isRunning = false }
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            task.executableURL = exe
            task.arguments = args

            if let env {
                var merged = ProcessInfo.processInfo.environment
                for (k, v) in env { merged[k] = v }
                task.environment = merged
            }

            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = pipe

            do {
                try task.run()
            } catch {
                self.appendLog("\n[ERROR] \(error.localizedDescription)\n")
                DispatchQueue.main.async { self.isRunning = false }
                return
            }

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(data: data, encoding: .utf8) ?? "(unreadable output)\n"
            self.appendLog("\n--- \(tool) finished ---\n" + out)
            DispatchQueue.main.async {
                self.isRunning = false
                onFinish?(out)
            }
        }
    }

    private func scan() {
        appendLog("\n[SCAN] Scanning BLE for 20 seconds...\n")
        run("luthfi_probe", args: ["--scan", "--seconds", "20"]) { output in
            let found = Self.extractCandidates(from: output)
            if found.count == 1 {
                self.candidates = []
                self.uuid = found[0].uuid
                self.appendLog("\n[INFO] \(found[0].label) selected: \(found[0].uuid)\n")
                self.checkLicense()
            } else if found.count > 1 {
                self.candidates = found
                self.uuid = found[0].uuid
                self.appendLog("\n[INFO] Found \(found.count) nearby Apple devices. Auto-selected the strongest signal:\n")
                for (i, c) in found.enumerated() {
                    self.appendLog("  \(i + 1). \(c.label) - \(c.uuid)  RSSI \(c.rssi)\n")
                }
                self.appendLog("Select another device above if that is not yours.\n")
                self.checkLicense()
            } else {
                self.candidates = []
                self.appendLog("\n[INFO] UUID not found yet. Keep the device close to the Mac and in Recovery mode.\n")
            }
        }
    }

    private func openWhatsApp() {
        guard let url = URL(string: "https://wa.me/6281515202229") else { return }
        NSWorkspace.shared.open(url)
        appendLog("\n[LINK] Opening WhatsApp support.\n")
    }

    private func copyUUID() {
        let value = trimmedUUID
        guard !value.isEmpty else {
            appendLog("\n[UUID] No UUID yet. Press Scan first.\n")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        appendLog("\n[UUID] Copied to clipboard.\n")
    }

    private func checkLicense() {
        guard uuidValid else {
            appendLog("\n[LICENSE] Enter or scan a valid UUID first.\n")
            return
        }
        license.check(uuid: trimmedUUID,
                      server: LicenseConfig.endpointBase,
                      serviceID: LicenseConfig.serviceID) { message in
            self.appendLog("\n[LICENSE] \(message)\n")
        }
    }

    private func erase() {
        guard canErase else { return }
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        appendLog("\n[ERASE] ONE EACS command to \(trimmedUUID). Do not repeat if it times out or disconnects.\n")
        run("luthfi_eacs_gui",
            args: ["--execute-eacs", trimmedUUID, "--ack-unsupported-erase"],
            env: ["NEARD_PAIRING_CODE": c])
    }
}
