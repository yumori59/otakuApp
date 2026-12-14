import Foundation
import Core

/// 課金操作のオーケストレーション。RevenueCat SDK は App 層に閉じる。
@MainActor
@Observable
public final class PurchasesStore {
    public private(set) var offerings: [SubscriptionOffering] = SubscriptionOffering.fallbackOfferings
    public private(set) var isBusy = false
    public var statusMessage: String?
    public var errorMessage: String?

    private let service: any PurchasesProviding
    /// SDK にユーザー紐付けが**完了した** ID。nil の間は purchase / restore で SDK に触らない（AC-SS-15）。
    private var configuredUserID: UUID?
    /// 最後に**決めた**セッションの行き先（nil = ログアウト）。完了前の重複 configure 防止と、
    /// 中断から戻った configure が後から決まったログアウト / 別ユーザーを上書きしないための比較に使う（IOS-13）。
    private var requestedUserID: UUID?
    /// SDK のセッション操作（configure / logOut）を**決定順に直列化**する鎖。
    /// RevenueCat は logIn と logOut を並行に走らせると後着が勝つため、
    /// 「最後に決めた操作が最後に SDK へ反映される」ようにここで順序を固定する（IOS-13）。
    private var sessionQueue: Task<Void, Never>?

    static let notReadyMessage = "購入情報を準備できませんでした。通信環境を確認してもう一度お試しください"

    public init(service: any PurchasesProviding) {
        self.service = service
    }

    public var isStoreConfigured: Bool { service.isConfigured }

    /// ログイン後に RevenueCat をユーザー ID で紐付ける。同一ユーザーで重複して SDK を呼ばない（AC-SS-18）。
    public func configureIfNeeded(userID: UUID) async {
        guard requestedUserID != userID else {
            // 同じユーザーの configure が進行中なら、その完了を待ってから返す
            await sessionQueue?.value
            return
        }
        requestedUserID = userID
        let previous = sessionQueue
        let operation = Task { [service] () async -> (any Error)? in
            await previous?.value
            do {
                try await service.configure(userID: userID)
                return nil
            } catch {
                return error
            }
        }
        sessionQueue = Task { _ = await operation.value }
        let failure = await operation.value
        // 中断中にログアウト / 別ユーザーへの切替が決まっていたら、その決定を打ち消さない
        guard requestedUserID == userID else { return }
        if let failure {
            requestedUserID = nil  // 次回の呼び出しで再試行できるようにする
            errorMessage = Self.message(from: failure)
            return
        }
        configuredUserID = userID
        await reloadOfferings()
    }

    public func reloadOfferings() async {
        // 未 configure の RevenueCat で `Purchases.shared` に触ると落ちるので、紐付け完了後に限る
        guard service.isConfigured, configuredUserID != nil else { return }
        do {
            offerings = try await service.fetchOfferings()
        } catch {
            // 価格取得失敗時はフォールバック表示のまま
            errorMessage = Self.message(from: error)
        }
    }

    /// 実 SDK が有効なのにユーザー紐付けが済んでいない状態。
    /// Disabled（`isConfigured == false`）は従来どおり service に任せて「準備中」文言を出す。
    private var isAwaitingConfiguration: Bool {
        service.isConfigured && configuredUserID == nil
    }

    @discardableResult
    public func purchase(plan: SubscriptionPlan, profile: ProfileStore) async -> Bool {
        guard !isAwaitingConfiguration else {
            statusMessage = nil
            errorMessage = Self.notReadyMessage
            return false
        }
        isBusy = true
        defer { isBusy = false }
        errorMessage = nil
        statusMessage = nil
        do {
            let entitlement = try await service.purchase(plan: plan)
            profile.applyEntitlement(entitlement)
            statusMessage = plan == .annual
                ? "Plus（年額プラン）が有効になりました"
                : "Plus（月額プラン）が有効になりました"
            // Webhook 未到着でも Plus を落とさない（`docs/07` §9.2）。merge でボーナス枠だけ取り込む。
            await profile.load()
            return true
        } catch {
            if Self.isPurchaseCancelled(error) { return false }
            errorMessage = Self.message(from: error)
            return false
        }
    }

    @discardableResult
    public func restore(profile: ProfileStore) async -> Bool {
        guard !isAwaitingConfiguration else {
            statusMessage = nil
            errorMessage = Self.notReadyMessage
            return false
        }
        isBusy = true
        defer { isBusy = false }
        errorMessage = nil
        statusMessage = nil
        do {
            if let entitlement = try await service.restorePurchases() {
                profile.applyEntitlement(entitlement)
                statusMessage = "購入を復元しました: Plus が有効です"
                await profile.load()
                return true
            }
            statusMessage = "復元できる購入が見つかりませんでした"
            return false
        } catch {
            if Self.isPurchaseCancelled(error) { return false }
            errorMessage = Self.message(from: error)
            return false
        }
    }

    public func clearMessages() {
        statusMessage = nil
        errorMessage = nil
    }

    /// ログアウト時に呼ぶ。SDK のユーザー紐付けも外す（AC-SS-17）。
    ///
    /// 順序の理由（IOS-13）:
    /// - 状態の破棄とメッセージ消去は **最初の `await` より前**に済ませる。`await` の後で消すと、
    ///   中断中に再ログインして出た新しいエラー文言まで消してしまう
    /// - `logOut` は `sessionQueue` に積む。中断中に決まった再ログインの configure はこの後ろに並ぶので、
    ///   古い logOut が新しい logIn を後から打ち消すことはない
    public func resetSession() async {
        configuredUserID = nil
        requestedUserID = nil
        clearMessages()
        let previous = sessionQueue
        let operation = Task { [service] in
            await previous?.value
            await service.logOut()
        }
        sessionQueue = operation
        await operation.value
    }

    private static func isPurchaseCancelled(_ error: Error) -> Bool {
        guard let appError = error as? AppError,
              case .unknown(let code, _) = appError
        else { return false }
        return code == "PURCHASE_CANCELLED"
    }

    private static func message(from error: Error) -> String {
        if let appError = error as? AppError {
            // クライアント生成の unknown は message を優先（DisabledPurchases の準備中文言など）
            if case .unknown(_, let message) = appError, let message, !message.isEmpty {
                return message
            }
            return appError.userMessage
        }
        if let urlError = error as? URLError { return AppError.from(urlError: urlError).userMessage }
        return "購入処理に失敗しました"
    }
}
