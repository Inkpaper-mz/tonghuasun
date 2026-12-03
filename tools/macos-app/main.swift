import AppKit
import SwiftUI
import UniformTypeIdentifiers

let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"

private func money(_ value: Double) -> String { String(format: "%.2f", value) }
private func pct(_ value: Double) -> String { String(format: "%+.2f%%", value * 100) }
private func movement(_ value: Double) -> Color { value > 0 ? .red : value < 0 ? .green : .secondary }

private struct BuyFees {
    let commissionRate: Double
    let minimumCommission: Double
    let transferRate: Double

    init(config: Packet) {
        let fee = config.object("fee")
        commissionRate = fee["commissionRate"] as? Double ?? 0.00025
        minimumCommission = fee["commissionMin"] as? Double ?? 5
        transferRate = fee["transferFee"] as? Double ?? 0.00001
    }

    func cost(price: Double, quantity: Int) -> Double {
        let amount = orderCents(orderCents(price) * Double(quantity))
        let fee = orderCents(max(amount * commissionRate, minimumCommission) + amount * transferRate)
        return orderCents(amount + fee)
    }
}

// Match the matching engine's cent rounding for positive order amounts.
private func orderCents(_ value: Double) -> Double { (value * 100 + 0.5).rounded(.down) / 100 }

private func affordableOrderQuantity(cash: Double, price: Double, lot: Int, fees: BuyFees) -> Int {
    guard cash.isFinite, cash > 0, price.isFinite, price > 0, lot > 0 else { return 0 }
    let lotCost = orderCents(price) * Double(lot)
    let upper = (cash / lotCost).rounded(.down)
    guard upper.isFinite, upper >= 1, upper < Double(Int.max / lot) else { return 0 }
    var low = 0
    var high = Int(upper)
    while low < high {
        let mid = low + (high - low + 1) / 2
        if fees.cost(price: price, quantity: mid * lot) <= cash + 1e-9 { low = mid }
        else { high = mid - 1 }
    }
    return low * lot
}
private let modes = ["1v1": "单挑", "ffa": "多人混战", "team": "红蓝团战"]
private let terminalBlue = Color(red: 0.12, green: 0.29, blue: 0.48)
private let terminalNavy = Color(red: 0.07, green: 0.17, blue: 0.31)
private let terminalLine = Color(nsColor: .separatorColor)
private let terminalHeader = Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
private let terminalPaper = Color(nsColor: .textBackgroundColor)
private let terminalStripe = Color.primary.opacity(0.028)
private let chartColors: [Color] = [.accentColor, .orange, .mint, .pink, .purple, .cyan]

struct PacketRows<Row: View>: View {
    let items: [Packet]
    let row: (Int, Packet) -> Row
    init(items: [Packet], @ViewBuilder row: @escaping (Int, Packet) -> Row) {
        self.items = items
        self.row = row
    }
    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            row(index, item)
        }
    }
}

struct Panel<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 9).frame(height: 25)
                .background(terminalHeader)
            Divider()
            VStack(alignment: .leading, spacing: 8) { content }
                .padding(9).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(terminalPaper)
        .overlay(Rectangle().strokeBorder(terminalLine.opacity(0.7)))
    }
}

private struct TitleLogo: View {
    var body: some View {
        Canvas { context, _ in
            let background = Path(roundedRect: CGRect(x: 0, y: 0, width: 28, height: 28), cornerRadius: 5)
            context.fill(background, with: .color(Color(red: 224 / 255, green: 31 / 255, blue: 38 / 255)))

            var glyph = Path()
            glyph.addRect(CGRect(x: 7, y: 5, width: 14, height: 3))
            glyph.addRect(CGRect(x: 4, y: 10, width: 20, height: 3))
            glyph.move(to: CGPoint(x: 10, y: 13))
            glyph.addLine(to: CGPoint(x: 13, y: 13))
            glyph.addLine(to: CGPoint(x: 12, y: 16))
            glyph.addLine(to: CGPoint(x: 22, y: 16))
            glyph.addLine(to: CGPoint(x: 21, y: 21))
            glyph.addQuadCurve(to: CGPoint(x: 17, y: 24), control: CGPoint(x: 20.5, y: 24))
            glyph.addLine(to: CGPoint(x: 14, y: 24))
            glyph.addLine(to: CGPoint(x: 13.5, y: 21))
            glyph.addLine(to: CGPoint(x: 17, y: 21))
            glyph.addQuadCurve(to: CGPoint(x: 18, y: 20), control: CGPoint(x: 17.8, y: 21))
            glyph.addLine(to: CGPoint(x: 18.25, y: 19))
            glyph.addLine(to: CGPoint(x: 8, y: 19))
            glyph.closeSubpath()
            // The toolbar glyph is only 28 points. Keep white edge pixels fully opaque.
            context.fill(glyph, with: .color(.white), style: FillStyle(antialiased: false))
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }
}

struct GameView: View {
    @ObservedObject var game: GameSession
    @State private var confirmLeave = false
    @AppStorage("terminalDark") private var terminalDark = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                TitleLogo()
                Text("同花损").font(.system(size: 14, weight: .semibold))
                Text("模拟行情终端").font(.system(size: 11)).foregroundColor(.white.opacity(0.75))
                Spacer()
                Button(terminalDark ? "日间" : "夜间") { terminalDark.toggle() }.buttonStyle(.plain).keyboardShortcut("d")
                if game.page != .login {
                    Text(game.player.text("nick") + " · " + game.player.text("tier"))
                        .foregroundColor(.white.opacity(0.85))
                    Button(game.page == .trade ? "弃赛" : "退出登录") {
                        if game.page == .trade { confirmLeave = true }
                        else { game.logout() }
                    }.buttonStyle(.plain)
                }
            }
            .font(.system(size: 12))
            .foregroundColor(.white)
            .padding(.horizontal, 11).frame(height: 34)
            .background(LinearGradient(colors: [terminalBlue, terminalNavy], startPoint: .top, endPoint: .bottom))
            Divider()
            Group {
                switch game.page {
                case .login: login
                case .lobby: LobbyView(game: game)
                case .trade: TradeView(game: game)
                case .result: ResultView(game: game)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Circle().fill(game.connected ? Color.green : .secondary).frame(width: 7, height: 7)
                Text(game.status).lineLimit(1)
                Spacer()
                Text("v\(appVersion)")
            }
            .font(.caption).foregroundColor(.secondary)
            .padding(.horizontal, 10).frame(height: 25).background(terminalHeader)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(terminalDark ? .dark : .light)
        .alert("确认弃赛？", isPresented: $confirmLeave) {
            Button("弃赛", role: .destructive) { game.send("room:leave") }
            Button("继续对局", role: .cancel) {}
        } message: { Text("本局将按弃赛规则结算。") }
        .alert("操作提示", isPresented: Binding(
            get: { game.failure != nil },
            set: { if !$0 { game.failure = nil } }
        )) {
            Button("好") { game.failure = nil }
        } message: { Text(game.failure ?? "") }
    }

    private var login: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("加入模拟市场").font(.system(size: 32, weight: .semibold))
            Text("在本机与 AI 对战，或连接联机服务器。").foregroundColor(.secondary)
            TextField("玩家昵称", text: $game.nickname)
                .textFieldStyle(.roundedBorder).accessibilityLabel("玩家昵称")
            TextField("服务器地址（留空启动本地游戏）", text: $game.serverAddress)
                .textFieldStyle(.roundedBorder).accessibilityLabel("服务器地址")
            HStack {
                Button("进入游戏") { game.login() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(game.connecting || game.nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if game.connecting { ProgressView().controlSize(.small) }
            }
        }
        .padding(18).frame(maxWidth: 420)
        .background(terminalPaper).overlay(Rectangle().strokeBorder(terminalLine))
    }
}

struct LobbyView: View {
    @ObservedObject var game: GameSession
    @State private var mode = "ffa"
    @State private var capacity = "8"
    @State private var cash = 1_000_000
    @State private var bots = true
    @State private var chatText = ""
    @State private var roomSearch = ""
    @State private var joinCode = ""

