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
    let recovery: Bool
    var id: String { uuid }
}

private struct CommandButtonStyle: ButtonStyle {
    let color: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(color.opacity(configuration.isPressed ? 0.75 : 1.0))
            )
            .opacity(isEnabled ? 1.0 : 0.45)
    }
}

struct ContentView: View {
    @State private var uuid = ""
    @State private var candidates: [Candidate] = []
    @State private var showCodeDialog = false
    @State private var dialogCode = ""
    @State private var awaitingCode = false
    @State private var eraseStdin: Pipe?
    @State private var eraseProcess: Process?
    @State private var isScanning = false
    @State private var isRebooting = false
    @State private var isRunning = false
    @StateObject private var registration = RegistrationGate()

    @State private var log = "LUTHFI WIRELES ERASE PASCODE V1.1 — REGISTRASI build.\n" +
        "Registration server gate enabled. Activation Lock is not bypassed.\n" +
        "1) Start Scan. 2) Reboot or Erase All Content. " +
        "3) Enter the six-digit code from the device screen in Authentication Required and click Verify.\n"

    private static let accent = Color(red: 0.16, green: 0.45, blue: 0.72)
    private static let danger = Color(red: 0.72, green: 0.18, blue: 0.20)

    private var trimmedUUID: String { uuid.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var uuidValid: Bool { UUID(uuidString: trimmedUUID) != nil }
    private var serialText: String { registration.serialNumber ?? RegistrationGate.systemSerial() ?? "(not available)" }

    private func codeValid(_ value: String) -> Bool {
        let c = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return c.count == 6 && c.allSatisfy { $0.isNumber }
    }

    private var canErase: Bool { uuidValid && registration.isCurrentlyValid && !isRunning }
    private var canReboot: Bool { uuidValid && !isRunning }

    private var registrationBad: Bool {
        !registration.isCurrentlyValid && registration.state != .unknown && registration.state != .checking
    }

    private var statusText: String {
        if awaitingCode { return "Authentication Required" }
        if isRunning {
            if isScanning { return "Scanning..." }
            if isRebooting { return "Rebooting..." }
            return "Erasing..."
        }
        if !registration.isCurrentlyValid {
            if registration.state != .unknown { return registration.shortText }
            return "Waiting device"
        }
        if uuidValid { return "REGISTERED" }
        return "Waiting device"
    }

    private var statusColor: Color {
        if isRunning { return .orange }
        if registrationBad { return Self.danger }
        if uuidValid { return Color(red: 0.20, green: 0.58, blue: 0.30) }
        return .secondary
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
                found.append(Candidate(uuid: u, rssi: r, label: label, recovery: recovery))
            }
        }
        return found.sorted { a, b in
            if a.recovery != b.recovery { return a.recovery }
            return a.rssi > b.rssi
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    deviceSection
                    registrationSection
                    actionSection
                    statusSection
                    logPanel
                }
                .padding(16)
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
        .sheet(isPresented: $showCodeDialog) { codeDialog }
        .onAppear {
            appendLog("\n[SYSTEM] Mac serial: \(serialText)\n")
            checkRegistration()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            checkRegistration()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            logoView
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 1) {
                Text("LUTHFI WIRELES ERASE PASCODE V1.1")
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("Nearby Recovery Â· Chipset A17+ supported")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 8)
            Button { openWhatsApp() } label: {
                whatsappIcon
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help("Contact support on WhatsApp")
            .accessibilityLabel("WhatsApp")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var logoView: some View {
        if let url = Bundle.main.url(forResource: "Logo", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image).resizable().scaledToFit()
        } else {
            Image(systemName: "bolt.shield.fill").resizable().scaledToFit().foregroundColor(.secondary)
        }
    }

