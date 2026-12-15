#if canImport(RevenueCat)
import Foundation
import Domain
import RevenueCat

/// RevenueCat SDK ラッパー（`docs/07` §9）。
///
/// SDK 依存は `project.yml` で有効（2026-12-14 再有効化。`Network` 名衝突は `Networking` 改名で解消済み — IOS-12）。
/// API キーが空なら `PurchasesServiceFactory` が `DisabledPurchasesService` を返すので、このクラスは使われない。
///
/// `Purchases.shared` は `Purchases.configure` 前に触ると SDK が落ちる。
/// 「configure 済みのユーザーがいるときだけ purchase / restore / fetchOfferings を呼ぶ」判定は
/// Domain の `PurchasesStore` が持つ（テスト可能な側に寄せる — AC-SS-15〜18）。
/// このクラスは SDK の初回 configure と 2 回目以降の logIn / logOut の呼び分けだけを担う。
final class RevenueCatPurchasesService: PurchasesProviding, @unchecked Sendable {
    private let apiKey: String
    private let entitlementID = "plus"

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    var isConfigured: Bool { !apiKey.isEmpty }

    func configure(userID: UUID) async throws {
        guard isConfigured else { return }
        let appUserID = userID.uuidString.lowercased()
        if Purchases.isConfigured {
            // 2 回目以降（ログアウト → 再ログイン）。`configure` の再呼び出しは SDK が非推奨なので logIn で切り替える
            _ = try await Purchases.shared.logIn(appUserID)
        } else {
            Purchases.logLevel = .warn
            Purchases.configure(withAPIKey: apiKey, appUserID: appUserID)
        }
    }

    func logOut() async {
        guard Purchases.isConfigured else { return }
        // 匿名ユーザーのまま logOut するとエラーになるが、ログアウト処理としては無害なので握る
        _ = try? await Purchases.shared.logOut()
    }

    func fetchOfferings() async throws -> [SubscriptionOffering] {
        let offerings = try await Purchases.shared.offerings()
        guard let current = offerings.current else {
            return SubscriptionOffering.fallbackOfferings
        }
        var result: [SubscriptionOffering] = []
        if let annual = current.annual {
            result.append(SubscriptionOffering(
                plan: .annual,
                priceText: annual.storeProduct.localizedPriceString + " / 年",
                subtitle: "月あたり¥233"
            ))
        }
        if let monthly = current.monthly {
            result.append(SubscriptionOffering(
                plan: .monthly,
                priceText: monthly.storeProduct.localizedPriceString + " / 月"
            ))
        }
        return result.isEmpty ? SubscriptionOffering.fallbackOfferings : result
    }

    func purchase(plan: SubscriptionPlan) async throws -> Entitlement {
        let offerings = try await Purchases.shared.offerings()
        guard let current = offerings.current else {
            throw AppError.unknown(code: "OFFERING_UNAVAILABLE", message: "プランを取得できませんでした")
        }
        let package: Package? = switch plan {
        case .annual: current.annual
        case .monthly: current.monthly
        }
        guard let package else {
            throw AppError.unknown(code: "PACKAGE_UNAVAILABLE", message: "選択したプランがありません")
        }
        let result = try await Purchases.shared.purchase(package: package)
        if result.userCancelled {
            throw AppError.unknown(code: "PURCHASE_CANCELLED", message: nil)
        }
        return mapEntitlement(from: result.customerInfo)
    }

    func restorePurchases() async throws -> Entitlement? {
        let info = try await Purchases.shared.restorePurchases()
        let mapped = mapEntitlement(from: info)
        return mapped.plan == .plus ? mapped : nil
    }

    private func mapEntitlement(from info: CustomerInfo) -> Entitlement {
        let plus = info.entitlements[entitlementID]
        let isActive = plus?.isActive == true
        return Entitlement(
            plan: isActive ? .plus : .free,
            expiresAt: plus?.expirationDate,
            inGracePeriod: plus?.billingIssueDetectedAt != nil,
            identityLimit: isActive ? nil : 3,
            shareLimit: isActive ? nil : 1
        )
    }
}
#endif

// 安全弁: pbxproj 未再生成（RevenueCat パッケージ参照なし）のままだと、上のブロックが黙って外れ
// `DisabledPurchasesService` かつ PrivacyInfo 欠落のビルドがエラー無しで出てしまう。
// このファイルは既に pbxproj の Sources に入っているので、ここでビルドを止める（store-submission review 中-3）。
#if !canImport(RevenueCat)
#error("RevenueCat が未リンクです。Mac で `xcodegen generate` を実行し、再生成した pbxproj と Package.resolved をコミットしてください(docs/plans/store-submission/plan.md §6 / IOS-8)")
#endif