    private var currentPlayer: Packet {
        game.room.rows("players").first { $0.text("id") == game.playerID } ?? [:]
    }
    private var canStart: Bool { game.room.text("status") == "waiting" && game.connected }
    private var cashOptions: [Int] { game.config["startCashOptions"] as? [Int] ?? [100_000, 1_000_000, 5_000_000] }
    private var minimumCapacity: Int { mode == "team" ? 4 : 2 }
    private var maximumCapacity: Int { game.config["maxPlayers"] as? Int ?? 30 }
    private var requestedCapacity: Int? {
        if mode == "1v1" { return 2 }
        guard let count = Int(capacity.trimmingCharacters(in: .whitespaces)),
              count >= minimumCapacity, count <= maximumCapacity else { return nil }
        return count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(game.room.isEmpty ? "对战大厅" : game.room.text("name"))
                    .font(.title2.weight(.semibold))
                if game.room.isEmpty {
                    HStack(alignment: .top, spacing: 16) { createRoom; roomList }
                } else {
                    HStack(alignment: .top, spacing: 16) { currentRoom; chat }
                }
            }.padding(24)
        }
    }

    private var createRoom: some View {
        Panel("开一局") {
            Picker("模式", selection: $mode) {
                Text("1v1 单挑").tag("1v1")
                Text("多人混战").tag("ffa")
                Text("红蓝团战").tag("team")
            }
            if mode != "1v1" {
                HStack {
                    Text("人数上限")
                    TextField("人数上限", text: $capacity).textFieldStyle(.roundedBorder).frame(width: 65)
                    Text("\(minimumCapacity)–\(maximumCapacity) 人").foregroundColor(.secondary)
                }
            }
            Picker("初始资金", selection: $cash) {
                ForEach(cashOptions, id: \.self) { Text("\($0.formatted()) 元").tag($0) }
            }
            Toggle("允许 AI 补位", isOn: $bots)
            HStack {
                Button("快速匹配") { create("room:quick") }.buttonStyle(.borderedProminent)
                Button("创建房间") { create("room:create") }
            }.disabled(!game.connected || requestedCapacity == nil)
        }
    }

    private func create(_ message: String) {
        guard let count = requestedCapacity else { return }
        game.send(message, [
            "mode": mode, "maxPlayers": count,
            "startCash": cash, "fillBots": bots,
        ])
    }

    private var roomList: some View {
        Panel("可加入的房间") {
            HStack {
                TextField("按房号加入", text: $joinCode).onSubmit(joinByCode)
                Button("加入", action: joinByCode).disabled(!game.connected || joinCode.isEmpty)
                Button("刷新") { game.send("lobby:list") }
            }
            TextField("筛选房间或房主", text: $roomSearch)
            let available = game.rooms.filter { room in
                roomSearch.isEmpty || [room.text("name"), room.text("hostNick"), room.text("id")]
                    .contains { $0.localizedCaseInsensitiveContains(roomSearch) }
            }
            if available.isEmpty { Text("暂无符合条件的房间").foregroundColor(.secondary) }
            PacketRows(items: available) { _, room in
                HStack {
                    VStack(alignment: .leading) {
                        Text(room.text("name")).fontWeight(.medium)
                        Text("\(modes[room.text("mode")] ?? room.text("mode")) · \(room.int("playerCount"))/\(room.int("maxPlayers")) 人")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("加入") { game.send("room:join", ["roomId": room.text("id")]) }
                        .disabled(room.text("status") != "waiting" || !game.connected)
                }
            }
        }
    }

    private func joinByCode() {
        let id = joinCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !id.isEmpty { game.send("room:join", ["roomId": id]) }
    }

    private var currentRoom: some View {
        Panel("房间成员") {
            Text("\(modes[game.room.text("mode")] ?? "") · \(game.room.rows("players").count)/\(game.room.int("maxPlayers")) 人")
                .foregroundColor(.secondary)
            PacketRows(items: game.room.rows("players")) { _, player in
                HStack {
                    Text(player.text("nick"))
                    if player.flag("isHost") { Text("房主").font(.caption).foregroundColor(.secondary) }
                    if player.flag("isBot") { Text("AI").font(.caption).foregroundColor(.secondary) }
                    Spacer()
                    Text(player.flag("ready") ? "已准备" : "未准备").font(.caption)
                    if currentPlayer.flag("isHost"), player.text("id") != game.playerID, !player.flag("isBot"), canStart {
                        Button("移出") { game.send("room:kick", ["playerId": player.text("id")]) }
                    }
                }
            }
            HStack {
                if game.room.text("status") == "countdown" {
                    Text("\(game.room.int("countdown")) 秒后开盘").foregroundColor(.secondary)
                } else {
                    Button(currentPlayer.flag("ready") ? "取消准备" : "准备") {
                        game.send("room:ready", ["ready": !currentPlayer.flag("ready")])
                    }.disabled(!canStart)
                    if currentPlayer.flag("isHost") {
                        Button("开始游戏") { game.send("room:start") }.buttonStyle(.borderedProminent)
                            .disabled(!canStart)
                    }
                }
                Button("离开房间") { game.send("room:leave") }.disabled(!game.connected)
            }
        }
    }

    private var chat: some View {
        Panel("房间聊天") { ChatView(game: game, draft: $chatText).frame(height: 240) }
    }
}

private struct ChatScrollPosition: PreferenceKey {
    static var defaultValue: CGFloat? { nil }
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        value = nextValue() ?? value
    }
}

