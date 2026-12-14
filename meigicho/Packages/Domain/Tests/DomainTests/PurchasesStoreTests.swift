import XCTest
@testable import Domain

/// 未 configure の RevenueCat SDK に触らない / ログアウト後の再 configure（`docs/plans/store-submission/plan.md` T1b・AC-SS-15〜18）。
@MainActor
final class PurchasesStoreTests: XCTestCase {
    private let userA = UUID(uuidString: "018f3c2a-7b1e-7c90-9d2a-1a2b3c4d5e6f")!
    private let userB = UUID(uuidString: "018f3c2a-7b1e-7c90-9d2a-1a2b3c4d5e70")!
    private let notReadyMessage = "購入情報を準備できませんでした。通信環境を確認してもう一度お試しください"

    // MARK: - AC-SS-15: 未 configure では SDK を呼ばない

    func testPurchaseBeforeConfigureDoesNotCallServiceAndShowsMessage() async {
        let service = FakePurchasesService(isConfigured: true)
        let store = PurchasesStore(service: service)

        let result = await store.purchase(plan: .monthly, profile: ProfileStore())

        XCTAssertFalse(result)
        XCTAssertEqual(service.purchaseCount, 0)
        XCTAssertEqual(store.errorMessage, notReadyMessage)
        XCTAssertFalse(store.isBusy)
    }

    func testRestoreBeforeConfigureDoesNotCallServiceAndShowsMessage() async {
        let service = FakePurchasesService(isConfigured: true)
        let store = PurchasesStore(service: service)

        let result = await store.restore(profile: ProfileStore())

        XCTAssertFalse(result)
        XCTAssertEqual(service.restoreCount, 0)
        XCTAssertEqual(store.errorMessage, notReadyMessage)
    }

    // MARK: - AC-SS-16: configure 後は SDK を呼ぶ

    func testPurchaseAndRestoreCallServiceAfterConfigure() async {
        let service = FakePurchasesService(isConfigured: true)
        let store = PurchasesStore(service: service)
        await store.configureIfNeeded(userID: userA)

        let purchased = await store.purchase(plan: .annual, profile: ProfileStore())
        _ = await store.restore(profile: ProfileStore())

        XCTAssertTrue(purchased)
        XCTAssertEqual(service.purchaseCount, 1)
        XCTAssertEqual(service.restoreCount, 1)
        XCTAssertNil(store.errorMessage)
    }

    // MARK: - AC-SS-17: resetSession で logOut し、未 configure に戻る

    func testResetSessionLogsOutAndBlocksPurchaseAgain() async {
        let service = FakePurchasesService(isConfigured: true)
        let store = PurchasesStore(service: service)
        await store.configureIfNeeded(userID: userA)

        await store.resetSession()
        let result = await store.purchase(plan: .monthly, profile: ProfileStore())

        XCTAssertEqual(service.logOutCount, 1)
        XCTAssertFalse(result)
        XCTAssertEqual(service.purchaseCount, 0)
        XCTAssertEqual(store.errorMessage, notReadyMessage)
    }

    /// ログアウト → 同じユーザーで再ログインしても、SDK への紐付けをやり直す
    func testConfigureAgainAfterResetCallsServiceInDecisionOrder() async {
        let service = FakePurchasesService(isConfigured: true)
        let store = PurchasesStore(service: service)

        await store.configureIfNeeded(userID: userA)
        await store.resetSession()
        await store.configureIfNeeded(userID: userA)

        XCTAssertEqual(service.events, [.configure(userA), .logOut, .configure(userA)])
        let result = await store.purchase(plan: .monthly, profile: ProfileStore())
        XCTAssertTrue(result)
        XCTAssertEqual(service.purchaseCount, 1)
    }

    // MARK: - AC-SS-18: 同一ユーザーで再 configure しない

    func testConfigureSameUserTwiceCallsServiceOnce() async {
        let service = FakePurchasesService(isConfigured: true)
        let store = PurchasesStore(service: service)

        await store.configureIfNeeded(userID: userA)
        await store.configureIfNeeded(userID: userA)

        XCTAssertEqual(service.configureCount, 1)
    }