    @ViewBuilder
    private var whatsappIcon: some View {
        if let url = Bundle.main.url(forResource: "WhatsApp", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image).resizable().scaledToFit()
        } else {
            Image(systemName: "phone.fill").resizable().scaledToFit()
        }
    }

    private var deviceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("UUID Device")
                    .font(.system(size: 11, weight: .semibold))
                TextField("8CB7E9E0-8734-7336-AAEB-3AFC82471EB6", text: $uuid)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .disabled(true)
                Button { copyUUID() } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.plain)
                .help("Copy UUID")
                .disabled(!uuidValid)
            }

            if candidates.count > 1 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nearby devices — tap to select (RECOVERY = actionType 37)")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                    ForEach(candidates) { c in
                        Button {
                            uuid = c.uuid
                            appendLog("\n[SELECT] \(c.label) \(c.uuid) RSSI \(c.rssi)\n")
                        } label: {
                            HStack(spacing: 6) {
                                Text(c.recovery ? "RECOVERY" : "OTHER")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(c.recovery ? Color(red: 0.20, green: 0.58, blue: 0.30) : .secondary)
                                Text(c.uuid)
                                    .font(.system(size: 9, design: .monospaced))
                                Spacer()
                                Text("\(c.rssi) dBm")
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var registrationSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Text("REGISTRASI:")
                    .font(.system(size: 11, weight: .semibold))
                Text(registration.displayText)
                    .font(.system(size: 11))
                    .foregroundColor(registration.isCurrentlyValid ? Color(red: 0.20, green: 0.58, blue: 0.30) : (registrationBad ? Self.danger : .secondary))
                    .lineLimit(3)
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                Text("Mac Serial:")
                    .font(.system(size: 11, weight: .semibold))
                Text(serialText)
                    .font(.system(size: 11, design: .monospaced))
                Spacer()
                Button("Copy Serial") { copySerial() }
                    .font(.system(size: 10))
            }
        }
    }

    private var actionSection: some View {
        HStack(spacing: 8) {
            Button { scan() } label: { Text("Start Scan") }
                .buttonStyle(CommandButtonStyle(color: Self.accent))
                .disabled(isRunning)

            Button { runSelftest() } label: { Text("Selftest") }
                .buttonStyle(CommandButtonStyle(color: Color(red: 0.36, green: 0.42, blue: 0.50)))
                .disabled(isRunning)

            Button { startReboot() } label: { Text("Reboot") }
                .buttonStyle(CommandButtonStyle(color: Color(red: 0.36, green: 0.42, blue: 0.50)))
                .disabled(!canReboot)

            Button { startErase() } label: { Text("Erase All Content") }
                .buttonStyle(CommandButtonStyle(color: Self.danger))
                .disabled(!canErase)
        }
    }

    private var statusSection: some View {
        HStack(spacing: 6) {
            Text("Status :")
                .font(.system(size: 11, weight: .semibold))
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)
            Text(statusText)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(statusColor)
            Spacer()
        }
    }

    private var codeDialog: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Authentication Required")
                .font(.system(size: 15, weight: .bold))
            Text("Enter the six-digit code displayed on the device screen.")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            SecureField("123456", text: $dialogCode)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 14, design: .monospaced))
                .frame(width: 200)
            HStack {
                Button("Cancel") { cancelCommand() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Verify") { submitCode() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!codeValid(dialogCode))
            }
        }
        .padding(20)
        .frame(width: 380)
        .background(Color(NSColor.windowBackgroundColor))
    }

    private var logPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("ACTIVITY")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                Button("Copy Log") { copyLog() }
                    .font(.system(size: 10))
                    .buttonStyle(.plain)
                Button("Clear Log") { clearLog() }
                    .font(.system(size: 10))
                    .buttonStyle(.plain)
            }
            ScrollView {
                ScrollViewReader { proxy in
                    Text(log)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id("logBottom")
                        .onAppear { proxy.scrollTo("logBottom", anchor: .bottom) }
                        .onChange(of: log) { _ in
                            DispatchQueue.main.async { proxy.scrollTo("logBottom", anchor: .bottom) }
                        }
                }
            }
            .frame(height: 190)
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
        let embedded = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/tools").path
        let candidates = [embedded, fm.currentDirectoryPath + "/build", exeDir + "/../../build", exeDir + "/build"]
        for c in candidates where fm.isExecutableFile(atPath: c + "/luthfi_probe") { return c }
        return candidates[0]
    }

    private func run(_ tool: String, args: [String], onFinish: ((String) -> Void)? = nil) {
        guard !isRunning else { return }
        isRunning = true
        let exe = URL(fileURLWithPath: toolsDirectory()).appendingPathComponent(tool)
        guard FileManager.default.isExecutableFile(atPath: exe.path) else {
            appendLog("\n[ERROR] Binary not found: \(exe.path)\n")
            DispatchQueue.main.async { self.isRunning = false }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            task.executableURL = exe
            task.arguments = args
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = pipe
            do { try task.run() } catch {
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

    private func runInteractive(mode: String) {
        guard !isRunning else { return }
        isRunning = true
        let exe = URL(fileURLWithPath: toolsDirectory()).appendingPathComponent("luthfi_eacs_gui")
        guard FileManager.default.isExecutableFile(atPath: exe.path) else {
            appendLog("\n[ERROR] Binary not found: \(exe.path)\n")
            DispatchQueue.main.async { self.isRunning = false }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            task.executableURL = exe
            task.arguments = mode == "reboot"
                ? ["--reboot", self.trimmedUUID, "--ack-unsupported-reboot"]
                : ["--execute-eacs", self.trimmedUUID, "--ack-unsupported-erase"]
            let outPipe = Pipe()
            let inPipe = Pipe()
            task.standardOutput = outPipe
            task.standardError = outPipe
            task.standardInput = inPipe
            DispatchQueue.main.async {
                self.eraseStdin = inPipe
                self.eraseProcess = task
            }
            do { try task.run() } catch {
                self.appendLog("\n[ERROR] \(error.localizedDescription)\n")
                DispatchQueue.main.async {
                    self.isRunning = false
                    self.awaitingCode = false
                    self.eraseProcess = nil
                    self.eraseStdin = nil
                }
                return
            }
            let handle = outPipe.fileHandleForReading
            var buffer = ""
            var fullOutput = ""
            while true {
                let data = handle.availableData
                if data.isEmpty { break }
                let chunk = String(data: data, encoding: .utf8) ?? ""
                fullOutput += chunk
                buffer += chunk
                while let nl = buffer.firstIndex(of: "\n") {
                    let line = String(buffer[..<nl])
                    buffer.removeSubrange(buffer.startIndex...nl)
                    self.handleHelperLine(line)
                }
            }
            if !buffer.isEmpty {
                fullOutput += buffer
                self.handleHelperLine(buffer)
            }
            task.waitUntilExit()
            self.appendLog("\n--- luthfi_eacs_gui finished (exit \(task.terminationStatus)) ---\n" + fullOutput)
            DispatchQueue.main.async {
                self.isRunning = false
                self.isRebooting = false
                self.awaitingCode = false
                self.showCodeDialog = false
                self.eraseProcess = nil
                self.eraseStdin = nil
            }
        }
    }

    private func handleHelperLine(_ line: String) {
        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return }
        appendLog(t + "\n")
        if t.contains("AUTH_PROMPT_REQUIRED") {
            DispatchQueue.main.async {
                self.awaitingCode = true
                self.showCodeDialog = true
                self.appendLog("\n[AUTH] Check the device screen. Enter the six-digit code, then click Verify.\n")
            }
        }
        if t.contains("Pairing code submitted") {
            DispatchQueue.main.async { self.awaitingCode = false }
        }
    }

    private func scan() {
        isScanning = true
        appendLog("\n[SCAN] Scanning BLE for 20 seconds...\n")
        run("luthfi_probe", args: ["--scan", "--seconds", "20"]) { output in
            self.isScanning = false
            let found = Self.extractCandidates(from: output)
            if found.count == 1 {
                self.candidates = []
                self.uuid = found[0].uuid
                self.appendLog("\n[INFO] \(found[0].label) selected: \(found[0].uuid)\n")
                if !found[0].recovery {
                    self.appendLog("[WARNING] Device ini bukan Nearby Recovery (actionType 37). HP tidak akan menampilkan kode 6 digit.\n")
                }
            } else if found.count > 1 {
                self.candidates = found
                self.uuid = found[0].uuid
                let recoveryCount = found.filter { $0.recovery }.count
                self.appendLog("\n[INFO] Found \(found.count) Apple devices, \(recoveryCount) Nearby Recovery (actionType 37).\n")
                for (i, c) in found.enumerated() {
                    self.appendLog("  \(i + 1). [\(c.recovery ? "RECOVERY" : "OTHER")] \(c.uuid)  RSSI \(c.rssi)\n")
                }
                if recoveryCount == 0 {
                    self.appendLog("[WARNING] Tidak ada device Recovery. Jangan Erase — HP tidak akan menampilkan kode 6 digit.\n")
                } else {
                    self.appendLog("[INFO] Auto-selected nearest RECOVERY: \(found[0].uuid)  RSSI \(found[0].rssi). Tap daftar untuk ganti.\n")
                }
            } else {
                self.candidates = []
                self.appendLog("\n[INFO] UUID not found yet. Keep the device close to the Mac and in Recovery mode.\n")
            }
        }
    }

    private func runSelftest() {
        appendLog("\n[SELFTEST] Running offline command guard tests...\n")
        run("luthfi_eacs_gui", args: ["--selftest"])
    }

    private func startReboot() {
        guard canReboot else { return }
        isScanning = false
        dialogCode = ""
        awaitingCode = false
        isRebooting = true
        appendLog("\n[REBOOT] Connecting to \(trimmedUUID). Check the device screen for the six-digit code.\n")
        runInteractive(mode: "reboot")
    }

    private func startErase() {
        guard canErase else { return }
        isScanning = false
        dialogCode = ""
        awaitingCode = false
        isRebooting = false
        appendLog("\n[ERASE] Connecting to \(trimmedUUID). Check the device screen for the six-digit code.\n")
        runInteractive(mode: "erase")
    }

    private func submitCode() {
        let c = dialogCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard codeValid(c) else { return }
        showCodeDialog = false
        awaitingCode = false
        appendLog("\n[AUTH] Six-digit code submitted. Waiting for pairing and command status.\n")
        if let data = (c + "\n").data(using: .utf8) {
            eraseStdin?.fileHandleForWriting.write(data)
        }
    }

    private func cancelCommand() {
        showCodeDialog = false
        awaitingCode = false
        eraseProcess?.terminate()
        appendLog("\n[COMMAND] Cancelled by user.\n")
    }

    private func checkRegistration() {
        registration.check(server: RegistrationConfig.endpointBase,
                           serviceID: RegistrationConfig.serviceID) { message in
            self.appendLog("\n[REGISTRASI] \(message)\n")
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
            appendLog("\n[UUID] No UUID yet. Click Start Scan first.\n")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        appendLog("\n[UUID] UUID copied to clipboard.\n")
    }

    private func copySerial() {
        let value = serialText
        guard value != "(not available)" else {
            appendLog("\n[SERIAL] Mac serial not available.\n")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        appendLog("\n[SERIAL] Mac serial copied: \(value)\n")
    }

    private func copyLog() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(log, forType: .string)
    }

    private func clearLog() { log = "" }
}