struct ChatView: View {
    @ObservedObject var game: GameSession
    @Binding var draft: String
    @State private var followsLatest = true
    @Namespace private var messageArea
    private let bottom = "聊天记录末尾"

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { viewport in
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            if game.chat.isEmpty {
                                Text("暂无消息").foregroundColor(.secondary)
                            }
                            ForEach(game.chat) { message in
                                (Text(message.nickname + "：").fontWeight(.semibold) + Text(message.text))
                                    .foregroundColor(message.isSystem ? .secondary : .primary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Color.clear.frame(height: 1)
                                .id(bottom)
                                .background(GeometryReader { marker in
                                    Color.clear.preference(key: ChatScrollPosition.self,
                                        value: marker.frame(in: .named(messageArea)).maxY)
                                })
                        }
                        .padding(.horizontal, 8).padding(.top, 6)
                        .frame(width: viewport.size.width, alignment: .leading)
                    }
                    .coordinateSpace(name: messageArea)
                    .onPreferenceChange(ChatScrollPosition.self) { end in
                        if let end { followsLatest = end <= viewport.size.height + 10 }
                    }
                    .onAppear { reader.scrollTo(bottom, anchor: .bottom) }
                    .onChange(of: game.chat.last?.id) { _ in
                        if followsLatest { reader.scrollTo(bottom, anchor: .bottom) }
                    }
                    .onChange(of: viewport.size) { _ in
                        if followsLatest { reader.scrollTo(bottom, anchor: .bottom) }
                    }
                }
            }
            Divider()
            HStack(spacing: 8) {
                TextField("发送消息", text: $draft).textFieldStyle(.roundedBorder).onSubmit(send)
                Button("发送", action: send).disabled(!game.connected || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(7).fixedSize(horizontal: false, vertical: true)
            .background(terminalPaper)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func send() {
        let message = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard !message.isEmpty, game.connected else { return }
        game.send("room:chat", ["text": message])
        draft = ""
    }
}

struct TradeView: View {
    @ObservedObject var game: GameSession
    @State private var stockID = ""
    @State private var search = ""
    @State private var onlyFavorites = false
    @State private var marketFilter = ""
    @State private var sectorFilter = ""
    @State private var sortKey = "涨幅"
    @State private var showTools = false
    @State private var actionTitle = ""
    @State private var actionDetail = ""
    @State private var pendingCommands: [(String, Packet)] = []
    @State private var confirmAction = false
    @State private var batchTask: Task<Void, Never>?
    @FocusState private var focusField: InputFocus?
    @AppStorage("confirmSimulatedOrder") private var confirmOrder = true
    @AppStorage("chartShowMA") private var showMA = true
    @AppStorage("chartShowVolume") private var showVolume = true
    @AppStorage("chartShowMACD") private var showMACD = true

    private enum InputFocus: Hashable { case search, price, quantity }
    @AppStorage("favoriteStocks") private var favorites = ""
    @State private var timeframe = "1d"
    @State private var candleWindow = ChartWindow(count: 90)
    @State private var intradayWindow = ChartWindow(count: 120)
    @State private var side = "buy"
    @State private var orderType = "limit"
    @State private var price = ""
    @State private var quantity = ""
    @State private var quantityFraction: Double?
    @State private var tab: AccountTab = .positions
    @State private var draft = ""
    @State private var showAdvice = false
    @State private var newsPopup: Packet = [:]
    @StateObject private var accountWindows = AccountWindows()
    @State private var purchaseSector = ""

    private let tabWidth: CGFloat = 65
    private let tabHeight: CGFloat = 25
    private let tabBarSpace = "账户标签栏"

    private var stock: Packet { game.stocks.first { $0.text("id") == stockID } ?? [:] }
    private var quote: Packet { game.quotes[stockID] ?? [:] }
    private var halted: Bool { quote.flag("halted") }
    private var lotSize: Int { max(1, stock["lotSize"] as? Int ?? game.config["lotSize"] as? Int ?? 100) }
    private var availableCash: Double { game.account["available"] as? Double ?? game.account.number("cash") }
    private var sellable: Int {
        max(0, game.account.rows("positions").first { $0.text("i") == stockID }?.int("avail") ?? 0)
    }
    private var defaultLimitPrice: Double {
        quote.points(side == "buy" ? "s" : "b").first?.first ?? last
    }
    private var enteredLimitPrice: Double {
        let input = price.trimmingCharacters(in: .whitespaces)
        return input.isEmpty ? defaultLimitPrice : Double(input) ?? 0
    }
    private var reservationPrice: Double {
        if orderType == "limit" { return enteredLimitPrice }
        let upperLimit = quote.number("limitUp")
        return upperLimit > 0 ? upperLimit : stock.number("limitUp")
    }
    private var maxBuyQuantity: Int {
        return affordableOrderQuantity(cash: availableCash, price: reservationPrice, lot: lotSize,
                                       fees: BuyFees(config: game.config))
    }
    private var orderQuantity: String {
        guard let fraction = quantityFraction else { return quantity }
        let maximum = side == "sell" ? sellable : maxBuyQuantity
        if fraction == 1 { return String(maximum) }
        return String(Int((Double(maximum) * fraction / Double(lotSize)).rounded(.down)) * lotSize)
    }
    private var latestHeadline: Packet {
        game.news.first { $0.text("level") == "hot" || $0.flag("admin") } ?? [:]
    }
    private var last: Double { quote.number("p") > 0 ? quote.number("p") : stock.number("prevClose") }
    private var selectedMatches: [Packet] {
        game.stocks.filter { row in
            let text = [row.text("id"), row.text("name"), row.text("sector"), row.text("pinyin")].joined(separator: " ")
            return (!onlyFavorites || isFavorite(row.text("id"))) &&
                (marketFilter.isEmpty || marketFilter == row.text("market")) &&
                (sectorFilter.isEmpty || sectorFilter == row.text("sector")) &&
                (search.isEmpty || text.localizedCaseInsensitiveContains(search))
        }.sorted { a, b in
            let aID = a.text("id"), bID = b.text("id")
            let lhs = game.quotes[aID] ?? [:], rhs = game.quotes[bID] ?? [:]
            if sortKey == "代码" { return aID < bID }
            let x = sortValue(a, lhs)
            let y = sortValue(b, rhs)
            return x == y ? aID < bID : x > y
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            tradeToolbar
            Divider()
            VSplitView {
                HSplitView {
                    market.frame(minWidth: 222, idealWidth: 240, maxWidth: 270)
                    instrument.frame(minWidth: 430, maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
                    ScrollView {
                        VStack(spacing: 6) { orderBook; orderEntry; tradeTape }.padding(5)
                    }.frame(minWidth: 210, idealWidth: 224, maxWidth: 246)
                }
                .frame(minHeight: 376, idealHeight: 490)
                account.frame(minHeight: 160, idealHeight: 186)
            }
            Divider()
            HStack(spacing: 13) {
                PacketRows(items: game.indices) { _, index in
                    Text("\(index.text("n")) \(money(index.number("v"))) \(pct(index.number("pct")))")
                        .monospacedDigit().foregroundColor(movement(index.number("pct")))
                }
                Spacer()
                if !game.marketStatus.isEmpty { Text(game.marketStatus).foregroundColor(.orange) }
                Text(game.clock).monospacedDigit()
            }.font(.system(size: 11)).padding(.horizontal, 9).frame(height: 24).background(terminalHeader)
        }
        .controlSize(.small).font(.system(size: 12))
        .onAppear { select(game.stocks.first?.text("id") ?? "") }
        .onChange(of: game.match.text("id")) { _ in select(game.stocks.first?.text("id") ?? "") }
        .onChange(of: timeframe) { _ in
            candleWindow.offset = 0
            intradayWindow.offset = 0
            requestChart()
        }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in requestChart() }
        .task(id: latestHeadline.text("id")) {
            let incoming = latestHeadline
            newsPopup = incoming
            guard !incoming.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled { newsPopup = [:] }
        }
        .overlay(alignment: .topTrailing) {
            if !newsPopup.isEmpty { newsBanner.padding(8).padding(.top, 27) }
        }
        .sheet(isPresented: $showAdvice) { advice }
        .sheet(isPresented: $showTools) { toolsPanel }
        .alert(actionTitle, isPresented: $confirmAction) {
            Button("确认", role: .destructive) { runPending() }
            Button("取消", role: .cancel) { pendingCommands = [] }
        } message: { Text(actionDetail) }
        .onDisappear { batchTask?.cancel(); accountWindows.closeAll() }
    }

    private var newsBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "bell.badge").foregroundColor(.orange).accessibilityHidden(true)
            Button {
                activate(.news)
                newsPopup = [:]
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("即时资讯").fontWeight(.semibold)
                    Text(newsPopup.text("title")).lineLimit(2)
                    Text(newsPopup.text("body")).foregroundColor(.secondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { newsPopup = [:] } label: {
                Image(systemName: "xmark").padding(3)
            }.buttonStyle(.plain).accessibilityLabel("关闭资讯")
        }
        .padding(9).frame(width: 310)
        .background(terminalPaper)
        .overlay(Rectangle().strokeBorder(Color.orange.opacity(0.7)).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
    }

    private var tradeToolbar: some View {
        HStack(spacing: 7) {
            Button("买入") { focusOrder("buy") }.foregroundColor(.red).keyboardShortcut(KeyEquivalent("\u{F704}"), modifiers: [])
            Button("卖出") { focusOrder("sell") }.foregroundColor(.green).keyboardShortcut(KeyEquivalent("\u{F705}"), modifiers: [])
            Button("撤单") { activate(.orders) }.keyboardShortcut(KeyEquivalent("\u{F706}"), modifiers: [])
            Divider().frame(height: 15)
            Button("持仓") { activate(.positions) }.keyboardShortcut(KeyEquivalent("\u{F707}"), modifiers: [])
            Button("委托") { activate(.orders) }.keyboardShortcut(KeyEquivalent("\u{F708}"), modifiers: [])
            Button("成交") { activate(.trades) }.keyboardShortcut(KeyEquivalent("\u{F709}"), modifiers: [])
            Button("排行") { activate(.ranking) }
            Button("资讯") { activate(.news) }
            Button("全部撤单", action: cancelAll).disabled(!game.connected)
            Button("一键清仓", action: flatten).disabled(!game.connected)
                .help("以市价卖出本局所有股票的可卖持仓")
            Button("设置 / 工具") { showTools = true }
            Button("搜索") { focusField = .search }.keyboardShortcut("k")
            Divider().frame(height: 15)
            Button("AI 诊断", action: requestAdvice).disabled(stockID.isEmpty || !game.connected)
            Spacer()
            Text("模拟对局").foregroundColor(.secondary)
        }
        .padding(.horizontal, 8).frame(height: 30).background(terminalHeader)
    }

    private func requestAdvice() {
        game.send("ai:advice", ["stockId": stockID])
        game.send("ai:advice")
        showAdvice = true
    }

    private var market: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("行情报价").fontWeight(.semibold)
                Spacer()
                Text("\(selectedMatches.count) 只").foregroundColor(.secondary)
            }.padding(.horizontal, 7).frame(height: 24).background(terminalHeader)
            Divider()
            HStack(spacing: 4) {
                TextField("代码 / 名称 / 板块", text: $search).textFieldStyle(.roundedBorder).focused($focusField, equals: .search)
                Toggle("自选", isOn: $onlyFavorites)
            }.padding(4)
            HStack(spacing: 4) {
                Picker("市场", selection: $marketFilter) {
                    Text("全部").tag("")
                    Text("A 股").tag("cn")
                    Text("美股").tag("us")
                }
                Picker("排序", selection: $sortKey) {
                    ForEach(["涨幅", "代码", "现价", "成交量", "换手率", "涨速", "量比"], id: \.self) { Text($0) }
                }
            }.padding(.horizontal, 5).padding(.bottom, 4)
            HStack(spacing: 4) {
                Picker("板块", selection: $sectorFilter) {
                    Text("全部板块").tag("")
                    ForEach(tradingSectors(game.stocks), id: \.self) { Text($0) }
                }
                Button("买板块") {
                    purchaseSector = sectorFilter
                    activate(.sectorBuy)
                }
                .disabled(sectorFilter.isEmpty)
            }.padding(.horizontal, 5).padding(.bottom, 4)
            HStack(spacing: 4) {
                Text("☆").frame(width: 16)
                Text("代码").frame(width: 46, alignment: .leading)
                Text("名称").frame(maxWidth: .infinity, alignment: .leading)
                Text("现价").frame(width: 49, alignment: .trailing)
                Text("涨跌%").frame(width: 50, alignment: .trailing)
            }.font(.system(size: 10)).foregroundColor(.secondary)
                .padding(.horizontal, 5).frame(height: 22).background(terminalHeader)
            ScrollView {
                let rows = selectedMatches.map { (stockID: $0.text("id"), name: $0.text("name")) }
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.stockID) { index, entry in
                        let id = entry.stockID
                        let quote = game.quotes[id] ?? [:]
                        let rate = change(for: quote)
                        HStack(spacing: 4) {
                            Button { toggleFavorite(id) } label: {
                                Image(systemName: isFavorite(id) ? "star.fill" : "star")
                                    .foregroundColor(isFavorite(id) ? .orange : .secondary)
                                    .frame(width: 16, height: 22).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel("自选")
                            Button {
                                select(id)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(id).foregroundColor(.accentColor).lineLimit(1)
                                        .frame(width: 46, alignment: .leading)
                                    Text(entry.name).lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(quote.isEmpty ? "—" : money(quote.number("p")))
                                        .foregroundColor(movement(rate)).frame(width: 49, alignment: .trailing)
                                    Text(quote.flag("halted") ? "停牌" : quote.isEmpty ? "—" : pct(rate))
                                        .foregroundColor(quote.flag("halted") ? .orange : movement(rate))
                                        .frame(width: 50, alignment: .trailing)
                                }
                                .monospacedDigit().frame(maxWidth: .infinity).frame(height: 22)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        .padding(.horizontal, 5).frame(height: 22)
                        .background(id == stockID ? Color.accentColor.opacity(0.19) : index.isMultiple(of: 2) ? Color.clear : terminalStripe)
                        Divider()
                    }
                }
            }
        }.background(terminalPaper)
    }

    private func isFavorite(_ id: String) -> Bool { favorites.split(separator: ",").contains(Substring(id)) }

    private func toggleFavorite(_ id: String) {
        var ids = Set(favorites.split(separator: ",").map(String.init))
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        favorites = ids.sorted().joined(separator: ",")
    }

    private func sortValue(_ stock: Packet, _ quote: Packet) -> Double {
        switch sortKey {
        case "现价": return quote.number("p")
        case "成交量": return quote.number("v")
        case "换手率":
            let floatValue = stock.number("floatMv")
            return floatValue > 0 ? quote.number("v") * stock.number("prevClose") / floatValue : -1
        case "涨速": return game.activity[stock.text("id")]?.speed ?? 0
        case "量比": return game.activity[stock.text("id")]?.ratio ?? -1
        default: return change(for: quote)
        }
    }

    private func change(for quote: Packet) -> Double {
        let previous = quote.number("pc")
        return previous > 0 ? quote.number("p") / previous - 1 : 0
    }

    private func select(_ id: String) {
        guard !id.isEmpty else { return }
        stockID = id
        candleWindow.offset = 0
        intradayWindow.offset = 0
        price = ""
        quantity = ""
        quantityFraction = side == "sell" ? 1 : nil
        requestChart()
    }

    private func requestChart() {
        guard !stockID.isEmpty else { return }
        game.send("kline:get", ["stockId": stockID, "tf": timeframe == "分时" ? "1m" : timeframe])
    }

    private var instrument: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Text(stock.text("name", "行情详情")).fontWeight(.semibold).lineLimit(1)
                Text(stockID).foregroundColor(.accentColor).fixedSize()
                Text(money(last)).font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundColor(movement(change(for: quote))).fixedSize()
                Text(pct(change(for: quote))).foregroundColor(movement(change(for: quote))).fixedSize()
                Spacer(minLength: 3)
                Picker("周期", selection: $timeframe) {
                    Text("分时").tag("分时")
                    Text("1 分").tag("1m")
                    Text("5 分").tag("5m")
                    Text("15 分").tag("15m")
                    Text("日 K").tag("1d")
                }.labelsHidden().pickerStyle(.segmented).frame(width: 174)
            }.padding(.horizontal, 7).frame(height: 27).background(terminalHeader)
            Divider()
            HStack(spacing: 10) {
                Text("开 \(money(quote.number("o")))  高 \(money(quote.number("h")))  低 \(money(quote.number("l")))")
                Text("量 \(quote.int("v").formatted())")
                Spacer()
                if halted {
                    Label("停牌 · 剩余 \(quote.int("haltTicksLeft")) 虚拟分钟", systemImage: "pause.circle.fill")
                        .font(.system(size: 10, weight: .semibold)).foregroundColor(.orange)
                } else {
                    Text(stock.text("sector"))
                }
            }.font(.system(size: 10)).foregroundColor(.secondary)
                .padding(.horizontal, 7).frame(height: 22)
            let chartBars = game.charts[stockID + "/" + (timeframe == "分时" ? "1m" : timeframe)] ?? []
            if timeframe == "分时" {
                IntradayChart(bars: chartBars, window: $intradayWindow).id(stockID)
                    .frame(minHeight: 245, maxHeight: .infinity).padding(.horizontal, 4)
            } else {
                let offset = candleWindow.resolvedOffset(in: chartBars.count)
                CandleChart(bars: chartBars, window: $candleWindow, showMA: showMA,
                            showVolume: showVolume, showMACD: showMACD, daily: timeframe == "1d")
                    .id(stockID + "/" + timeframe)
                    .frame(minHeight: 214, maxHeight: .infinity).padding(.horizontal, 4)
                HStack(spacing: 5) {
                    Button("← 较早") {
                        candleWindow.offset = min(max(0, chartBars.count - candleWindow.count), offset + max(candleWindow.count / 3, 1))
                    }.disabled(chartBars.count <= candleWindow.count + offset)
                    Button("较新 →") { candleWindow.offset = max(0, offset - candleWindow.count / 3) }.disabled(offset == 0)
                    Button("最新") { candleWindow.offset = 0 }.disabled(offset == 0)
                    Spacer()
                    Button("缩小") { candleWindow.count = min(200, candleWindow.count + 20) }.disabled(candleWindow.count >= 200)
                    Text("\(candleWindow.count) 根").font(.caption)
                    Button("放大") { candleWindow.count = max(20, candleWindow.count - 20) }.disabled(candleWindow.count <= 20)
                }.padding(.horizontal, 7).frame(height: 23).background(terminalHeader)
            }
        }.background(terminalPaper)
    }

    private var orderBook: some View {
        Panel("五档盘口") {
            depth("卖", rows: Array(quote.points("s").prefix(5).reversed()), color: .green, reverse: true)
            HStack {
                Text(money(last)).font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundColor(movement(change(for: quote)))
                Spacer()
                Text(pct(change(for: quote))).foregroundColor(movement(change(for: quote)))
            }.padding(.vertical, 4)
            Divider()
            depth("买", rows: quote.points("b"), color: .red)
        }
    }

    private func depth(_ title: String, rows: [[Double]], color: Color, reverse: Bool = false) -> some View {
        let depthCap = max(rows.compactMap { $0.count >= 2 ? $0[1] : nil }.max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.prefix(5).enumerated()), id: \.offset) { index, row in
                if row.count >= 2 {
                    Button { price = money(row[0]); orderType = "limit" } label: {
                        HStack {
                            Text("\(title)\(reverse ? rows.count - index : index + 1)").foregroundColor(.secondary)
                            Spacer()
                            Text(money(row[0])).foregroundColor(color).frame(minWidth: 57, alignment: .trailing)
                            Text(Int(row[1]).formatted()).foregroundColor(.secondary).frame(width: 48, alignment: .trailing)
                        }.monospacedDigit().font(.caption).frame(height: 14)
                        .padding(.horizontal, 3)
                        .background(alignment: .trailing) {
                            GeometryReader { g in
                                color.opacity(0.095).frame(width: g.size.width * min(1, row[1] / depthCap))
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        }
                    }.buttonStyle(.plain)
                }
            }
        }.frame(maxWidth: .infinity)
    }

    private var orderEntry: some View {
        Panel("模拟委托") {
            Picker("方向", selection: Binding(get: { side }, set: setOrderSide)) {
                Text("买入").tag("buy")
                Text("卖出").tag("sell")
            }.pickerStyle(.segmented)
            Picker("委托类型", selection: $orderType) {
                Text("限价").tag("limit")
                Text("市价").tag("market")
            }
            if orderType == "limit" {
                HStack {
                    Text("价格")
                    TextField(defaultLimitPrice > 0 ? money(defaultLimitPrice) : "限价（元）", text: $price)
                        .accessibilityLabel("限价（元）").focused($focusField, equals: .price)
                }
                HStack(spacing: 3) {
                    ForEach(["涨停", "跌停", "买一", "卖一"], id: \.self) { selection in
                        Button(selection) { fillPrice(selection) }
                    }
                }
            }
            HStack {
                Text("数量")
                TextField("数量（股）", text: Binding(get: { orderQuantity }, set: {
                    quantity = $0
                    quantityFraction = nil
                })).accessibilityLabel("数量（股）").focused($focusField, equals: .quantity)
            }
            HStack(spacing: 3) {
                ForEach(["1/4", "1/3", "1/2", "全部"], id: \.self) { label in
                    Button(label) {
                        if side == "buy", orderType == "limit", price.trimmingCharacters(in: .whitespaces).isEmpty,
                           defaultLimitPrice > 0 {
                            price = money(defaultLimitPrice)
                        }
                        quantityFraction = ["1/4": 0.25, "1/3": 1.0 / 3, "1/2": 0.5, "全部": 1][label]
                    }
                }
            }
            Text(side == "sell" ? "可卖 \(sellable.formatted()) 股"
                : "可用资金 \(money(availableCash)) · 最多可买 \(maxBuyQuantity.formatted()) 股")
                .font(.caption).foregroundColor(.secondary)
            Button(action: placeOrder) {
                Text(halted ? "停牌中 · 暂停委托" : side == "buy" ? "提交模拟买单" : "提交模拟卖单")
                    .fontWeight(.semibold).foregroundColor(.white)
                    .frame(maxWidth: .infinity).frame(height: 24)
                    .background(halted ? Color.gray : side == "buy" ? .red : .green)
            }.buttonStyle(.plain).disabled(stockID.isEmpty || !game.connected || halted)
        }
    }

    private func placeOrder() {
        guard game.connected, !stockID.isEmpty, !halted else { return }
        guard let qty = Int(orderQuantity.trimmingCharacters(in: .whitespaces)), qty > 0 else {
            game.failure = side == "sell" && sellable == 0 ? "当前可卖 0 股。请查看持仓和 T+1 解锁状态。" : "请输入大于零的委托数量。"
            return
        }
        guard qty % lotSize == 0 || (side == "sell" && qty == sellable) else {
            game.failure = "数量须为 \(lotSize) 股的整数倍，卖出全部可卖持仓时可包含零股。"; return
        }
        if side == "sell" && qty > sellable {
            game.failure = "当前可卖 \(sellable.formatted()) 股。"; return
        }
        var order: Packet = ["stockId": stockID, "side": side, "type": orderType, "qty": qty]
        if orderType == "limit" {
            let p = enteredLimitPrice
            guard p.isFinite, p > 0 else { game.failure = "请输入大于零的价格。"; return }
            order["price"] = p
        }
        if side == "buy" && qty > maxBuyQuantity {
            game.failure = "当前最多可买 \(maxBuyQuantity.formatted()) 股（已计入手续费）。"; return
        }
        if confirmOrder {
            prepare("确认模拟委托", "\(stock.text("name")) · \(side == "buy" ? "买入" : "卖出") \(qty) 股", [("order:place", order)])
        } else { game.send("order:place", order) }
    }

    private func focusOrder(_ selection: String) {
        setOrderSide(selection)
        focusField = orderType == "limit" ? .price : .quantity
    }

    private func setOrderSide(_ selection: String) {
        if side != selection {
            side = selection
            price = ""
            quantity = ""
            quantityFraction = nil
        }
        if selection == "sell" { quantityFraction = 1 }
    }

    private func fillPrice(_ selection: String) {
        let options: [String: Double] = ["涨停": quote.number("limitUp"), "跌停": quote.number("limitDown"),
                       "买一": quote.points("b").first?.first ?? 0, "卖一": quote.points("s").first?.first ?? 0]
        if let p = options[selection], p > 0 { price = money(p) }
    }

    private var tradeTape: some View {
        Panel("分时成交明细") {
            if (game.tape[stockID] ?? []).isEmpty { Text("暂无逐笔成交").foregroundColor(.secondary) }
            PacketRows(items: game.tape[stockID] ?? []) { _, trade in
                HStack {
                    Text(trade.text("time")).foregroundColor(.secondary)
                    Spacer()
                    Text(money(trade.number("p")))
                    Text("\(trade.int("qty")) 股").foregroundColor(.secondary)
                    Text(trade.int("dir") > 0 ? "买" : "卖").foregroundColor(trade.int("dir") > 0 ? .red : .green)
                }.font(.caption.monospacedDigit())
            }
        }
    }

    private func prepare(_ title: String, _ details: String, _ commands: [(String, Packet)]) {
        guard game.connected else { return }
        guard !commands.isEmpty else { game.failure = "当前没有符合条件的记录。"; return }
        guard batchTask == nil else { game.failure = "上一批模拟指令仍在发送。"; return }
        actionTitle = title
        actionDetail = details
        pendingCommands = commands
        confirmAction = true
    }

    private func cancelAll() {
        let orders = game.account.rows("orders").filter { ["open", "partial"].contains($0.text("status")) }
        prepare("全部撤单", "撤销 \(orders.count) 笔未完成的模拟委托。", orders.map { ("order:cancel", ["orderId": $0.text("id")]) })
    }

    private func flatten() {
        let positions = game.account.rows("positions").filter { $0.int("avail") > 0 }
        guard !positions.isEmpty else {
            game.failure = "当前没有可卖的模拟持仓。当天买入的持仓会在下一个虚拟交易日解锁。"
            return
        }
        let shares = positions.reduce(0) { $0 + $1.int("avail") }
        prepare("确认一键清仓", "以市价卖出本局 \(positions.count) 只股票的可卖持仓，共 \(shares.formatted()) 股。实际成交以模拟撮合结果为准。",
                positions.map { ("order:place", ["stockId": $0.text("i"), "side": "sell", "type": "market", "qty": $0.int("avail")]) })
    }

    private func runPending() {
        let commands = pendingCommands
        pendingCommands = []
        sendBatch(commands)
    }

    private func sendBatch(_ commands: [(String, Packet)]) {
        guard batchTask == nil else {
            game.failure = "上一批模拟指令仍在发送。"
            return
        }
        let matchID = game.match.text("id")
        batchTask = Task { @MainActor in
            defer { batchTask = nil }
            for (type, packet) in commands {
                guard !Task.isCancelled, game.connected, game.page == .trade, game.match.text("id") == matchID else { return }
                game.send(type, packet)
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
    }

    private var toolsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("设置与工具").font(.headline); Spacer(); Button("完成") { showTools = false } }
            Panel("模拟交易设置") {
                Toggle("提交委托前二次确认", isOn: $confirmOrder)
                let fee = game.config.object("fee")
                Text("佣金 \(String(format: "%.3f%%", fee.number("commissionRate") * 100)) · 最低 \(money(fee.number("commissionMin"))) 元")
                Text("卖出印花税 \(pct(fee.number("stampTax"))) · 过户费 \(String(format: "%.3f%%", fee.number("transferFee") * 100))")
                Text("按整手委托。当天买入的模拟持仓按 T+1 解冻。").foregroundColor(.secondary)
            }
            Panel("图表显示") {
                Toggle("均线", isOn: $showMA)
                Toggle("成交量", isOn: $showVolume)
                Toggle("MACD", isOn: $showMACD)
            }
            Panel("对局工具") {
                HStack {
                    Button("复制当前行情", action: copyQuote)
                    Button("导出成交 CSV") { exportCSV(rank: false) }
                    Button("导出排行 CSV") { exportCSV(rank: true) }
                }
                Text("已完成 \(game.account.rows("trades").count) 笔模拟成交 · 持仓 \(game.account.rows("positions").count) 只")
                    .foregroundColor(.secondary)
            }
        }.padding(16).frame(width: 500)
    }

    private func copyQuote() {
        let line = "\(stock.text("name")) \(stockID) · \(money(last)) · \(pct(change(for: quote)))"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(line, forType: .string)
        game.status = "已复制模拟行情"
    }

    private func exportCSV(rank: Bool) {
        let rows = rank ? game.ranking : game.account.rows("trades")
        guard !rows.isEmpty else { game.failure = "当前没有可导出的记录。"; return }
        let name = rank ? "本局排行" : "模拟成交"
        let header = rank ? ["名次", "玩家", "资产", "收益率"] : ["代码", "方向", "股数", "价格", "手续费"]
        let lines = rows.enumerated().map { index, row in
            if rank { return [String(index + 1), row.text("nick"), money(row.number("assets")), pct(row.number("returnPct"))] }
            return [row.text("i"), row.text("side"), String(row.int("qty")), money(row.number("price")), money(row.number("fee"))]
        }
        let csv = ([header] + lines).map { fields in
            fields.map { field in
                let safe = field.first.map { "=+-@".contains($0) && Double(field.replacingOccurrences(of: "%", with: "")) == nil } == true
                    ? "'" + field : field
                return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: ",")
        }.joined(separator: "\r\n")
        let save = NSSavePanel()
        save.nameFieldStringValue = "同花损-\(name).csv"
        save.allowedContentTypes = [.commaSeparatedText]
        if save.runModal() == .OK, let url = save.url {
            do { try ("\u{FEFF}" + csv).write(to: url, atomically: true, encoding: .utf8); game.status = "已导出 \(name)" }
            catch { game.failure = error.localizedDescription }
        }
    }


    private var account: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("模拟账户").fontWeight(.semibold)
                Spacer()
                HStack(spacing: 0) {
                    ForEach(AccountTab.allCases, id: \.self) { accountTab($0) }
                }
                .coordinateSpace(name: tabBarSpace)
            }.padding(.horizontal, 8).frame(height: 30).background(terminalHeader)
            Divider()
            if accountWindows.openTabs.count == AccountTab.allCases.count {
                Text("点击标签可切换到对应的独立窗口")
                    .foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                AccountTabContent(game: game, tab: tab, draft: $draft, purchaseSector: $purchaseSector,
                                  submitBatch: sendBatch, select: select)
            }
        }.background(terminalPaper)
    }

    private func accountTab(_ item: AccountTab) -> some View {
        let detached = accountWindows.openTabs.contains(item)
        let selected = tab == item && !detached
        return Button { activate(item) } label: {
            HStack(spacing: 2) {
                Text(item.rawValue)
                if detached { Image(systemName: "arrow.up.right").font(.system(size: 7)) }
            }
            .frame(width: tabWidth, height: tabHeight)
            .background(selected ? terminalPaper : Color.clear)
            .overlay(alignment: .bottom) {
                if selected { Rectangle().fill(Color.accentColor).frame(height: 2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(detached ? "独立窗口" : "")
        .help(detached ? "切换到\(item.rawValue)窗口" : "将\(item.rawValue)标签拖出可打开独立窗口")
        .contextMenu {
            if detached {
                Button("移回主窗口") { accountWindows.close(item); tab = item }
            } else {
                Button("在独立窗口打开") { detach(item) }
            }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 14, coordinateSpace: .named(tabBarSpace)).onEnded { drag in
            let tabBounds = CGRect(x: 0, y: 0, width: tabWidth * CGFloat(AccountTab.allCases.count), height: tabHeight)
            guard !tabBounds.insetBy(dx: -10, dy: -10).contains(drag.location) else { return }
            detach(item, near: NSEvent.mouseLocation)
        })
    }

    private func activate(_ item: AccountTab) {
        if !accountWindows.focus(item) { tab = item }
    }

    private func detach(_ item: AccountTab, near point: NSPoint? = nil) {
        let selection = $tab
        let mainWindow = NSApp.keyWindow
        accountWindows.show(item, game: game, draft: $draft, purchaseSector: $purchaseSector,
                            submitBatch: sendBatch, near: point) { [weak mainWindow] in
            selection.wrappedValue = item
            mainWindow?.makeKeyAndOrderFront(nil)
        }
        if item == tab, let next = AccountTab.allCases.first(where: { !accountWindows.openTabs.contains($0) }) {
            tab = next
        }
    }

    private var advice: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack { Text("模拟盘 AI 诊断").font(.title2); Spacer(); Button("完成") { showAdvice = false } }
                Panel(stock.text("name")) {
                    if game.advice.text("stockId") == stockID {
                        Text(game.advice.text("summary"))
                        Text("模拟评分 \(game.advice.int("score")) / 100 · \(game.advice.text("ratingText"))")
                            .font(.headline)
                        let breakdown = game.advice.object("breakdown")
                        Text("估值 \(breakdown.int("valuation")) · 趋势 \(breakdown.int("trend")) · 动量 \(breakdown.int("momentum")) · 量能 \(breakdown.int("volume")) · 盘口 \(breakdown.int("orderbook")) · 风险 \(breakdown.int("risk"))")
                            .font(.caption).foregroundColor(.secondary)
                        PacketRows(items: game.advice.rows("signals")) { _, signal in
                            Text("\(signal.text("k"))：\(signal.text("v"))").foregroundColor(.secondary)
                        }
                        if let risks = game.advice["risks"] as? [String], !risks.isEmpty {
                            Text(risks.joined(separator: "；")).foregroundColor(.secondary)
                        }
                    } else { ProgressView() }
                }
                if !game.marketAdvice.isEmpty {
                    Panel("大盘观点") { Text(game.marketAdvice.text("summary")) }
                }
            }.padding(22)
        }.frame(width: 560, height: 450)
    }
}

