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

/// Where macOS keeps the microphone's switches; call.js links to it when the microphone is blocked.
let microphoneSettings = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"

/// The page's theme switch (room/site/app/theme.js): "auto" follows the system, and so does no choice yet.
let themes: Set = ["auto", "light", "dark"]
func look(_ theme: String) -> NSAppearance.Name? { theme == "dark" ? .darkAqua : theme == "light" ? .aqua : nil }

/// What is under way, asked of the page: [a call is on, the server's word on a typed question].
let busyCheck = """
const st = await fetch("/api/threads", { signal: AbortSignal.timeout(1500) }).then(r => r.json()).then(d => d.status.st).catch(() => "idle");
return [!!(window.CALL && window.CALL.on), st];
"""

/// What closing the room now would cut off, or nil when it would cut off nothing.
func warning(call: Bool, answer: String) -> String? {
    if call { return "This ends the call." }
    return ["idle", "done"].contains(answer) ? nil : "Claude is still working on an answer. This stops it."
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
final class Room: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    enum State: Equatable { case choosing, starting, open, failed(String) }
    var state = State.choosing
    var project: String?
    var projects: [String] { didSet { store.set(projects, forKey: "projects") } }
    var titles: [String: String] { didSet { store.set(titles, forKey: "titles") } }  // each project's own title, by path, as its page gave it
    @ObservationIgnored private let store: UserDefaults
    @ObservationIgnored let web: WKWebView
    @ObservationIgnored private var running: (task: Process, input: Pipe)?
    @ObservationIgnored private var turn = 0  // which start this is: a late word from an earlier room is dropped

    init(_ store: UserDefaults = .standard) {
        self.store = store
        projects = store.stringArray(forKey: "projects") ?? []
        titles = store.dictionary(forKey: "titles") as? [String: String] ?? [:]
        let c = WKWebViewConfiguration()
        c.mediaTypesRequiringUserActionForPlayback = []
        c.applicationNameForUserAgent = "CeterisApp"  // call.js words a blocked microphone by it
        web = WKWebView(frame: .zero, configuration: c)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        c.userContentController.add(self, name: "theme")
        wear(store.string(forKey: "theme") ?? "")
        let last = store.double(forKey: "zoom")
        zoom(last > 0 ? last : 1)
        if let last = store.string(forKey: "last"), projects.contains(last) { open(last) }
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

    /// Another project in place of this one, asked about first when that would cut something off.
    func change(to path: String) {
        Task { if await mayClose("Switch to \(title(path))?", "Switch") { open(path) } }
    }

    /// True at once unless a call or an answer is under way: then it is the person's answer to a sheet.
    func mayClose(_ question: String, _ yes: String) async -> Bool {
        guard state == .open, let cost = await underWay() else { return true }
        let a = NSAlert()
        (a.messageText, a.informativeText) = (question, cost)
        a.addButton(withTitle: yes)
        a.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard let w = web.window else { return a.runModal() == .alertFirstButtonReturn }
        w.deminiaturize(nil)
        return await a.beginSheetModal(for: w) == .alertFirstButtonReturn
    }

    private func underWay() async -> String? {
        await withCheckedContinuation { c in
            var told = false
            let tell = { (w: String?) in if !told { told = true; c.resume(returning: w) } }
            web.callAsyncJavaScript(busyCheck, in: nil, in: .page) { r in
                let v = (try? r.get()) as? [Any]
                tell(warning(call: v?.first as? Bool ?? false, answer: v?.last as? String ?? "idle"))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { tell(nil) }  // a page that hangs never holds up a quit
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
        store.set(path, forKey: "last")
    }

    func add() {
        let p = NSOpenPanel()
        (p.canChooseDirectories, p.canChooseFiles, p.prompt) = (true, false, "Open")
        p.message = "Choose a project folder: one with a figures or a tables folder in it."
        if p.runModal() == .OK, let u = p.url { change(to: u.path) }
    }

    /// Off the list only: a project that is open stays open.
    func forget(_ path: String) { projects.removeAll { $0 == path } }

    /// One theme for every project, kept by the app: the page gets it before it draws anything, and the window's frame wears it too.
    private func wear(_ theme: String) {
        let known = themes.contains(theme) ? theme : ""
        NSApplication.shared.appearance = look(known).flatMap { NSAppearance(named: $0) }
        let page = web.configuration.userContentController
        page.removeAllUserScripts()
        page.addUserScript(WKUserScript(source: "window.CETERIS_THEME = \"\(known)\"", injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let theme = m.body as? String, themes.contains(theme) else { return }
        store.set(theme, forKey: "theme")
        wear(theme)
    }

    /// One zoom for every project, kept for the next start.
    func zoom(_ to: Double) {
        web.pageZoom = min(3, max(0.5, to))
        store.set(web.pageZoom, forKey: "zoom")
    }

    /// The project's title, as its page shows it; the folder's name until it has opened once.
    func title(_ path: String?) -> String { path.map { titles[$0] ?? ($0 as NSString).lastPathComponent } ?? "" }

    // MARK: the page
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        w.evaluateJavaScript("document.documentElement.dataset.room || ''") { [self] v, _ in
            if let t = v as? String, !t.isEmpty, state == .open, let p = project, titles[p] != t { titles[p] = t }
        }
    }
    private func ours(_ u: URL?) -> Bool { u?.host == "127.0.0.1" && u?.port == port }
    private func outside(_ u: URL?) { if let u, ["http", "https"].contains(u.scheme) || u.absoluteString == microphoneSettings { NSWorkspace.shared.open(u) } }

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

/// The window's close button, ⌘W and the Window menu all quit, by the same question: the window itself never closes under a call.
final class CloseIsQuit: NSObject, NSWindowDelegate {
    private let next: NSWindowDelegate?  // SwiftUI's own, which hears everything else
    init(_ next: NSWindowDelegate?) { self.next = next }
    func windowShouldClose(_ w: NSWindow) -> Bool { NSApp.terminate(nil); return false }
    override func responds(to s: Selector!) -> Bool { super.responds(to: s) || next?.responds(to: s) == true }
    override func forwardingTarget(for s: Selector!) -> Any? { next }
}

struct WindowHook: NSViewRepresentable {
    final class V: NSView {
        private var hook: CloseIsQuit?
        override func viewDidMoveToWindow() {
            guard let w = window, hook == nil else { return }
            hook = CloseIsQuit(w.delegate)
            w.delegate = hook
        }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}

struct Page: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ v: WKWebView, context: Context) {}
}

/// The projects, for the menu in the title bar and the one in the menu bar.
struct ProjectItems: View {
    let room: Room
    var keys = false
    var body: some View {
        ForEach(Array(room.projects.enumerated()), id: \.element) { i, p in
            let b = Toggle(room.title(p), isOn: Binding(get: { p == room.project }, set: { _ in if p != room.project { room.change(to: p) } }))
            if keys, i < 9 { b.keyboardShortcut(KeyEquivalent(Character("\(i + 1)"))) } else { b }
        }
        Divider()
        if keys { Button("Open Folder…") { room.add() }.keyboardShortcut("o") } else { Button("Open Folder…") { room.add() } }
        if let p = room.project, room.projects.contains(p) { Button("Remove \(room.title(p)) from This List") { room.forget(p) } }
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
            case .starting: Starting(name: room.title(room.project))
            case .failed(let why):
                ContentUnavailableView {
                    Text("\(room.title(room.project)) did not open")
                } description: { Text(why).textSelection(.enabled) } actions: {
                    Button("Try Again") { if let p = room.project { room.open(p) } }.keyboardShortcut(.defaultAction)
                    Button("Open Folder…") { room.add() }
                }
            case .choosing:
                ContentUnavailableView {
                    Text("Choose a project")
                } description: { Text("A folder with a figures or a tables folder in it.") } actions: {
                    ForEach(room.projects, id: \.self) { p in Button(room.title(p)) { room.open(p) }.help(p) }
                    Button("Open Folder…") { room.add() }
                }
            }
        }
        .frame(minWidth: 700, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .background(WindowHook())
        .navigationTitle(room.project.map(room.title) ?? "Ceteris")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Menu(room.project.map(room.title) ?? "Projects") { ProjectItems(room: room) }.help("Switch project")
            }
        }
        .toolbar(removing: .title)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    var room: Room?
    func applicationDidFinishLaunching(_ n: Notification) { NSApp.disableRelaunchOnLogin() }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        guard let room, room.state == .open else { return .terminateNow }
        Task { a.reply(toApplicationShouldTerminate: await room.mayClose("Quit Ceteris?", "Quit")) }
        return .terminateLater
    }
}

struct Ceteris: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @State private var room = Room()
    var body: some Scene {
        Window("Ceteris", id: "main") { Main(room: room).onAppear { delegate.room = room } }
            .defaultSize(width: 1400, height: 900)
            .windowToolbarStyle(.unifiedCompact)
            .commands {
                CommandMenu("Project") { ProjectItems(room: room, keys: true) }
                CommandGroup(before: .toolbar) {
                    Button("Back") { room.web.goBack() }.keyboardShortcut("[")
                    Button("Reload") { room.web.reload() }.keyboardShortcut("r")
                    Button("Actual Size") { room.zoom(1) }.keyboardShortcut("0")
                    Button("Zoom In") { room.zoom(room.web.pageZoom * 1.1) }.keyboardShortcut("+")
                    Button("Zoom Out") { room.zoom(room.web.pageZoom / 1.1) }.keyboardShortcut("-")
                    Divider()
                }
            }
    }
}

