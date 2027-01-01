@testable import AXSimCore
import CoreGraphics
import Testing

struct SpeechComposerTests {
    @Test("ボタンはラベルの後に種類を読む")
    func readsTraitAfterLabel() {
        let node = AXNode(id: "1", role: "AXButton", label: "情報", traits: [.button, .staticText])
        let utterance = SpeechComposer.utterance(for: node, language: .japanese)
        #expect(utterance.mainText == "情報、ボタン")
    }

    @Test("選択済みは先頭に読む")
    func readsSelectedFirst() {
        let node = AXNode(id: "1", label: "Home", traits: [.button, .selected])
        let utterance = SpeechComposer.utterance(for: node, language: .english)
        #expect(utterance.mainText == "Selected, Home, Button")
    }

    @Test("値と見出しと使用不可")
    func readsValueTraitAndDimmed() {
        let node = AXNode(id: "1", label: "音量", value: "50%", traits: [.adjustable, .notEnabled])
        let utterance = SpeechComposer.utterance(for: node, language: .japanese)
        #expect(utterance.mainText == "音量、50%、調整可能、淡色表示")
        #expect(utterance.hintText == "1本指で上または下にスワイプすると値を調整できます。")
    }

    @Test("スイッチの値はオンオフで読む")
    func readsSwitchValueAsOnOff() {
        let node = AXNode(id: "1", role: "AXCheckBox", label: "Wi-Fi", value: "1", traits: [.button])
        #expect(SpeechComposer.utterance(for: node, language: .japanese).mainText == "Wi-Fi、オン、スイッチボタン")
    }

    @Test("ヒントは本文と分ける")
    func separatesHint() {
        let node = AXNode(id: "1", label: "送信", hint: "メッセージを送ります", traits: [.button])
        let utterance = SpeechComposer.utterance(for: node, language: .japanese)
        #expect(utterance.fullText == "送信、ボタン\nメッセージを送ります")
    }

    @Test("何も無い要素は無音")
    func emptyElementIsSilent() {
        let node = AXNode(id: "1", role: "AXGroup")
        #expect(SpeechComposer.utterance(for: node, language: .japanese).isSilent)
    }

    @Test("種類はトレイトが無ければ役割から補う")
    func fallsBackToRole() {
        let node = AXNode(id: "1", role: "AXHeading", label: "設定")
        #expect(SpeechComposer.utterance(for: node, language: .japanese).mainText == "設定、見出し")
    }
}