private enum AccountTab: String, CaseIterable {
    case positions = "持仓", orders = "委托", trades = "成交", returns = "收益"
    case sectorBuy = "板块买入", ranking = "排行", news = "资讯", chat = "聊天"

    var isPortfolio: Bool { self == .positions || self == .returns }
}

private func tradingSectors(_ stocks: [Packet]) -> [String] {
    Set(stocks.map { $0.text("sector") }.filter { !$0.isEmpty })
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}

private struct SectorOrder: Identifiable {
    let id: String
    let name: String
    let price: Double
    let quantity: Int
    let cost: Double
    let excludedReason: String?
}

private func sectorOrders(stocks: [Packet], quotes: [String: Packet], sector: String,
                          budget: Double, config: Packet) -> [SectorOrder] {
    guard !sector.isEmpty else { return [] }
    let fees = BuyFees(config: config)
    let members = stocks.filter { $0.text("sector") == sector }.sorted { $0.text("id") < $1.text("id") }
    let pricedMembers = members.map { stock in
        let quote = quotes[stock.text("id")] ?? [:]
        let ask = quote.points("s").first?.first ?? 0
        let upper = quote.number("limitUp")
        let lower = quote.number("limitDown")
        let excluded: String? = quote.flag("halted") ? "停牌" :
            (!ask.isFinite || ask <= 0 || (upper > 0 && ask > upper) || (lower > 0 && ask < lower)) ? "暂无有效卖一" : nil
        return (stock: stock, ask: ask, excluded: excluded)
    }
    let eligible = pricedMembers.filter { $0.excluded == nil }.count
    let allocation = eligible > 0 ? budget / Double(eligible) : 0
    return pricedMembers.map { member in
        let id = member.stock.text("id")
        let lot = max(1, member.stock["lotSize"] as? Int ?? config["lotSize"] as? Int ?? 100)
        let quantity = member.excluded == nil ? affordableOrderQuantity(cash: allocation, price: member.ask,
                                                                        lot: lot, fees: fees) : 0
        let reason = member.excluded ?? (quantity == 0 ? "分配金额不足一手" : nil)
        return SectorOrder(id: id, name: member.stock.text("name", id), price: member.ask,
                           quantity: quantity, cost: quantity > 0 ? fees.cost(price: member.ask, quantity: quantity) : 0,
                           excludedReason: reason)
    }
}

