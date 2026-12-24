// The Mac app: one window that starts a project's room (app/room.sh), shows its page, and ends it all when it quits.
// The page and the server are the ones every browser gets; nothing of the room is written here. app/install.sh builds it.
import SwiftUI
import WebKit

let port = 8766  // not the 8765 of a room started by hand, so both can run

/// The launch token in a line the server prints, or nil. It is kept in memory only: never in an address, a log or a file.
func token(in line: String) -> String? {
    guard line.hasPrefix("control room with Claude: "), let at = line.range(of: "/room?token=") else { return nil }
    let t = line[at.upperBound...].trimmingCharacters(in: .whitespaces)
    return t.isEmpty ? nil : t
}

/// Why the room ended: the last line it wrote that is not a record of a request.
func complaint(_ said: String) -> String {
    let lines = said.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    let last = lines.last { !$0.isEmpty && !$0.contains(" - - [") } ?? ""
    if last.contains("Address already in use") { return "Port \(port) is taken, perhaps by a room that is still closing. Try again in a moment." }
    if last.hasPrefix("no figures/ or tables/") { return "There is no figures or tables folder in it." }
    return last.isEmpty ? "The room stopped." : last
}

/// The list of projects once `path` has opened: a new one goes last, so the others keep their place and their shortcut.
func adding(_ path: String, to list: [String]) -> [String] { list.contains(path) ? list : list + [path] }

/// Text a process writes, collected off the main thread; only the end is kept.
final class Tail: @unchecked Sendable {
    private let lock = NSLock()
    private var kept = ""
    func add(_ d: Data) { lock.withLock { kept = String((kept + String(decoding: d, as: UTF8.self)).suffix(8000)) } }
    var text: String { lock.withLock { kept } }
}

@MainActor @Observable
final class Room: NSObject, WKNavigationDelegate, WKUIDelegate {
    enum State: Equatable { case choosing, starting, open, failed(String) }
    var state = State.choosing
    var project: String?
    var projects = UserDefaults.standard.stringArray(forKey: "projects") ?? [] {
        didSet { UserDefaults.standard.set(projects, forKey: "projects") }
    }
    @ObservationIgnored let web: WKWebView
    @ObservationIgnored private var running: (task: Process, input: Pipe)?
    @ObservationIgnored private var turn = 0  // which start this is: a late word from an earlier room is dropped

    override init() {
        let c = WKWebViewConfiguration()
        c.mediaTypesRequiringUserActionForPlayback = []
        web = WKWebView(frame: .zero, configuration: c)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        if let last = UserDefaults.standard.string(forKey: "last"), projects.contains(last) { open(last) }
    }

    func open(_ path: String) {
        turn += 1
        let mine = turn
        (project, state) = (path, .starting)
        Task {
            await stop()
            if mine == turn { start(path, mine) }
        }
    }

    private func stop() async {
        guard let r = running else { return }
        running = nil
        try? r.input.fileHandleForWriting.close()  // room.sh ends the room when this closes
        while r.task.isRunning { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private func start(_ path: String, _ mine: Int) {
        let engine = Bundle.main.object(forInfoDictionaryKey: "CeterisEngine") as? String ?? ""
        let task = Process(), input = Pipe(), out = Pipe(), err = Pipe(), said = Tail(), wrong = Tail()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [engine + "/app/room.sh", engine, path, String(port)]
        var env = ProcessInfo.processInfo.environment  // the Dock gives an app a bare PATH: uv, pdftoppm, git and gh are not on it
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PYTHONUNBUFFERED"] = "1"
        task.environment = env
        (task.standardInput, task.standardOutput, task.standardError) = (input, out, err)
        out.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            said.add(d)
            guard let t = said.text.split(separator: "\n", omittingEmptySubsequences: false).dropLast().lazy.compactMap({ token(in: String($0)) }).first else { return }
            h.readabilityHandler = { if $0.availableData.isEmpty { $0.readabilityHandler = nil } }  // read on, so the room never waits on a full pipe
            Task { @MainActor in await self.show(path, t, mine) }
        }
        err.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { wrong.add(d) }
        }
        task.terminationHandler = { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(200))  // its last words may still be on the way
                guard mine == self.turn, self.running != nil else { return }
                try? self.running?.input.fileHandleForWriting.close()
                self.running = nil
                self.state = .failed(complaint(wrong.text))
            }
        }
        do {
            try task.run()
            running = (task, input)
        } catch { state = .failed(error.localizedDescription) }
    }

    /// The server is up: the token goes in as the cookie the server itself would set, and the page opens without it.
    private func show(_ path: String, _ token: String, _ mine: Int) async {
        guard mine == turn, let page = URL(string: "http://127.0.0.1:\(port)/room") else { return }
        for c in HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": "cr=\(token); HttpOnly; SameSite=Strict; Path=/"], for: page) {
            await web.configuration.websiteDataStore.httpCookieStore.setCookie(c)
        }
        guard mine == turn else { return }
        web.load(URLRequest(url: page))
        state = .open
        projects = adding(path, to: projects)
        UserDefaults.standard.set(path, forKey: "last")
    }

    func add() {
        let p = NSOpenPanel()
        (p.canChooseDirectories, p.canChooseFiles, p.prompt) = (true, false, "Open")
        p.message = "Choose a project folder: one with a figures or a tables folder in it."
        if p.runModal() == .OK, let u = p.url { open(u.path) }
    }

    func forget(_ path: String) {
        projects.removeAll { $0 == path }
        if path == project { turn += 1; (project, state) = (nil, .choosing); Task { await stop() } }
    }

    // MARK: the page
    private func ours(_ u: URL?) -> Bool { u?.host == "127.0.0.1" && u?.port == port }
    private func outside(_ u: URL?) { if let u, ["http", "https"].contains(u.scheme) { NSWorkspace.shared.open(u) } }

    /// Any other site opens in the browser: only the room's own page is ever shown here.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        if ours(a.request.url) { return .allow }
        if a.navigationType == .linkActivated { outside(a.request.url) }
        return .cancel
    }
    /// A link meant for a new tab ("Open file"): the browser's.
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        outside(a.request.url)
        return nil
    }
    /// The page asks for the microphone at every call; macOS asks once, and that is the question that counts.
    func webView(_ w: WKWebView, decideMediaCapturePermissionsFor o: WKSecurityOrigin, initiatedBy f: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
        o.host == "127.0.0.1" && o.port == port && type == .microphone ? .grant : .deny
    }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { w.reload() }
}

