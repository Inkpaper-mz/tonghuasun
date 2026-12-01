import AppKit
import Foundation
import SwiftUI

typealias Packet = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func text(_ key: String, _ fallback: String = "") -> String { self[key] as? String ?? fallback }
    func number(_ key: String) -> Double { (self[key] as? NSNumber)?.doubleValue ?? 0 }
    func int(_ key: String) -> Int { (self[key] as? NSNumber)?.intValue ?? 0 }
    func flag(_ key: String) -> Bool { self[key] as? Bool ?? false }
    func object(_ key: String) -> Packet { self[key] as? Packet ?? [:] }
    func rows(_ key: String) -> [Packet] { self[key] as? [Packet] ?? [] }
    func points(_ key: String) -> [[Double]] { self[key] as? [[Double]] ?? [] }
}

enum GamePage { case login, lobby, trade, result }

struct ChatMessage: Identifiable {
    let id = UUID()
    let nickname: String
    let text: String
    let isSystem: Bool

    init(_ packet: Packet) {
        nickname = packet.text("nick", "系统")
        text = packet.text("text")
        isSystem = packet.flag("system")
    }
}

struct QuoteActivity {
    var samples = 0
    var total = 0.0
    var lastPrice = 0.0
    var speed = 0.0
    var ratio = -1.0

    mutating func sample(price: Double, volume: Double) {
        speed = lastPrice > 0 ? price / lastPrice - 1 : 0
        lastPrice = price
        samples += 1
        total += volume
        ratio = samples >= 8 && total > 0 ? volume / (total / Double(samples)) : -1
    }
}

@MainActor
final class GameSession: ObservableObject {
    @Published var page: GamePage = .login
    @Published var nickname = ""
    @Published var serverAddress = ""
    @Published var status = "输入昵称开始"
    @Published var failure: String?
    @Published var connected = false
    @Published var connecting = false
    @Published var player: Packet = [:]
    @Published var config: Packet = [:]
    @Published var rooms: [Packet] = []
    @Published var room: Packet = [:]
    @Published var match: Packet = [:]
    @Published var stocks: [Packet] = []
    @Published var quotes: [String: Packet] = [:]
    @Published var indices: [Packet] = []
    @Published var account: Packet = [:]
    @Published var ranking: [Packet] = []
    @Published var chat: [ChatMessage] = []
    @Published var news: [Packet] = []
    @Published var result: Packet = [:]
    @Published var teams: Packet = [:]
    @Published var clock = "09:30"
    @Published var marketStatus = ""
    @Published var charts: [String: [[Double]]] = [:]
    @Published var tape: [String: [Packet]] = [:]
    private(set) var activity: [String: QuoteActivity] = [:]
    @Published var advice: Packet = [:]
    @Published var marketAdvice: Packet = [:]

    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var handshakeTask: Task<Void, Never>?
    private var launchTask: Task<Void, Never>?
    private var endpoint: URL?
    private var token: String?
    private var user = ""
    private var backend: Process?
    private var localEndpoint: URL?
    private var marketSequence: Int?
    private let dataDir: URL
    private let logURL: URL

