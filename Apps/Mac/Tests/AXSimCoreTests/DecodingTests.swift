@testable import AXSimCore
import Foundation
import Testing

struct DecodingTests {
    @Test("ブリッジの辞書からノードを作る")
    func decodesBridgeDictionary() {
        let dictionary: [String: Any] = [
            "id": "1-2",
            "role": "AXButton",
            "label": "情報",
            "value": "nan",
            "frame": [NSNumber(value: 16), NSNumber(value: 311.5), NSNumber(value: 370), NSNumber(value: 52)],
            "traits": NSNumber(value: UInt64(8_589_934_657)),
            "AXEnabled": NSNumber(value: false),
            "customContent": ["年齢\t42"],
            "navigationOrder": ["a"],
            "children": [["id": "a", "label": "子"]]
        ]
        let node = AXNodeDecoder.decode(dictionary)
        #expect(node.id == "1-2")
        #expect(node.value == nil)
        #expect(node.frame == CGRect(x: 16, y: 311.5, width: 370, height: 52))
        #expect(node.traits.contains(.button))
        #expect(node.traits.contains(.staticText))
        #expect(!node.isEnabled)
        #expect(node.customContent == [AXNode.CustomContent(label: "年齢", value: "42")])
        #expect(node.children.first?.label == "子")
        #expect(node.navigationOrder == ["a"])
    }

    @Test("子も大きさも無いアプリ要素だけのツリーは中身が無いとみなす")
    func detectsHollowSnapshot() {
        let hollow = AXSnapshot(root: AXNodeDecoder.decode(["id": "1-1", "role": "AXApplication", "frame": [0, 0, 0, 0]]))
        #expect(hollow.isHollow)

        // 要素が 1 つも無い画面でも、アプリ要素には画面の大きさがある
        let blank = AXSnapshot(root: AXNodeDecoder.decode(["id": "1-1", "role": "AXApplication", "frame": [0, 0, 402, 874]]))
        #expect(!blank.isHollow)

        let filled = AXSnapshot(root: AXNodeDecoder.decode([
            "id": "1-1", "role": "AXApplication", "frame": [0, 0, 0, 0],
            "children": [["id": "a", "label": "子", "frame": [0, 0, 10, 10]]]
        ]))
        #expect(!filled.isHollow)
    }

    @Test("エージェントの型付きJSONを読む")
    func decodesTaggedJSON() throws {
        let json = #"""
        {"type":"dictionary","value":{
          "count":{"type":"number","value":3,"integer":1},
          "ratio":{"type":"number","value":1.5,"integer":0},
          "flag":{"type":"bool","value":true},
          "tags":{"type":"array","value":[{"type":"string","value":"a"}]},
          "token":{"type":"data","value":"aGVsbG8="}
        }}
        """#
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        guard case let .dictionary(values) = PlistValue(tagged: object) else {
            Issue.record("辞書にならなかった")
            return
        }
        #expect(values["count"] == .integer(3))
        #expect(values["ratio"] == .double(1.5))
        #expect(values["flag"] == .bool(true))
        #expect(values["tags"] == .array([.string("a")]))
        #expect(values["token"]?.summary == "hello")
    }

    @Test("Keychainの項目の名前")
    func namesKeychainItem() {
        let items = KeychainReader.parse(items: [[
            "class": "genp",
            "attributes": [
                "svce": ["type": "string", "value": "api"],
                "acct": ["type": "string", "value": "token"]
            ],
            "data": ["type": "data", "value": "c2VjcmV0"]
        ]])
        #expect(items.first?.title == "api")
        #expect(items.first?.account == "token")
        #expect(items.first?.itemClassName == "Generic Password")
        #expect(items.first?.data?.summary == "secret")
    }
}
