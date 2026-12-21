import SwiftUI
import Network
import Bridge

/// 局域网桥：纯简体中文、大按钮、日志可读。
/// 双路切换：大阪跳板（保底）/ NAS直连（IPv6 通时快），默认大阪。
struct ContentView: View {
    @AppStorage("tvIP") private var tvIP: String = ""
    @AppStorage("tvPort") private var tvPortText: String = "5555"
    @AppStorage("route") private var routeRaw: String = "osaka" // osaka | nas

    @State private var running = false
    @State private var statusText = "未启动"
    @State private var logLines: [String] = []
    @State private var logTimer: Timer?

    private let config = BridgeConfig.load()

    private var route: RouteConfig? {
        guard let config else { return nil }
        return routeRaw == "nas" ? config.nas : config.osaka
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("设备")) {
                    HStack {
                        Text("设备 IP")
                        TextField("例如 192.168.1.50", text: $tvIP)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .disabled(running)
                    }
                    HStack {
                        Text("端口")
                        TextField("5555", text: $tvPortText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .disabled(running)
                    }
                    Text("电视、盒子、手机等局域网设备都行，和手机连同一 WiFi 或手机热点，填设备设置里看到的 IP。设备要先打开 ADB 调试。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Section(header: Text("线路")) {
                    Picker("线路", selection: $routeRaw) {
                        Text("大阪跳板").tag("osaka")
                        Text("NAS直连").tag("nas")
                    }
                    .pickerStyle(.segmented)
                    .disabled(running)
                    Text(routeRaw == "nas"
                         ? "走家里 NAS 的 IPv6 直连，通的时候快；连不上就切大阪跳板。"
                         : "经大阪服务器中转，慢一点但稳，保底用这条。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Section {
                    Button(action: running ? stop : start) {
                        Text(running ? "停止转发" : "开始转发")
                            .font(.title2.bold())
                            .frame(maxWidth: .infinity, minHeight: 56)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(running ? .red : .green)

                    HStack {
                        Circle()
                            .fill(running ? Color.green : Color.gray)
                            .frame(width: 12, height: 12)
                        Text(statusText)
                    }
                    if running {
                        Text("转发中：手机别锁屏、App 别切后台，锁屏转发会断。")
                            .font(.footnote)
                            .foregroundColor(.orange)
                    }
                }

                Section(header: Text("日志")) {
                    if logLines.isEmpty {
                        Text("暂无日志").foregroundColor(.secondary)
                    } else {
                        ForEach(Array(logLines.suffix(60).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle("局域网桥")
            .onAppear(perform: onAppear)
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - 动作

    private func onAppear() {
        appendLog("版本：\(BridgeVersion())")
        if config == nil {
            appendLog("⚠️ 配置文件缺失，找蛋蛋重新发包")
            statusText = "配置缺失"
        } else if config!.isPlaceholder {
            appendLog("⚠️ 服务器配置还没注入，这个包还不能连，找蛋蛋注入后再装")
            statusText = "配置未注入"
        }
        running = BridgeIsRunning()
    }

    private func start() {
        let ip = tvIP.trimmingCharacters(in: .whitespaces)
        guard !ip.isEmpty else {
            appendLog("⚠️ 先填设备 IP")
            return
        }
        guard let port = Int(tvPortText), (1...65535).contains(port) else {
            appendLog("⚠️ 端口不合法，默认 5555")
            return
        }
        guard let route else {
            appendLog("⚠️ 配置缺失，无法启动")
            return
        }
        if config?.isPlaceholder == true {
            appendLog("⚠️ 配置未注入，启动了也连不上，已拦下")
            return
        }

        appendLog("线路：\(route.name)，目标设备 \(ip):\(port)")
        probe(host: ip, port: port, label: "设备 ADB")
        probe(host: route.serverAddr, port: route.serverPort, label: route.name)

        // gomobile 生成的 BridgeStart 带 NSError 出参（第 8 个参数）
        var startError: NSError?
        BridgeStart(route.serverAddr, Int64(route.serverPort), route.token,
                    ip, Int64(port), Int64(route.remotePort), logFilePath(), &startError)
        if let startError {
            appendLog("⚠️ 启动失败：\(startError.localizedDescription)")
            statusText = "启动失败"
            return
        }
        running = true
        statusText = "转发中（\(route.name)），等日志出现 proxy added 就是通了"
        UIApplication.shared.isIdleTimerDisabled = true // 防锁屏断转发
        appendLog("已启动，正在连\(route.name)…")
        startLogPolling()
    }

    private func stop() {
        BridgeStop()
        running = false
        statusText = "已停止"
        UIApplication.shared.isIdleTimerDisabled = false
        stopLogPolling()
        appendLog("已停止转发")
    }

    // MARK: - 探活（只报结果，不拦启动）

    private func probe(host: String, port: Int, label: String) {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        conn.stateUpdateHandler = { state in
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    appendLog("✅ \(label) \(host):\(port) 能连上")
                    conn.cancel()
                case .failed(let err):
                    appendLog("❌ \(label) \(host):\(port) 连不上（\(err.localizedDescription)）")
                    conn.cancel()
                default:
                    break
                }
            }
        }
        conn.start(queue: .global())
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { conn.cancel() }
    }

    // MARK: - 日志

    private func logFilePath() -> String {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("frpc.log").path
    }

    private func appendLog(_ line: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        logLines.append("[\(f.string(from: Date()))] \(line)")
    }

    private func startLogPolling() {
        stopLogPolling()
        var lastSize: UInt64 = 0
        logTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            let path = logFilePath()
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                  let size = attrs[.size] as? UInt64, size != lastSize,
                  let text = try? String(contentsOfFile: path, encoding: .utf8)
            else { return }
            lastSize = size
            let tail = text.split(separator: "\n").suffix(30).map(String.init)
            DispatchQueue.main.async {
                for line in tail where !logLines.contains(line) {
                    logLines.append(line)
                }
                if tail.contains(where: { $0.contains("proxy added") || $0.contains("start proxy success") }) {
                    statusText = "✅ 已通，蛋蛋可以连设备了（别锁屏）"
                }
                let err = BridgeLastError()
                if !err.isEmpty {
                    appendLog("⚠️ \(err)")
                }
            }
        }
    }

    private func stopLogPolling() {
        logTimer?.invalidate()
        logTimer = nil
    }
}
