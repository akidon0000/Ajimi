import AXSimCore
import CoreGraphics
import Foundation

/// VoiceOver のカーソルの移動と、要素への操作。
extension AppModel {
    var stops: [AXNode] {
        order?.stops ?? []
    }

    var focusedIndex: Int? {
        guard let focusedID else { return nil }
        return order?.index(of: focusedID)
    }

    var focusedNode: AXNode? {
        guard let focusedID else { return nil }
        return snapshot?.node(id: focusedID)
    }

    /// 右スワイプで次に止まる要素。
    var nextNode: AXNode? {
        guard let index = focusedIndex, index + 1 < stops.count else { return nil }
        return stops[index + 1]
    }

    var previousNode: AXNode? {
        guard let index = focusedIndex, index > 0 else { return nil }
        return stops[index - 1]
    }

    func utterance(for node: AXNode) -> Utterance {
        SpeechComposer.utterance(for: node, language: language)
    }

    func moveNext() {
        guard !stops.isEmpty else { return }
        guard let index = focusedIndex else {
            focusedID = stops.first?.id
            return
        }
        if index + 1 < stops.count {
            focusedID = stops[index + 1].id
        } else {
            speech.playBoundary()
        }
    }

    func movePrevious() {
        guard !stops.isEmpty else { return }
        guard let index = focusedIndex else {
            focusedID = stops.last?.id
            return
        }
        if index > 0 {
            focusedID = stops[index - 1].id
        } else {
            speech.playBoundary()
        }
    }

    /// フォーカスを外す。画面を触ったときに使う（ax-simulator の ADR 0025）。
    func clearFocus() {
        focusedID = nil
    }

    func moveFirst() {
        focusedID = stops.first?.id
    }

    func moveLast() {
        focusedID = stops.last?.id
    }

    /// 画面のその位置にある要素にカーソルを置く（VoiceOver で指を置くのと同じ）。
    func focus(at point: CGPoint) {
        if let node = stop(at: point) {
            focusedID = node.id
            return
        }
        guard let session else { return }
        Task {
            if let node = try? await Task.detached(operation: { try session.element(at: point) }).value,
               order?.index(of: node.id) != nil {
                focusedID = node.id
            }
        }
    }

    /// ツリーの中から、その位置を含むいちばん小さいストップを探す。
    func stop(at point: CGPoint) -> AXNode? {
        stops.filter { $0.frame.contains(point) }.min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    // MARK: - 操作

    func activateFocused() {
        guard let node = focusedNode else { return }
        perform(.press, on: node)
    }

    func activate(at point: CGPoint) {
        if let node = stop(at: point) {
            focusedID = node.id
            perform(.press, on: node)
            return
        }
        guard let session else { return }
        Task {
            do {
                try await Task.detached { _ = try session.activate(at: point) }.value
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// 2 本指でこする（戻る）。カーソルのある要素から送ると、画面の戻るボタンなどが反応する。
    func escape() {
        guard let node = focusedNode ?? stops.first else { return }
        perform(.escape, on: node)
    }

    func adjust(up: Bool) {
        guard let node = focusedNode else { return }
        perform(up ? .increment : .decrement, on: node)
    }

    func scroll(_ action: ElementAction, at point: CGPoint? = nil) {
        let node = point.flatMap(stop(at:)) ?? focusedNode ?? stops.first
        guard let node else { return }
        perform(action, on: node)
    }

    func perform(_ action: ElementAction, on node: AXNode) {
        guard let session else { return }
        Task {
            do {
                try await Task.detached { try session.perform(action, on: node.id) }.value
            } catch {
                errorMessage = error.localizedDescription
            }
            // 画面が変わらない操作もあるので、念のため取り直す
            try? await Task.sleep(for: .milliseconds(400))
            await refresh()
        }
    }

    func setValue(_ value: String, on node: AXNode) {
        guard let session else { return }
        Task {
            do {
                try await Task.detached { try session.setValue(value, on: node.id) }.value
            } catch {
                errorMessage = error.localizedDescription
            }
            await refresh()
        }
    }

    func focusDidChange() {
        guard let node = focusedNode, settings.speakAloud else { return }
        speech.speak(utterance(for: node), language: node.language)
    }
}
