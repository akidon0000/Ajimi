@testable import AXSimCore
import Foundation
import Testing

struct SystemProxyTests {
    private let sample = """
    <dictionary> {
      ExceptionsList : <array> {
        0 : *.local
        1 : 169.254/16
      }
      FTPPassive : 1
      HTTPEnable : 1
      HTTPPort : 8080
      HTTPProxy : 127.0.0.1
      HTTPSEnable : 0
      ProxyAutoConfigEnable : 1
      ProxyAutoConfigURLString : https://example.com/proxy.pac
      SOCKSEnable : 0
    }
    """

    @Test("有効な設定だけを、ホストとポートで読む")
    func readsEnabledEndpoints() {
        let proxy = SystemProxy.parse(sample)
        #expect(proxy.http == SystemProxy.Endpoint(host: "127.0.0.1", port: 8080))
        #expect(proxy.https == nil)
        #expect(proxy.socks == nil)
        #expect(proxy.pacURL == "https://example.com/proxy.pac")
        #expect(proxy.exceptions == ["*.local", "169.254/16"])
        #expect(proxy.isUsed)
    }

    @Test("どれも無効なら、プロキシを使っていない")
    func disabledProxyIsNotUsed() {
        let proxy = SystemProxy.parse("<dictionary> {\n  HTTPEnable : 0\n  SOCKSEnable : 0\n}\n")
        #expect(!proxy.isUsed)
        #expect(proxy.exceptions.isEmpty)
    }
}
