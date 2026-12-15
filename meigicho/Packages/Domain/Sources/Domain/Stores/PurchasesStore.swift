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
    /// テストから検証できるよう getter は internal。
    private(set) var configuredUserID: UUID?
    /// 最後に**決めた**セッションの行き先（nil = ログアウト）。完了前の同一ユーザー重複 configure 防止にだけ使う（AC-SS-18）。
    /// 「中断から戻った操作が後の決定を打ち消さないか」の判定には使わない（同一 ID の ABA で破れる — 下の世代を使う）。
    private var requestedUserID: UUID?
    /// セッションの決定（configure / resetSession）ごとに進む世代番号。
    /// 中断から戻った操作は「自分が取った世代 == 現在の世代」のときだけ状態を反映する。
    /// ユーザー ID 比較だと「A で configure 中 → ログアウト → A で再ログイン」で古い A の完了が新しい決定を打ち消す（IOS-13）。
    private var sessionGeneration = 0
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
        // ここで新しい決定を下す。以後、これより前の世代の操作は状態を書き換えない
        sessionGeneration &+= 1
        let generation = sessionGeneration
        requestedUserID = userID
        // 切替中（SDK がまだ前のユーザー）に購入させない
        configuredUserID = nil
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
        // 中断中に後の決定（ログアウト / 別ユーザー / 同一ユーザーの再ログイン）が下っていたら、それを打ち消さない
        guard sessionGeneration == generation else { return }
        if let failure {
            requestedUserID = nil  // 次回の呼び出しで再試行できるようにする
            errorMessage = Self.message(from: failure)
            return
        }
        configuredUserID = userID
        await loadOfferings(generation: generation)
    }

    public func reloadOfferings() async {
        await loadOfferings(generation: sessionGeneration)
    }

    private func loadOfferings(generation: Int) async {
        // 未 configure の RevenueCat で `Purchases.shared` に触ると落ちるので、紐付け完了後に限る
        guard service.isConfigured, configuredUserID != nil else { return }
        do {
            let fetched = try await service.fetchOfferings()
            // 取得中にログアウト / ユーザー切替が決まっていたら、前セッションの結果を反映しない
            guard sessionGeneration == generation else { return }
            offerings = fetched
        } catch {
            guard sessionGeneration == generation else { return }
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
    /// - 世代を進めて、中断中の configure / offerings 取得が戻ってきても状態を書き換えないようにする
    /// - 状態の破棄とメッセージ消去は **最初の `await` より前**に済ませる。`await` の後で消すと、
    ///   中断中に再ログインして出た新しいエラー文言まで消してしまう
    /// - `logOut` は `sessionQueue` に積む。中断中に決まった再ログインの configure はこの後ろに並ぶので、
    ///   古い logOut が新しい logIn を後から打ち消すことはない
    public func resetSession() async {
        sessionGeneration &+= 1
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
