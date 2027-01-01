import Foundation

/// Mac の通信のプロキシの設定（`scutil --proxy` の結果）。シミュレーターは Mac の通信の設定を土台にするので、
/// ここに出るものが、シミュレーターの中のアプリにも効く（確かめたのは設定の読み取りまで）。
public struct SystemProxy: Sendable, Equatable {
    public struct Endpoint: Sendable, Equatable {
        public var host: String
        public var port: Int?

        public var text: String {
            port.map { "\(host):\($0)" } ?? host
        }
    }

    public var http: Endpoint?
    public var https: Endpoint?
    public var socks: Endpoint?
    /// 自動設定（PAC）の URL。
    public var pacURL: String?
    public var exceptions: [String]

    public init(http: Endpoint? = nil, https: Endpoint? = nil, socks: Endpoint? = nil, pacURL: String? = nil, exceptions: [String] = []) {
        self.http = http
        self.https = https
        self.socks = socks
        self.pacURL = pacURL
        self.exceptions = exceptions
    }

    /// プロキシを使う設定が一つでもあるか。
    public var isUsed: Bool {
        http != nil || https != nil || socks != nil || pacURL != nil
    }

    public static func read() async -> SystemProxy {
        let output = await (try? Simctl.execute(executable: "/usr/sbin/scutil", arguments: ["--proxy"])) ?? Data()
        return parse(String(data: output, encoding: .utf8) ?? "")
    }

    /// `scutil --proxy` の出力を読む。「キー : 値」の行を拾い、ExceptionsList の中身は例外の一覧にする。
    public static func parse(_ text: String) -> SystemProxy {
        var values = [String: String]()
        var exceptions = [String]()
        var inExceptions = false
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("ExceptionsList") {
                inExceptions = true
                continue
            }
            if inExceptions {
                if line == "}" {
                    inExceptions = false
                } else if let value = entryValue(line) {
                    exceptions.append(value)
                }
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            values[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return SystemProxy(
            http: endpoint(values, enable: "HTTPEnable", host: "HTTPProxy", port: "HTTPPort"),
            https: endpoint(values, enable: "HTTPSEnable", host: "HTTPSProxy", port: "HTTPSPort"),
            socks: endpoint(values, enable: "SOCKSEnable", host: "SOCKSProxy", port: "SOCKSPort"),
            pacURL: values["ProxyAutoConfigEnable"] == "1" ? values["ProxyAutoConfigURLString"] : nil,
            exceptions: exceptions
        )
    }

    private static func endpoint(_ values: [String: String], enable: String, host: String, port: String) -> Endpoint? {
        guard values[enable] == "1", let host = values[host], !host.isEmpty else { return nil }
        return Endpoint(host: host, port: values[port].flatMap { Int($0) })
    }

    /// 配列の行（「0 : *.local」）の値の部分。
    private static func entryValue(_ line: String) -> String? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }
}
