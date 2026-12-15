import SwiftUI
import DesignSystem

/// 利用規約・プライバシーポリシーの URL（**URL リテラルはここだけ**）。
/// App Store Guideline 5.1.1(i) 対応。公開ページの用意はリリース作業側。
enum LegalLinks {
    static let terms = URL(string: "https://meigicho.app/terms")!
    static let privacy = URL(string: "https://meigicho.app/privacy")!
}

/// 「利用規約」「プライバシーポリシー」の 2 リンク。設定画面・ログイン画面で共用する。
/// 見た目は `PaywallView` のリンクボタン（caption / g600）に揃える。
struct LegalLinksSection: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 16) {
            linkButton("利用規約") { openURL(LegalLinks.terms) }
            linkButton("プライバシーポリシー") { openURL(LegalLinks.privacy) }
        }
        .frame(maxWidth: .infinity)
    }

    private func linkButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(DSFont.caption)
            .foregroundStyle(DS.Gray.g600)
    }
}
