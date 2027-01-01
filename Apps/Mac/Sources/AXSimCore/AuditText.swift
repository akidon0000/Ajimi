/// 監査の文言。規則ごとに、題・説明・直し方を日本語と英語で持つ。
enum AuditText {
    struct Text {
        var title: String
        var detail: String
        var suggestion: String
    }

    static func text(for rule: AuditIssue.Rule, language: OutputLanguage) -> Text {
        let table = language == .japanese ? japanese : english
        return table[rule] ?? Text(title: rule.rawValue, detail: "", suggestion: "")
    }

    static let japanese: [AuditIssue.Rule: Text] = [
        .missingLabel: Text(
            title: "説明がありません",
            detail: "VoiceOver はこの要素の内容を読み上げられません。",
            suggestion: "accessibilityLabel を設定する。"
        ),
        .placeholderOnlyLabel: Text(
            title: "プレースホルダーだけで説明しています",
            detail: "入力を始めるとプレースホルダーが消え、何の欄か分からなくなります。",
            suggestion: "accessibilityLabel か、見える見出しを付ける。"
        ),
        .smallHitTarget: Text(
            title: "ヒット領域が小さすぎます",
            detail: "44×44pt より小さい操作要素です。",
            suggestion: "見た目はそのままで、タップできる範囲を 44×44pt 以上に広げる。"
        ),
        .labelContainsTrait: Text(
            title: "ラベルに要素の種類が含まれています",
            detail: "「ボタン」などの種類は VoiceOver がトレイトから読み上げるので、二重に聞こえます。",
            suggestion: "ラベルから種類の言葉を外し、トレイトで表す。"
        ),
        .imageNameLabel: Text(
            title: "画像ファイル名がラベルになっています",
            detail: "ic_close のような名前がそのまま読み上げられます。",
            suggestion: "人が聞いて分かる言葉を accessibilityLabel に設定する。"
        ),
        .duplicateLabel: Text(
            title: "同じラベルの操作要素が複数あります",
            detail: "聞き分けられないため、どれを操作するか分かりません。",
            suggestion: "対象が分かるラベルにする（例:「〇〇を削除」）。"
        ),
        .adjustableWithoutValue: Text(
            title: "調整可能な要素に値がありません",
            detail: "値を変えても、今いくつなのかが読み上げられません。",
            suggestion: "accessibilityValue を設定する。"
        ),
        .notInNavigationOrder: Text(
            title: "スワイプで移動できません",
            detail: "ツリーにはありますが、VoiceOver の左右スワイプでは止まりません。",
            suggestion: "accessibilityElements の並びや、親の isAccessibilityElement を見直す。"
        ),
        .notHitTestable: Text(
            title: "タッチで選択できない可能性があります",
            detail: "要素の中心を指でなぞると、別の要素に当たります。",
            suggestion: "重なっているビューや accessibilityFrame を見直す。"
        ),
        .lowContrast: Text(
            title: "コントラストが不足しています",
            detail: "文字と背景のコントラスト比が WCAG の基準を下回っています。",
            suggestion: "文字色か背景色を変え、4.5:1（大きな文字は 3:1）以上にする。"
        ),
        .noHeadings: Text(
            title: "見出しがありません",
            detail: "ローターの「見出し」で画面内を移動できません。",
            suggestion: "区切りになる文字に .isHeader トレイトを付ける。"
        ),
        .dynamicTypeUnsupported: Text(
            title: "文字サイズを大きくしても大きくなりません",
            detail: "Dynamic Type に対応していない文字です。",
            suggestion: "固定のサイズではなく .body などのテキストスタイルを使う（UIKit なら adjustsFontForContentSizeCategory も）。"
        ),
        .textClippedAtLargeSize: Text(
            title: "大きな文字で画面からはみ出します",
            detail: "文字サイズを大きくすると、文字が画面の左右に切れます。",
            suggestion: "折り返しを許すか、大きな文字のときは縦に並べ替える。"
        ),
        .textOverlapsAtLargeSize: Text(
            title: "大きな文字でほかの文字と重なります",
            detail: "文字サイズを大きくすると、隣の文字と重なって読めません。",
            suggestion: "固定の高さや位置をやめ、文字の大きさに合わせて広がる配置にする。"
        )
    ]

    static let english: [AuditIssue.Rule: Text] = [
        .missingLabel: Text(
            title: "Element has no description",
            detail: "VoiceOver cannot tell what this element is.",
            suggestion: "Set accessibilityLabel."
        ),
        .placeholderOnlyLabel: Text(
            title: "Placeholder used as the only label",
            detail: "The placeholder disappears once text is entered.",
            suggestion: "Add an accessibilityLabel or a visible label."
        ),
        .smallHitTarget: Text(
            title: "Hit area is too small",
            detail: "Interactive element smaller than 44×44 pt.",
            suggestion: "Enlarge the tappable area to at least 44×44 pt."
        ),
        .labelContainsTrait: Text(
            title: "Label duplicates the trait",
            detail: "VoiceOver already speaks the trait, so it is read twice.",
            suggestion: "Remove the type word from the label and rely on traits."
        ),
        .imageNameLabel: Text(
            title: "Image name used as the label",
            detail: "Names like ic_close are read aloud as is.",
            suggestion: "Set a human-readable accessibilityLabel."
        ),
        .duplicateLabel: Text(
            title: "Multiple controls share the same label",
            detail: "Users cannot tell these controls apart.",
            suggestion: "Make each label specific (e.g. “Delete photo”)."
        ),
        .adjustableWithoutValue: Text(
            title: "Adjustable element has no value",
            detail: "The current value is not announced.",
            suggestion: "Set accessibilityValue."
        ),
        .notInNavigationOrder: Text(
            title: "Not in navigation order",
            detail: "The element exists but linear navigation skips it.",
            suggestion: "Review accessibilityElements and container settings."
        ),
        .notHitTestable: Text(
            title: "May not be selectable by touch",
            detail: "Touching the element’s center selects a different element.",
            suggestion: "Check overlapping views and accessibilityFrame."
        ),
        .lowContrast: Text(
            title: "Insufficient contrast",
            detail: "Text contrast is below the WCAG threshold.",
            suggestion: "Adjust colors to reach 4.5:1 (3:1 for large text)."
        ),
        .noHeadings: Text(
            title: "No headings on screen",
            detail: "Users cannot jump between sections with the rotor.",
            suggestion: "Add the .isHeader trait to section titles."
        ),
        .dynamicTypeUnsupported: Text(
            title: "Text does not scale with Dynamic Type",
            detail: "The text stays the same size at larger text settings.",
            suggestion: "Use text styles such as .body instead of fixed sizes (and adjustsFontForContentSizeCategory in UIKit)."
        ),
        .textClippedAtLargeSize: Text(
            title: "Text is clipped at large sizes",
            detail: "At larger text sizes the text runs off the side of the screen.",
            suggestion: "Allow wrapping, or stack content vertically for accessibility sizes."
        ),
        .textOverlapsAtLargeSize: Text(
            title: "Text overlaps at large sizes",
            detail: "At larger text sizes the text overlaps other text.",
            suggestion: "Avoid fixed heights and positions so the layout can grow with the text."
        )
    ]
}