    var playerID: String { player.text("id") }

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        if let testData = ProcessInfo.processInfo.environment["THK_DESKTOP_DATA_DIR"] {
            dataDir = URL(fileURLWithPath: testData, isDirectory: true)
            logURL = dataDir.appendingPathComponent("server.log")
        } else {
            dataDir = home.appendingPathComponent("Library/Application Support/TongHuaKui", isDirectory: true)
            logURL = home.appendingPathComponent("Library/Logs/TongHuaKui/server.log")
        }
    }

    func login() {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 12 else { failure = "请输入 1–12 字的昵称。"; return }
        let address = serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.isEmpty || Self.socketURL(address) != nil else {
            failure = "请输入服务器地址，例如 https://game.example.com 或 192.168.1.10:8899。"
            return
        }
        disconnect()
        user = trimmed
        failure = nil
        connecting = true
        if let address = Self.socketURL(address) {
            stopBackend()
            connect(address)
        } else {
            startLocalServer()
        }
    }

    static func socketURL(_ input: String) -> URL? {
        guard !input.isEmpty,
              var parts = URLComponents(string: input.contains("://") ? input : "http://" + input),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              ["", "/", "/ws", "/index.html"].contains(parts.path) else { return nil }
        switch parts.scheme?.lowercased() {
        case "https", "wss": parts.scheme = "wss"
        case "http", "ws": parts.scheme = "ws"
        default: return nil
        }
        parts.path = "/ws"
        return parts.url
    }

    private func connect(_ url: URL) {
        endpoint = url
        connecting = true
        status = "正在连接 \(url.host ?? "服务端")…"
        let connection = URLSession.shared.webSocketTask(with: url)
        connection.maximumMessageSize = 8 * 1024 * 1024
        socket = connection
        connection.resume()
        handshakeTask?.cancel()
        handshakeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self = self, !Task.isCancelled, self.socket === connection, self.connecting else { return }
            self.connectionLost()
        }
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let frame = try await connection.receive()
                    guard let self = self, self.socket === connection else { return }
                    let data: Data
                    switch frame {
                    case .string(let string): data = Data(string.utf8)
                    case .data(let bytes): data = bytes
                    @unknown default: continue
                    }
                    if let packet = (try? JSONSerialization.jsonObject(with: data)) as? Packet {
                        self.handle(packet)
                    }
                } catch {
                    guard let self = self, self.socket === connection else { return }
                    self.connectionLost()
                    return
                }
            }
        }
    }

    private func connectionLost() {
        handshakeTask?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        connected = false
        connecting = false
        guard !player.isEmpty, let endpoint = endpoint else {
            failure = "无法连接到游戏服务端。请核对地址后重试。"
            status = "连接失败"
            return
        }
        status = "连接已断开，正在重连…"
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let self = self else { return }
            self.connect(endpoint)
        }
    }

    func logout() {
        disconnect()
        page = .login
        player = [:]
        rooms = []
        room = [:]
        clearMatch()
        status = "输入昵称开始"
    }

    private func disconnect() {
        reconnectTask?.cancel()
        handshakeTask?.cancel()
        receiveTask?.cancel()
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        endpoint = nil
        connected = false
        connecting = false
        token = nil
    }

    func shutdown() {
        disconnect()
        stopBackend()
    }

    private func stopBackend() {
        launchTask?.cancel()
        if let process = backend, process.isRunning { process.terminate() }
        backend = nil
        localEndpoint = nil
        try? FileManager.default.removeItem(at: dataDir.appendingPathComponent("desktop-server.url"))
    }

    private func startLocalServer() {
        if let existing = localEndpoint, backend?.isRunning == true {
            connect(existing)
            return
        }
        stopBackend()
        let app = Bundle.main.resourceURL?.appendingPathComponent("app", isDirectory: true)
        guard let app = app, FileManager.default.fileExists(atPath: app.appendingPathComponent("server/server.js").path) else {
            localError("应用包缺少本地服务端。")
            return
        }
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("node").path,
            "/opt/homebrew/bin/node", "/usr/local/bin/node", "/opt/local/bin/node",
        ].compactMap { $0 }
        guard let node = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            localError("找不到 Node.js。请使用完整发行包，或安装 Node.js 后重试。")
            return
        }

        do {
            try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: logURL.path) {
                try Data().write(to: logURL)
            }
            let log = try FileHandle(forWritingTo: logURL)
            let offset = log.seekToEndOfFile()
            let child = Process()
            child.executableURL = URL(fileURLWithPath: node)
            child.currentDirectoryURL = app
            child.arguments = ["-e", """
                require('./server/server').main(['--host', '127.0.0.1', '--port', '0'])
                    .then(app => { if (app) console.log('THK_DESKTOP_READY ' + app.port); });
                """]
            var env = ProcessInfo.processInfo.environment
            env["THK_DATA"] = dataDir.appendingPathComponent("store.json").path
            child.environment = env
            child.standardOutput = log
            child.standardError = log
            try child.run()
            log.closeFile()
            backend = child
            nodeReadiness(child, offset: offset)
        } catch {
            localError("本地服务端启动失败：\(error.localizedDescription)")
        }
    }

    private func nodeReadiness(_ child: Process, offset: UInt64) {
        status = "正在启动本地游戏…"
        launchTask = Task { [weak self] in
            for _ in 0..<100 {
                guard let self = self, !Task.isCancelled, self.backend === child else { return }
                if !child.isRunning { self.localError("本地服务端已退出。日志位置：\(self.logURL.path)"); return }
                if let log = try? FileHandle(forReadingFrom: self.logURL) {
                    log.seek(toFileOffset: offset)
                    let text = String(decoding: log.readData(ofLength: 16384), as: UTF8.self)
                    log.closeFile()
                    if let row = text.split(separator: "\n").first(where: { $0.hasPrefix("THK_DESKTOP_READY ") }),
                       let port = Int(row.dropFirst("THK_DESKTOP_READY ".count)),
                       let url = URL(string: "ws://127.0.0.1:\(port)/ws") {
                        let address = "http://127.0.0.1:\(port)"
                        try? address.write(to: self.dataDir.appendingPathComponent("desktop-server.url"), atomically: true, encoding: .utf8)
                        self.localEndpoint = url
                        self.connect(url)
                        return
                    }
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            guard let self = self, self.backend === child else { return }
            self.stopBackend()
            self.localError("本地服务端启动超时。日志位置：\(self.logURL.path)")
        }
    }

    private func localError(_ message: String) {
        connecting = false
        failure = message
        status = "启动失败"
    }

    func send(_ type: String, _ fields: Packet = [:]) {
        guard connected, let socket = socket else { return }
        var packet = fields
        packet["t"] = type
        packet["reqId"] = UUID().uuidString
        guard let data = try? JSONSerialization.data(withJSONObject: packet),
              let text = String(data: data, encoding: .utf8) else { return }
        Task { [weak self] in
            do { try await socket.send(.string(text)) }
            catch {
                guard let self = self, self.socket === socket else { return }
                self.connectionLost()
            }
        }
    }

    private func clearMatch() {
        match = [:]
        account = [:]
        stocks = []
        quotes = [:]
        indices = []
        ranking = []
        news = []
        chat = []
        charts = [:]
        tape = [:]
        activity = [:]
        marketSequence = nil
        advice = [:]
        marketAdvice = [:]
        result = [:]
        teams = [:]
        clock = "09:30"
        marketStatus = ""
    }

    private func handle(_ packet: Packet) {
        switch packet.text("t") {
        case "welcome":
            connected = true
            var fields: Packet = ["nick": user]
            if let token = token { fields["token"] = token }
            send("login", fields)
        case "login_ok":
            handshakeTask?.cancel()
            connecting = false
            token = packet.text("token")
            player = packet.object("player")
            config = packet.object("config")
            status = "已连接"
            failure = nil
            if page == .login { page = .lobby }
            send("lobby:list")
        case "server:config": config = packet.object("config")
        case "lobby:rooms":
            rooms = packet.rows("rooms")
        case "room:joined", "room:update":
            let nextRoom = packet.object("room")
            if room.text("id") != nextRoom.text("id") { clearMatch(); page = .lobby }
            room = nextRoom
        case "room:left", "room:kicked":
            room = [:]
            clearMatch()
            page = .lobby
            send("lobby:list")
        case "game:start":
            let nextMatch = packet.object("match")
            if match.text("id") != nextMatch.text("id") { clearMatch() }
            match = nextMatch
            stocks = packet.rows("stocks")
            page = .trade
        case "tick":
            let previousClock = clock
            clock = packet.text("vclock", clock)
            let updates = packet.rows("quotes")
            let sequence = packet.int("marketSeq")
            if marketSequence != sequence {
                var tapeUpdate = clock < previousClock ? [:] : tape
                if clock < previousClock { activity.removeAll() }
                for quote in updates {
                    let id = quote.text("i")
                    let rows: [Packet] = quote.points("tr").compactMap { point in
                        guard point.count >= 3 else { return nil }
                        return ["time": clock, "p": point[0], "qty": point[1], "dir": point[2]]
                    }
                    let volume = rows.reduce(0.0) { $0 + $1.number("qty") }
                    activity[id, default: QuoteActivity()].sample(price: quote.number("p"), volume: volume)
                    if !rows.isEmpty { tapeUpdate[id] = Array((rows + (tapeUpdate[id] ?? [])).prefix(12)) }
                }
                tape = tapeUpdate
                marketSequence = sequence
            }
            quotes = Dictionary(updates.map { ($0.text("i"), $0) }, uniquingKeysWith: { _, latest in latest })
            indices = packet.rows("idx")
        case "break":
            if packet.flag("paused") { marketStatus = "管理员已暂停" }
            else if packet.flag("over") { marketStatus = "" }
            else if packet.flag("active") { marketStatus = "休市 · \(packet.int("leftSec")) 秒" }
        case "account": account = packet
        case "rank": ranking = packet.rows("list")
        case "chat": chat = Array((chat + [ChatMessage(packet)]).suffix(80))
        case "news": news = Array(([packet.object("news")] + news).prefix(50))
        case "kline": charts[packet.text("i") + "/" + packet.text("tf")] = packet.points("bars")
        case "ai:advice": advice = packet
        case "ai:market": marketAdvice = packet
        case "game:over":
            result = packet.object("result")
            teams = packet.object("teams")
            page = .result
        case "order:ack":
            if packet.flag("ok") { status = packet.text("msg", "操作成功") }
            else { failure = packet.text("msg", "委托未成功") }
        case "error":
            if page == .login { connecting = false }
            failure = packet.text("msg", "服务端拒绝了操作")
        default: break
        }
    }

}