    func testConfigureDifferentUserCallsServiceAgain() async {
        let service = FakePurchasesService(isConfigured: true)
        let store = PurchasesStore(service: service)

        await store.configureIfNeeded(userID: userA)
        await store.configureIfNeeded(userID: userB)

        XCTAssertEqual(service.events, [.configure(userA), .configure(userB)])
    }

    /// configure が失敗したら未 configure のまま（SDK に触らない）で、次の呼び出しで再試行できる
    func testConfigureFailureKeepsUnconfiguredAndAllowsRetry() async {
        let service = FakePurchasesService(isConfigured: true)
        service.configureError = .offline
        let store = PurchasesStore(service: service)

        await store.configureIfNeeded(userID: userA)
        let blocked = await store.purchase(plan: .monthly, profile: ProfileStore())
        XCTAssertFalse(blocked)
        XCTAssertEqual(service.purchaseCount, 0)

        service.configureError = nil
        await store.configureIfNeeded(userID: userA)
        let purchased = await store.purchase(plan: .monthly, profile: ProfileStore())

        XCTAssertEqual(service.configureCount, 2)
        XCTAssertTrue(purchased)
        XCTAssertEqual(service.purchaseCount, 1)
    }

    // MARK: - 回帰: Disabled（isConfigured == false）は従来どおり service の「準備中」文言

    func testDisabledServiceStillCallsPurchaseAndShowsItsMessage() async {
        let disabledMessage = "課金機能は準備中です。RevenueCat API キーを設定してください。"
        let service = FakePurchasesService(isConfigured: false)
        service.purchaseError = .unknown(code: "PURCHASES_NOT_CONFIGURED", message: disabledMessage)
        service.restoreError = .unknown(code: "PURCHASES_NOT_CONFIGURED", message: disabledMessage)
        let store = PurchasesStore(service: service)

        let purchased = await store.purchase(plan: .monthly, profile: ProfileStore())
        XCTAssertFalse(purchased)
        XCTAssertEqual(service.purchaseCount, 1)
        XCTAssertEqual(store.errorMessage, disabledMessage)

        let restored = await store.restore(profile: ProfileStore())
        XCTAssertFalse(restored)
        XCTAssertEqual(service.restoreCount, 1)
        XCTAssertEqual(store.errorMessage, disabledMessage)
    }
}

/// 呼び出しを順に記録する fake。テストは `@MainActor` からしか触らない。
final class FakePurchasesService: PurchasesProviding, @unchecked Sendable {
    enum Event: Equatable {
        case configure(UUID)
        case logOut
    }

    let isConfigured: Bool
    var configureError: AppError?
    var purchaseError: AppError?
    var restoreError: AppError?
    private(set) var events: [Event] = []
    private(set) var purchaseCount = 0
    private(set) var restoreCount = 0
    private(set) var fetchOfferingsCount = 0

    var configureCount: Int {
        events.filter { $0 != .logOut }.count
    }

    var logOutCount: Int { events.filter { $0 == .logOut }.count }

    init(isConfigured: Bool) {
        self.isConfigured = isConfigured
    }

    func configure(userID: UUID) async throws {
        events.append(.configure(userID))
        if let configureError { throw configureError }
    }

    func fetchOfferings() async throws -> [SubscriptionOffering] {
        fetchOfferingsCount += 1
        return SubscriptionOffering.fallbackOfferings
    }

    func purchase(plan: SubscriptionPlan) async throws -> Entitlement {
        purchaseCount += 1
        if let purchaseError { throw purchaseError }
        return Entitlement(plan: .plus, identityLimit: nil, shareLimit: nil)
    }

    func restorePurchases() async throws -> Entitlement? {
        restoreCount += 1
        if let restoreError { throw restoreError }
        return nil
    }

    func logOut() async {
        events.append(.logOut)
    }
}