private struct SectorPurchaseView: View {
    @ObservedObject var game: GameSession
    @Binding var sector: String
    let submitBatch: ([(String, Packet)]) -> Void
    @State private var budget = ""
    @State private var preview: [SectorOrder] = []
    @State private var previewMatch = ""
    @State private var confirming = false
    @State private var issue = ""

    private var cash: Double { game.account["available"] as? Double ?? game.account.number("cash") }
    private var enteredBudget: Double { Double(budget.trimmingCharacters(in: .whitespaces)) ?? 0 }
    private var meetsBudget: Bool { enteredBudget.isFinite && enteredBudget > 0 && enteredBudget <= cash + 1e-9 }
    private var canTrade: Bool { game.connected && game.page == .trade && game.marketStatus.isEmpty }
    private var plans: [SectorOrder] { preview.filter { $0.quantity > 0 } }
    private var total: Double { orderCents(plans.reduce(0) { $0 + $1.cost }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                Picker("板块", selection: $sector) {
                    Text("选择板块").tag("")
                    ForEach(tradingSectors(game.stocks), id: \.self) { Text($0) }
                }.frame(width: 172)
                TextField("模拟预算（元）", text: $budget).textFieldStyle(.roundedBorder).frame(width: 115)
                    .accessibilityLabel("模拟预算（元）")
                Button("全部预算") { budget = money(cash) }.disabled(cash <= 0)
                Button("预览委托") { makePreview() }.disabled(!meetsBudget || sector.isEmpty || !canTrade)
                Button("确认买入") { confirming = true }.disabled(plans.isEmpty || !canTrade)
                Spacer(minLength: 0)
            }
            Text("可用虚拟资金 \(money(cash)) 元 · 可交易成分股等额分配，按卖一价计算整手与费用。")
                .font(.caption).foregroundColor(.secondary).lineLimit(2)
            if !issue.isEmpty { Text(issue).font(.caption).foregroundColor(.orange) }
            if !preview.isEmpty {
                Text("\(plans.count)/\(preview.count) 只可提交 · 预计冻结 \(money(total)) 元 · 未分配 \(money(max(0, enteredBudget - total))) 元")
                    .font(.caption.monospacedDigit())
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(preview) { row in
                            HStack(spacing: 12) {
                                Text(row.name + "  " + row.id).frame(maxWidth: .infinity, alignment: .leading)
                                if let reason = row.excludedReason {
                                    Text(reason).foregroundColor(.secondary)
                                } else {
                                    Text("\(money(row.price)) 元 × \(row.quantity.formatted()) 股")
                                    Text("\(money(row.cost)) 元").frame(width: 95, alignment: .trailing)
                                }
                            }.monospacedDigit().padding(.vertical, 3)
                            Divider()
                        }
                    }
                }
            } else { Spacer(minLength: 0) }
        }
        .padding(8)
        .onChange(of: sector) { _ in invalidatePreview() }
        .onChange(of: budget) { _ in invalidatePreview() }
        .onChange(of: game.match.text("id")) { _ in invalidatePreview() }
        .alert("确认买入 \(sector) 板块", isPresented: $confirming) {
            Button("提交模拟委托", action: submit)
            Button("取消", role: .cancel) {}
        } message: {
            Text("提交 \(plans.count) 笔限价买单，预计冻结 \(money(total)) 元。各股票独立撮合，可能部分成交或挂单。")
        }
    }

    private func makePreview() {
        guard meetsBudget, canTrade else { return }
        previewMatch = game.match.text("id")
        preview = sectorOrders(stocks: game.stocks, quotes: game.quotes, sector: sector, budget: enteredBudget, config: game.config)
        issue = plans.isEmpty ? "当前预算或行情无法生成可提交的委托。" : ""
    }

    private func invalidatePreview() {
        preview = []
        issue = ""
        confirming = false
    }

    private func submit() {
        let orders = plans
        guard canTrade, !orders.isEmpty, previewMatch == game.match.text("id"), meetsBudget,
              total <= cash + 1e-9 else {
            invalidatePreview()
            issue = "资金或对局状态已变化，请重新预览。"
            return
        }
        let quotes = game.quotes
        guard orders.allSatisfy({ order in
            guard let quote = quotes[order.id], !quote.flag("halted") else { return false }
            let upper = quote.number("limitUp")
            let lower = quote.number("limitDown")
            return (upper <= 0 || order.price <= upper) && (lower <= 0 || order.price >= lower)
        }) else {
            invalidatePreview()
            issue = "成分股状态或涨跌停价格已变化，请重新预览。"
            return
        }
        submitBatch(orders.map { ("order:place", ["stockId": $0.id, "side": "buy", "type": "limit",
                                                "price": $0.price, "qty": $0.quantity]) })
        invalidatePreview()
    }
}