@MainActor func selftest() {
    precondition(token(in: "control room with Claude: http://127.0.0.1:8766/room?token=aB-3_x") == "aB-3_x")
    precondition(token(in: "http://127.0.0.1:8766/  (Ctrl-C to stop)") == nil && token(in: "control room with Claude: http://127.0.0.1:8766/room?token=") == nil)
    let log = "127.0.0.1 - - [24/Dec/2026 13:09:05] \"GET /room HTTP/1.1\" 200 -\n"
    precondition(complaint("Traceback\nno figures/ or tables/ in X\n\(log)") == "There is no figures or tables folder in it.")
    precondition(complaint("Traceback\nunknown key 'x' in .room/config.toml\n") == "unknown key 'x' in .room/config.toml")
    precondition(complaint(log) == "The room stopped." && complaint("OSError: [Errno 48] Address already in use\n").hasPrefix("Port 8766 is taken"))
    precondition(adding("b", to: ["a"]) == ["a", "b"] && adding("a", to: ["a", "b"]) == ["a", "b"])
    // closing is asked about only while something would be cut off
    precondition(warning(call: false, answer: "idle") == nil && warning(call: false, answer: "done") == nil)
    precondition(warning(call: true, answer: "idle") == "This ends the call." && warning(call: true, answer: "writing") == "This ends the call.")
    for st in ["thinking", "writing", "waiting"] { precondition(warning(call: false, answer: st)?.hasPrefix("Claude is still working") == true) }
    // removing the open project from the list leaves it open
    let suite = "ceteris-selftest", store = UserDefaults(suiteName: suite)!  // one name: macOS leaves an emptied file behind
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    store.set(["/a", "/b"], forKey: "projects")
    precondition(look("dark") == .darkAqua && look("light") == .aqua && look("auto") == nil && look("") == nil)
    let script = { (r: Room) in r.web.configuration.userContentController.userScripts.map(\.source) }
    store.set("purple", forKey: "theme")
    precondition(script(Room(store)) == ["window.CETERIS_THEME = \"\""] && NSApplication.shared.appearance == nil)
    store.set("dark", forKey: "theme")  // the theme of the last time is worn before the first window, and handed to the page
    let room = Room(store)
    precondition(script(room) == ["window.CETERIS_THEME = \"dark\""] && NSApplication.shared.appearance?.name == .darkAqua)
    (room.project, room.state) = ("/a", .open)
    room.forget("/a")
    precondition(room.projects == ["/b"] && store.stringArray(forKey: "projects") == ["/b"] && room.project == "/a" && room.state == .open)
    // the zoom of the last time, for every project, within what can still be read
    let kept = Room(store)
    precondition(kept.web.pageZoom == 1)
    kept.zoom(1.5)
    precondition(kept.web.pageZoom == 1.5 && Room(store).web.pageZoom == 1.5)
    kept.zoom(99); precondition(Room(store).web.pageZoom == 3)
    kept.zoom(0.01); precondition(Room(store).web.pageZoom == 0.5)
    store.set(0, forKey: "zoom"); precondition(Room(store).web.pageZoom == 1)
    // a project goes by its own title once it has opened, by its folder's name until then
    precondition(kept.title("/x/folder") == "folder")
    kept.titles["/x/folder"] = "A Study of Wages"
    precondition(kept.title("/x/folder") == "A Study of Wages" && Room(store).title("/x/folder") == "A Study of Wages")
    print("selftest ok")
}

@main enum Start {
    @MainActor static func main() { if CommandLine.arguments.contains("--selftest") { selftest() } else { Ceteris.main() } }
}
