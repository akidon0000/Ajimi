import Foundation
import Observation

struct Stroke: Codable {
    var ink: Ink
    var points: [CGPoint]
}

enum Ink: String, Codable, CaseIterable {
    case theme, pink, green, black
}

/// 描いた線。端末の中のファイルに残すので、アプリを開き直しても消えない。端末を返すと消える
@Observable
final class Drawing {
    private(set) var strokes: [Stroke]
    private let file = URL.documentsDirectory.appending(path: "drawing.json")

    init() {
        strokes = (try? JSONDecoder().decode([Stroke].self, from: Data(contentsOf: file))) ?? []
    }

    func begin(_ ink: Ink, at point: CGPoint) {
        strokes.append(Stroke(ink: ink, points: [point]))
    }

    func extend(to point: CGPoint) {
        guard !strokes.isEmpty else { return }
        strokes[strokes.count - 1].points.append(point)
    }

    func save() {
        try? JSONEncoder().encode(strokes).write(to: file, options: .atomic)
    }

    func clear() {
        strokes = []
        save()
    }
}
