import SwiftUI

/// デモで変えるのは、このファイルだけ。変えて `demo` ブランチに push する。
enum Theme {
    static let message = "Hello, Seoul"
    static let color = Color(.systemIndigo)
    /// `color` の上に置く文字の色。明るい色（オレンジや黄色）にしたら `.black` に変える
    static let onColor = Color.white
}