private struct AccountTabContent: View {
    @ObservedObject var game: GameSession
    let tab: AccountTab
    @Binding var draft: String
    @Binding var purchaseSector: String
    let submitBatch: ([(String, Packet)]) -> Void
    var select: ((String) -> Void)?

    var body: some View {
        switch tab {
        case .positions, .returns:
            PortfolioView(snapshot: game.account, showsPositions: tab == .positions, select: select)
        case .chat:
            ChatView(game: game, draft: $draft)
        case .sectorBuy:
            SectorPurchaseView(game: game, sector: $purchaseSector, submitBatch: submitBatch)
        default:
            ScrollView {
                activityRows.padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var activityRows: some View {
        switch tab {
        case .orders:
            dataRows(game.account.rows("orders")) { row in
                Text("\(row.text("i")) · \(row.text("side") == "buy" ? "买入" : "卖出") \(row.int("qty")) 股")
                Spacer()
                let state = row.text("status")
                Text(["open": "挂单中", "partial": "部分成交", "filled": "已成交", "canceled": "已撤单", "rejected": "已拒绝"][state] ?? state)
                if ["open", "partial"].contains(state) {
                    Button("撤单") { game.send("order:cancel", ["orderId": row.text("id")]) }.disabled(!game.connected)
                }
            }
        case .trades:
            dataRows(game.account.rows("trades")) { row in
                Text("\(row.text("name", row.text("i"))) · \(row.int("qty")) 股 @ \(money(row.number("price")))")
                Spacer()
                Text("费用 \(money(row.number("fee")))")
            }
        case .ranking:
            dataRows(game.ranking) { row in
                Text(row.text("nick"))
                Spacer()
                Text(money(row.number("assets")))
                Text(pct(row.number("returnPct"))).foregroundColor(movement(row.number("returnPct")))
            }
        case .news:
            dataRows(game.news) { row in
                DisclosureGroup(row.text("title")) { Text(row.text("body")).foregroundColor(.secondary) }
            }
        default: EmptyView()
        }
    }

    private func dataRows<Content: View>(_ rows: [Packet], @ViewBuilder content: @escaping (Packet) -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty { Text("暂无数据").foregroundColor(.secondary).padding(6) }
            PacketRows(items: rows) { index, row in
                HStack { content(row) }.padding(.horizontal, 4).padding(.vertical, 3)
                    .frame(minHeight: 21).background(index.isMultiple(of: 2) ? Color.clear : terminalStripe)
                Divider()
            }
        }
    }
}

private struct PortfolioView: View {
    let snapshot: Packet
    let showsPositions: Bool
    var select: ((String) -> Void)?

    private func amount(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)))
    }

    private func signed(_ value: Double) -> String {
        (value > 0 ? "+" : "") + amount(value)
    }

    var body: some View {
        VStack(spacing: 0) {
            let pnl = snapshot.number("pnl")
            HStack(spacing: 0) {
                metric("总资产（元）", amount(snapshot.number("totalAssets")))
                metric("本局盈亏（元）", signed(pnl), color: movement(pnl))
                metric("本局收益率", pct(snapshot.number("pnlPct")), color: movement(pnl))
                metric("持仓市值（元）", amount(snapshot.number("marketValue")))
                metric("可用资金（元）", amount(snapshot.number("available")))
            }
            .padding(.vertical, 6)
            .background(terminalStripe)
            Divider()
            if showsPositions {
                positions
            } else {
                ScrollView {
                    HStack(spacing: 0) {
                        metric("对局初始资金（元）", amount(snapshot.number("totalAssets") - pnl))
                        metric("冻结资金（元）", amount(snapshot.number("frozen")))
                        metric("持仓浮动盈亏（元）", signed(unrealized), color: movement(unrealized))
                    }.padding(.vertical, 8)
                }
            }
        }
        .background(terminalPaper)
        .font(.system(size: 12))
    }

    private var unrealized: Double {
        snapshot.rows("positions").reduce(0) { $0 + $1.number("pnl") }
    }

    private func metric(_ title: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10)).foregroundColor(.secondary)
            Text(snapshot.isEmpty ? "—" : value)
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .foregroundColor(color)
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
    }

    private var positions: some View {
        VStack(spacing: 0) {
            columns(["证券", "持仓", "可卖", "成本价", "现价", "市值", "浮动盈亏", "盈亏比例"])
                .font(.system(size: 10, weight: .medium)).foregroundColor(.secondary)
                .background(terminalHeader)
            Divider()
            ScrollView {
                let rows = snapshot.rows("positions")
                if rows.isEmpty {
                    Text(snapshot.isEmpty ? "等待账户数据" : "当前没有模拟持仓")
                        .foregroundColor(.secondary).frame(maxWidth: .infinity).padding(.vertical, 9)
                }
                LazyVStack(spacing: 0) {
                    PacketRows(items: rows) { index, row in
                        if let select {
                            Button { select(row.text("i")) } label: { position(row) }
                                .buttonStyle(.plain)
                        } else {
                            position(row)
                        }
                        Divider()
                    }
                }
            }
        }
    }

    private func position(_ row: Packet) -> some View {
        let pnl = row.number("pnl")
        let name = row.text("name", row.text("i"))
        return columns([
            "\(name)  \(row.text("i"))", row.int("qty").formatted(), row.int("avail").formatted(),
            amount(row.number("avgCost")), amount(row.number("price")), amount(row.number("mv")),
            signed(pnl), pct(row.number("pnlPct"))
        ], pnlColor: movement(pnl))
    }

    private func columns(_ texts: [String], pnlColor: Color = .primary) -> some View {
        HStack(spacing: 8) {
            Text(texts[0]).lineLimit(1).help(texts[0]).monospacedDigit()
                .frame(width: 144, alignment: .leading)
            ForEach(texts.indices.dropFirst(), id: \.self) { index in
                Text(texts[index]).lineLimit(1).help(texts[index])
                    .monospacedDigit()
                    .foregroundColor(index >= 6 ? pnlColor : nil)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            }
        }.padding(.horizontal, 10).frame(minHeight: 23).contentShape(Rectangle())
    }
}

@MainActor
private final class AccountWindows: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var openTabs: Set<AccountTab> = []
    private var windows: [AccountTab: NSWindow] = [:]
    private var onReturn: [AccountTab: () -> Void] = [:]

    func focus(_ tab: AccountTab) -> Bool {
        guard let window = windows[tab] else { return false }
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func show(_ tab: AccountTab, game: GameSession, draft: Binding<String>, purchaseSector: Binding<String>,
              submitBatch: @escaping ([(String, Packet)]) -> Void, near point: NSPoint?, returnTab: @escaping () -> Void) {
        if focus(tab) { return }
        let size = NSSize(width: tab.isPortfolio ? 840 : tab == .sectorBuy ? 660 : 480, height: 330)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "同花损 · " + tab.rawValue
        window.tabbingMode = .disallowed
        let minimum = NSSize(width: tab.isPortfolio ? 700 : tab == .sectorBuy ? 530 : tab == .chat ? 360 : 280,
                             height: tab == .chat || tab == .sectorBuy ? 240 : 180)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .fullScreenAuxiliary
        window.delegate = self
        let host = NSHostingController(rootView: AccountTabWindowContent(
            game: game, tab: tab, draft: draft, purchaseSector: purchaseSector, submitBatch: submitBatch,
            reattach: { [weak self] in self?.close(tab) }
        ))
        if #available(macOS 13.0, *) { host.sizingOptions = [] }
        window.contentViewController = host
        window.contentMinSize = minimum
        window.setContentSize(size)
        if let point, let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            let bounds = screen.visibleFrame
            let x = max(bounds.minX, min(point.x - 24, bounds.maxX - window.frame.width))
            let y = max(bounds.minY + window.frame.height, min(point.y + 16, bounds.maxY))
            window.setFrameTopLeftPoint(NSPoint(x: x, y: y))
        } else {
            window.center()
        }
        windows[tab] = window
        onReturn[tab] = returnTab
        openTabs.insert(tab)
        window.makeKeyAndOrderFront(nil)
    }

    func close(_ tab: AccountTab) { windows[tab]?.close() }

    func closeAll() {
        onReturn.removeAll()
        for window in Array(windows.values) { window.close() }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let tab = windows.first(where: { $0.value === window })?.key else { return }
        windows.removeValue(forKey: tab)
        openTabs.remove(tab)
        onReturn.removeValue(forKey: tab)?()
    }
}

