import Foundation

/// 一条线路的预置参数。真实值在编好 IPA 后由主助手注入
/// bridge-config.json（仓库里只有占位），胖哥不用填服务器参数。
struct RouteConfig: Decodable {
    let name: String        // 显示名，如「大阪跳板」「NAS直连」
    let serverAddr: String  // frps 地址：大阪 IP 或 nas.yuanqiao.xyz
    let serverPort: Int     // frps 端口，17000
    let token: String       // 专用 token，可轮换吊销
    let remotePort: Int     // 跳板机本机转发端口，15555（只绑 127.0.0.1）
}

struct BridgeConfig: Decodable {
    let osaka: RouteConfig
    let nas: RouteConfig

    static func load() -> BridgeConfig? {
        guard let url = Bundle.main.url(forResource: "bridge-config", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let cfg = try? JSONDecoder().decode(BridgeConfig.self, from: data)
        else { return nil }
        return cfg
    }

    /// 占位配置未注入时返回 true，界面要明说，不能假装能连。
    var isPlaceholder: Bool {
        osaka.token.contains("PLACEHOLDER") || nas.token.contains("PLACEHOLDER")
    }
}