struct Page: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ v: WKWebView, context: Context) {}
}

func name(_ path: String) -> String { (path as NSString).lastPathComponent }

/// The projects, for the menu in the title bar and the one in the menu bar.
struct ProjectItems: View {
    let room: Room
    var keys = false
    var body: some View {
        ForEach(Array(room.projects.enumerated()), id: \.element) { i, p in
            let b = Toggle(name(p), isOn: Binding(get: { p == room.project }, set: { _ in if p != room.project { room.open(p) } }))
            if keys, i < 9 { b.keyboardShortcut(KeyEquivalent(Character("\(i + 1)"))) } else { b }
        }
        Divider()
        if keys { Button("Open Folder…") { room.add() }.keyboardShortcut("o") } else { Button("Open Folder…") { room.add() } }
        if let p = room.project, room.projects.contains(p) { Button("Remove \(name(p)) from This List") { room.forget(p) } }
    }
}

struct Starting: View {
    let name: String
    @State private var slow = false
    var body: some View {
        VStack(spacing: 8) {
            ProgressView("Opening \(name)…")
            Text("Still opening. The first start downloads the Claude SDK, which can take a few minutes.")
                .font(.callout).foregroundStyle(.secondary).opacity(slow ? 1 : 0)
        }
        .task { try? await Task.sleep(for: .seconds(10)); slow = true }
    }
}

struct Main: View {
    let room: Room
    var body: some View {
        Group {
            switch room.state {
            case .open: Page(web: room.web)
            case .starting: Starting(name: name(room.project ?? ""))
            case .failed(let why):
                ContentUnavailableView {
                    Text("\(name(room.project ?? "")) did not open")
                } description: { Text(why).textSelection(.enabled) } actions: {
                    Button("Try Again") { if let p = room.project { room.open(p) } }.keyboardShortcut(.defaultAction)
                    Button("Open Folder…") { room.add() }
                }
            case .choosing:
                ContentUnavailableView {
                    Text("Choose a project")
                } description: { Text("A folder with a figures or a tables folder in it.") } actions: {
                    ForEach(room.projects, id: \.self) { p in Button(name(p)) { room.open(p) }.help(p) }
                    Button("Open Folder…") { room.add() }
                }
            }
        }
        .frame(minWidth: 700, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .navigationTitle(room.project.map(name) ?? "Ceteris")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Menu(room.project.map(name) ?? "Projects") { ProjectItems(room: room) }.help("Switch project")
            }
        }
        .toolbar(removing: .title)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { NSApp.disableRelaunchOnLogin() }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
}

struct Ceteris: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @State private var room = Room()
    var body: some Scene {
        Window("Ceteris", id: "main") { Main(room: room) }
            .defaultSize(width: 1400, height: 900)
            .windowToolbarStyle(.unifiedCompact)
            .commands {
                CommandMenu("Project") { ProjectItems(room: room, keys: true) }
                CommandGroup(before: .toolbar) {
                    Button("Back") { room.web.goBack() }.keyboardShortcut("[")
                    Button("Reload") { room.web.reload() }.keyboardShortcut("r")
                    Button("Actual Size") { room.web.pageZoom = 1 }.keyboardShortcut("0")
                    Button("Zoom In") { room.web.pageZoom *= 1.1 }.keyboardShortcut("+")
                    Button("Zoom Out") { room.web.pageZoom /= 1.1 }.keyboardShortcut("-")
                    Divider()
                }
            }
    }
}

func selftest() {
    precondition(token(in: "control room with Claude: http://127.0.0.1:8766/room?token=aB-3_x") == "aB-3_x")
    precondition(token(in: "http://127.0.0.1:8766/  (Ctrl-C to stop)") == nil && token(in: "control room with Claude: http://127.0.0.1:8766/room?token=") == nil)
    let log = "127.0.0.1 - - [24/Dec/2026 13:09:05] \"GET /room HTTP/1.1\" 200 -\n"
    precondition(complaint("Traceback\nno figures/ or tables/ in X\n\(log)") == "There is no figures or tables folder in it.")
    precondition(complaint("Traceback\nunknown key 'x' in .room/config.toml\n") == "unknown key 'x' in .room/config.toml")
    precondition(complaint(log) == "The room stopped." && complaint("OSError: [Errno 48] Address already in use\n").hasPrefix("Port 8766 is taken"))
    precondition(adding("b", to: ["a"]) == ["a", "b"] && adding("a", to: ["a", "b"]) == ["a", "b"])
    print("selftest ok")
}

@main enum Start {
    static func main() { if CommandLine.arguments.contains("--selftest") { selftest() } else { Ceteris.main() } }
}