private struct AccountTabWindowContent: View {
    @ObservedObject var game: GameSession
    let tab: AccountTab
    @Binding var draft: String
    @Binding var purchaseSector: String
    let submitBatch: ([(String, Packet)]) -> Void
    let reattach: () -> Void
    @AppStorage("terminalDark") private var terminalDark = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(tab.rawValue).fontWeight(.semibold)
                Spacer()
                Button("移回主窗口", action: reattach)
            }.padding(8).background(terminalHeader)
            Divider()
            AccountTabContent(game: game, tab: tab, draft: $draft, purchaseSector: $purchaseSector, submitBatch: submitBatch)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(terminalPaper)
        .font(.system(size: 12))
        .preferredColorScheme(terminalDark ? .dark : .light)
    }
}

struct ChartWindow {
    var count: Int
    var offset = 0

    func resolvedOffset(in total: Int) -> Int {
        min(offset, max(0, total - count))
    }

    func visibleBars(in bars: [[Double]]) -> [[Double]] {
        Array(bars.dropLast(resolvedOffset(in: bars.count)).suffix(count))
    }

    func magnified(by scale: Double, anchor: Double, total: Int, limits: ClosedRange<Int>) -> ChartWindow {
        guard scale.isFinite, scale > 0, total > 1 else { return self }
        let upper = min(limits.upperBound, total)
        let lower = min(limits.lowerBound, upper)
        let visible = min(count, total)
        let newCount = Int(min(Double(upper), max(Double(lower), (Double(visible) / scale).rounded())))
        guard visible != newCount else { return self }
        let newOffset = resolvedOffset(in: total) + Int((Double(visible - newCount) * (1 - anchor)).rounded())
        return ChartWindow(count: newCount, offset: min(total - newCount, max(0, newOffset)))
    }
}

private struct ChartCursorTracking: NSViewRepresentable {
    var update: (CGPoint?) -> Void
    var zoom: (Double, CGPoint, NSEvent.Phase) -> Void
    var pan: (CGFloat, NSEvent.Phase) -> Void

    func makeNSView(context: Context) -> TrackingView { TrackingView() }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.update = update
        view.zoom = zoom
        view.pan = pan
    }

    final class TrackingView: NSView {
        var update: ((CGPoint?) -> Void)?
        var zoom: ((Double, CGPoint, NSEvent.Phase) -> Void)?
        var pan: ((CGFloat, NSEvent.Phase) -> Void)?
        private var tracking: NSTrackingArea?
        private var dragStart: CGFloat?
        override var isFlipped: Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking = tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(
                rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow],
                owner: self, userInfo: nil
            )
            addTrackingArea(area)
            tracking = area
        }

        private func track(_ event: NSEvent) {
            update?(convert(event.locationInWindow, from: nil))
        }

        override func mouseEntered(with event: NSEvent) { track(event) }
        override func mouseMoved(with event: NSEvent) { track(event) }
        override func mouseDown(with event: NSEvent) {
            dragStart = event.locationInWindow.x
            pan?(0, .began)
            track(event)
        }
        override func mouseDragged(with event: NSEvent) {
            if let start = dragStart {
                let location = event.locationInWindow.x
                pan?(location - start, .changed)
                dragStart = location
            }
            track(event)
        }
        override func mouseUp(with event: NSEvent) {
            dragStart = nil
            pan?(0, .ended)
        }
        override func mouseExited(with event: NSEvent) { update?(nil) }
        override func scrollWheel(with event: NSEvent) {
            if event.hasPreciseScrollingDeltas,
               abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) {
                pan?(event.scrollingDeltaX, event.momentumPhase.isEmpty ? event.phase : event.momentumPhase)
            } else {
                super.scrollWheel(with: event)
            }
        }
        override func magnify(with event: NSEvent) {
            zoom?(Double(event.magnification), convert(event.locationInWindow, from: nil), event.phase)
        }
    }
}

private struct ChartCrosshair: View {
    let bars: [[Double]]
    let available: Int
    let intraday: Bool
    let daily: Bool
    @Binding var window: ChartWindow
    @State private var cursor: CGPoint?
    @State private var gestureStart: ChartWindow?
    @State private var gestureScale = 1.0
    @State private var gestureAnchor = 1.0
    @State private var pendingPan: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let bottom = geometry.size.height - (intraday ? 25 : 20)
            let left: CGFloat = intraday ? 6 : 0
            let right = max(left + 1, width - (intraday ? 44 : 53))
            if let point = cursor, !bars.isEmpty,
               (0...right).contains(point.x), (6...max(6, bottom)).contains(point.y) {
                let fraction = max(0, (point.x - left) / (right - left))
                let span = intraday ? bars.count - 1 : bars.count
                let offset = fraction * CGFloat(span)
                let index = min(bars.count - 1, Int(intraday ? offset.rounded() : offset))
                let step = (right - left) / CGFloat(max(1, span))
                let x = left + (CGFloat(index) + (intraday ? 0 : 0.5)) * step
                Canvas { context, _ in
                    var lines = Path()
                    lines.move(to: CGPoint(x: x, y: 6))
                    lines.addLine(to: CGPoint(x: x, y: bottom))
                    lines.move(to: CGPoint(x: left, y: point.y))
                    lines.addLine(to: CGPoint(x: right, y: point.y))
                    context.stroke(lines, with: .color(.secondary), style: StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
                }.accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    let bar = bars[index]
                    let timestamp = Date(timeIntervalSince1970: bar[0] / 1000)
                    Text(timestamp.formatted(date: intraday ? .omitted : .numeric, time: daily ? .omitted : .shortened))
                        .fontWeight(.semibold)
                    if intraday {
                        Text("价格 \(money(bar[4]))")
                    } else {
                        Text("开 \(money(bar[1]))  高 \(money(bar[2]))")
                        Text("低 \(money(bar[3]))  收 \(money(bar[4]))")
                    }
                    Text("成交量 \(bar[5].formatted(.number.precision(.fractionLength(0)))) 股")
                }
                .font(.system(size: 10, design: .monospaced))
                .padding(6).background(terminalPaper)
                .overlay(Rectangle().strokeBorder(terminalLine))
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: point.x > (left + right) / 2 ? .topLeading : .topTrailing)
                .allowsHitTesting(false)
            }
            ChartCursorTracking { cursor = $0 } zoom: { delta, point, phase in
                if phase == .cancelled {
                    if let start = gestureStart { window = start }
                    gestureStart = nil
                    return
                }
                guard available > 1 else { return }
                if gestureStart == nil || phase == .began {
                    gestureStart = window
                    gestureScale = 1
                    gestureAnchor = min(1, max(0, (point.x - left) / (right - left)))
                }
                guard let start = gestureStart else { return }
                gestureScale *= max(0.1, 1 + delta)
                window = start.magnified(by: gestureScale, anchor: gestureAnchor, total: available,
                                         limits: intraday ? 5...120 : 20...200)
                if phase == .ended { gestureStart = nil }
            } pan: { delta, phase in
                if phase == .began || phase == .cancelled { pendingPan = 0 }
                let maxOffset = max(0, available - window.count)
                guard maxOffset > 0, phase != .cancelled else { return }
                let offset = window.resolvedOffset(in: available)
                let spacing = (right - left) / CGFloat(max(1, bars.count - (intraday ? 1 : 0)))
                pendingPan = min(CGFloat(maxOffset - offset), max(-CGFloat(offset), pendingPan + delta / spacing))
                let steps = Int(pendingPan)
                if steps != 0 {
                    window.offset = offset + steps
                    pendingPan -= CGFloat(steps)
                }
            }.accessibilityHidden(true)
        }
    }
}

struct IntradayChart: View {
    let bars: [[Double]]
    @Binding var window: ChartWindow

    var body: some View {
        let valid = bars.filter { $0.count >= 6 }
        let start = valid.indices.dropFirst().last { valid[$0][0] - valid[$0 - 1][0] > 3_600_000 } ?? 0
        let currentSession = Array(valid.dropFirst(start).suffix(120))
        let session = window.visibleBars(in: currentSession)
        return Canvas { context, size in
            guard !session.isEmpty else {
                context.draw(Text("等待分时数据").foregroundColor(.secondary), at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let values = session.map { $0[4] }
            let low = values.min() ?? 0
            let span = max((values.max() ?? 0) - low, 0.01)
            var path = Path()
            for (index, value) in values.enumerated() {
                let pos = CGPoint(x: 6 + (size.width - 50) * Double(index) / Double(max(1, values.count - 1)),
                                  y: 10 + (size.height - 35) * (1 - (value - low) / span))
                if index == 0 { path.move(to: pos) } else { path.addLine(to: pos) }
            }
            context.stroke(path, with: .color(.accentColor), lineWidth: 1.5)
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            for tick in 0...4 {
                let center = 8 + (size.width - 50) * Double(tick) / 4
                let y = 10 + (size.height - 35) * Double(tick) / 4
                var grid = Path()
                grid.move(to: CGPoint(x: 6, y: y))
                grid.addLine(to: CGPoint(x: size.width - 40, y: y))
                context.stroke(grid, with: .color(terminalLine.opacity(0.55)), style: StrokeStyle(lineWidth: 0.5, dash: [3, 2]))
                context.draw(Text(money(low + span * (1 - Double(tick) / 4))).font(.system(size: 9)).foregroundColor(.secondary),
                             at: CGPoint(x: size.width - 38, y: y), anchor: .leading)
                let i = (session.count - 1) * tick / 4
                context.draw(Text(formatter.string(from: Date(timeIntervalSince1970: session[i][0] / 1000))).font(.system(size: 9)),
                             at: CGPoint(x: max(18, center), y: size.height - 12))
            }
        }
        .accessibilityLabel("模拟行情分时图")
        .overlay {
            ChartCrosshair(bars: session, available: currentSession.count, intraday: true, daily: false, window: $window)
        }
    }
}


struct CandleChart: View {
    let bars: [[Double]]
    @Binding var window: ChartWindow
    let showMA: Bool
    let showVolume: Bool
    let showMACD: Bool
    let daily: Bool
    var body: some View {
        if bars.isEmpty {
            Text("等待行情数据").frame(maxWidth: .infinity, maxHeight: .infinity).foregroundColor(.secondary)
        } else {
            let allBars = bars.filter { $0.count >= 6 }
            let valid = window.visibleBars(in: allBars)
            Canvas { context, size in
                let low = valid.map { $0[3] }.min() ?? 0
                let high = valid.map { $0[2] }.max() ?? 1
                let span = max(high - low, 0.01)
                let right = max(1, size.width - 53)
                let subplot = size.height * 0.18
                let priceHeight = max(30, size.height - 28 - (showVolume ? subplot : 0) - (showMACD ? subplot : 0))
                let volumeTop = priceHeight + 10
                let volumeBottom = volumeTop + (showVolume ? subplot : 0)
                let indicatorTop = volumeBottom
                let indicatorBottom = size.height - 20
                let peakVolume = max(1, valid.map { $0[5] }.max() ?? 1)
                let step = right / CGFloat(max(1, valid.count))
                let y: (Double) -> CGFloat = { 6 + (1 - ($0 - low) / span) * priceHeight }
                let x: (Int) -> CGFloat = { (CGFloat($0) + 0.5) * step }

                func line(_ from: CGPoint, _ to: CGPoint, color: Color, width: CGFloat = 1) {
                    var path = Path()
                    path.move(to: from)
                    path.addLine(to: to)
                    context.stroke(path, with: .color(color), lineWidth: width)
                }
                for tick in 0...5 {
                    let value = low + span * Double(tick) / 5
                    let position = y(value)
                    line(CGPoint(x: 0, y: position), CGPoint(x: right, y: position), color: terminalLine.opacity(0.7), width: 0.5)
                    context.draw(Text(money(value)).font(.system(size: 9, design: .monospaced)).foregroundColor(.secondary),
                                 at: CGPoint(x: right + 4, y: position), anchor: .leading)
                }
                for tick in 0...6 {
                    let position = right * CGFloat(tick) / 6
                    line(CGPoint(x: position, y: 6), CGPoint(x: position, y: indicatorBottom), color: terminalLine.opacity(0.5), width: 0.5)
                }
                if showVolume {
                    line(CGPoint(x: 0, y: volumeTop), CGPoint(x: right, y: volumeTop), color: terminalLine)
                }
                for (index, bar) in valid.enumerated() {
                    let position = x(index)
                    let color = bar[4] >= bar[1] ? Color.red : .green
                    let width = max(1, step * 0.62)
                    line(CGPoint(x: position, y: y(bar[2])), CGPoint(x: position, y: y(bar[3])), color: color)
                    let top = min(y(bar[1]), y(bar[4]))
                    let height = max(1, abs(y(bar[1]) - y(bar[4])))
                    context.fill(Path(CGRect(x: position - width / 2, y: top, width: width, height: height)), with: .color(color))
                    if showVolume {
                        let volumeHeight = max(0, volumeBottom - volumeTop - 3) * bar[5] / peakVolume
                        context.fill(Path(CGRect(x: position - width / 2, y: volumeBottom - volumeHeight,
                                                 width: width, height: volumeHeight)), with: .color(color.opacity(0.75)))
                    }
                }
                for (period, color) in [(5, Color.orange), (10, .blue), (20, .purple)] where showMA && valid.count >= period {
                    var series = Path()
                    var sum = valid.prefix(period).reduce(0) { $0 + $1[4] }
                    for i in (period - 1)..<valid.count {
                        if i >= period { sum += valid[i][4] - valid[i - period][4] }
                        let point = CGPoint(x: x(i), y: y(sum / Double(period)))
                        if i == period - 1 { series.move(to: point) } else { series.addLine(to: point) }
                    }
                    context.stroke(series, with: .color(color), lineWidth: 0.8)
                }
                if showVolume {
                    context.draw(Text("成交量").font(.system(size: 9)).foregroundColor(.secondary),
                                 at: CGPoint(x: right + 4, y: volumeTop + 9), anchor: .leading)
                }
                if showMACD && !valid.isEmpty {
                    var fast = valid[0][4], slow = fast, signal = 0.0
                    let values = valid.map { bar -> (diff: Double, signal: Double, histogram: Double) in
                        fast += (bar[4] - fast) * 2 / 13
                        slow += (bar[4] - slow) * 2 / 27
                        let diff = fast - slow
                        signal += (diff - signal) * 2 / 10
                        return (diff, signal, 2 * (diff - signal))
                    }
                    let extent = max(0.01, values.reduce(0) { max($0, abs($1.diff), abs($1.signal), abs($1.histogram)) })
                    let middle = (indicatorTop + indicatorBottom) / 2
                    let scale = max(1, (indicatorBottom - indicatorTop) / 2 - 3) / extent
                    line(CGPoint(x: 0, y: middle), CGPoint(x: right, y: middle), color: terminalLine)
                    var diffLine = Path(), signalLine = Path()
                    for (i, value) in values.enumerated() {
                        let dx = x(i)
                        let first = CGPoint(x: dx, y: middle - value.diff * scale)
                        let second = CGPoint(x: dx, y: middle - value.signal * scale)
                        if i == 0 { diffLine.move(to: first); signalLine.move(to: second) }
                        else { diffLine.addLine(to: first); signalLine.addLine(to: second) }
                        line(CGPoint(x: dx, y: middle), CGPoint(x: dx, y: middle - value.histogram * scale),
                             color: value.histogram >= 0 ? .red : .green, width: max(1, step * 0.5))
                    }
                    context.stroke(diffLine, with: .color(.blue), lineWidth: 0.8)
                    context.stroke(signalLine, with: .color(.orange), lineWidth: 0.8)
                    context.draw(Text("MACD").font(.system(size: 9)).foregroundColor(.secondary),
                                 at: CGPoint(x: right + 4, y: indicatorTop + 8), anchor: .leading)
                }
                if let first = valid.first, let last = valid.last {
                    let formatter = DateFormatter()
                    formatter.dateFormat = last[0] - first[0] >= 86_400_000 ? "MM-dd" : "HH:mm"
                    for tick in 0...4 {
                        let index = (valid.count - 1) * tick / 4
                        let timestamp = Date(timeIntervalSince1970: valid[index][0] / 1000)
                        let position = max(22, min(right - 22, x(index)))
                        context.draw(Text(formatter.string(from: timestamp)).font(.system(size: 9, design: .monospaced)).foregroundColor(.secondary),
                                     at: CGPoint(x: position, y: size.height - 10))
                    }
                }
            }
            .accessibilityLabel("模拟行情 K 线")
            .overlay {
                ChartCrosshair(bars: valid, available: allBars.count, intraday: false, daily: daily, window: $window)
            }
        }
    }
}

struct ResultView: View {
    @ObservedObject var game: GameSession
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("本局结算").font(.title2.weight(.semibold))
                let seconds = max(0, game.result.int("elapsedMs") / 1000)
                let reason = ["admin_end": "管理员结束了对局", "forfeit": "弃赛结算"][game.result.text("reason")] ?? "对局已结束"
                Text("\(reason) · 实际用时 \(seconds / 60) 分 \(seconds % 60) 秒").foregroundColor(.secondary)
                if !game.teams.isEmpty {
                    Panel("团战成绩") {
                        Text("红队 \(pct(game.teams.object("red").number("returnPct")))    蓝队 \(pct(game.teams.object("blue").number("returnPct")))")
                    }
                }
                Panel("资产曲线") { equity.frame(height: 166) }
                Panel("最终排名") {
                    PacketRows(items: game.result.rows("rank")) { index, row in
                        HStack {
                            Circle().fill(chartColors[index % chartColors.count]).frame(width: 7, height: 7)
                            Text("\(index + 1). \(row.text("nick"))").fontWeight(row.text("id") == game.playerID ? .bold : .regular)
                            if row.flag("forfeited") { Text("弃赛").foregroundColor(.secondary) }
                            Spacer()
                            Text(money(row.number("assets"))).monospacedDigit()
                            Text(pct(row.number("returnPct"))).monospacedDigit().foregroundColor(movement(row.number("returnPct")))
                            if !row.flag("isBot") { Text("ELO \(String(format: "%+d", row.int("eloDelta")))").foregroundColor(.secondary) }
                        }.padding(.vertical, 3)
                    }
                }
                HStack {
                    Button("返回大厅") { game.send("room:leave") }
                    Button("再来一局") {
                        game.send("room:quick", [
                            "mode": game.match.text("mode", "ffa"), "startCash": game.match.int("startCash"), "fillBots": true,
                        ])
                    }.buttonStyle(.borderedProminent)
                }.disabled(!game.connected)
            }.padding(24)
        }
    }

    private var equity: some View {
        let series = game.result.rows("rank").map { row in row.points("equity").filter { $0.count >= 2 } }
        let points = series.flatMap { $0 }
        let end = max(points.map { $0[0] }.max() ?? 1, 1)
        let low = points.map { $0[1] }.min() ?? 0
        let span = max((points.map { $0[1] }.max() ?? 1) - low, 1)
        return Canvas { context, size in
            for (index, values) in series.enumerated() where !values.isEmpty {
                var path = Path()
                for (i, point) in values.enumerated() {
                    let x = point[0] / end * size.width
                    let y = (1 - (point[1] - low) / span) * (size.height - 12) + 6
                    if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                    else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                context.stroke(path, with: .color(chartColors[index % chartColors.count]), lineWidth: 2)
            }
        }.accessibilityLabel("资产变化曲线")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let game = GameSession()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 750),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "同花损"
        window.titleVisibility = .hidden
        window.delegate = self
        window.contentMinSize = NSSize(width: 960, height: 650)
        let host = NSHostingController(rootView: GameView(game: game))
        if #available(macOS 13.0, *) { host.sizingOptions = [] }
        window.contentViewController = host
        if !window.setFrameUsingName("TongHuaSunNativeWindow") { window.center() }
        let restored = window.contentLayoutRect.size
        window.setContentSize(NSSize(width: max(960, restored.width), height: max(650, restored.height)))
        window.setFrameAutosaveName("TongHuaSunNativeWindow")
        self.window = window
        installMenu()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { game.shutdown() }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    private func installMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于同花损", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出同花损", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowsItem = NSMenuItem()
        let windows = NSMenu(title: "窗口")
        windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "全屏", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "")
        windowsItem.submenu = windows
        main.addItem(windowsItem)
        NSApp.windowsMenu = windows
        NSApp.mainMenu = main
    }

}

@main
struct DesktopApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}
