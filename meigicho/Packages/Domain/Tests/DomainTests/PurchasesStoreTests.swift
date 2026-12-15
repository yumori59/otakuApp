import XCTest
@testable import Domain

/// 未 configure の RevenueCat SDK に触らない / ログアウト後の再 configure（`docs/plans/store-submission/plan.md` T1b・AC-SS-15〜18）。
@MainActor
final class PurchasesStoreTests: XCTestCase {
    private let userA = UUID(uuidString: "018f3c2a-7b1e-7c90-9d2a-1a2b3c4d5e6f")!
    private let userB = UUID(uuidString: "018f3c2a-7b1e-7c90-9d2a-1a2b3c4d5e70")!
    /// 計算プロパティにする（MainActor 隔離の static を nonisolated な XCTestCase.init の既定値で参照しないため）
    private var notReadyMessage: String { PurchasesStore.notReadyMessage }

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

    // MARK: - IOS-13: 中断中に下った後の決定を打ち消さない（configure を止められる fake で検証）

    /// configure(A) の SDK 呼び出し中にログアウトしても、logOut は configure の後に SDK へ届き、
    /// 戻ってきた configure(A) は紐付け完了を立てない
    func testResetDuringConfigureRunsAfterItAndKeepsPurchaseBlocked() async {
        let service = FakePurchasesService(isConfigured: true, holdsConfigure: true)
        let store = PurchasesStore(service: service)
        let a = userA

        let configuring = Task { await store.configureIfNeeded(userID: a) }
        await service.waitForHeldConfigures(1)
        let resetting = Task { await store.resetSession() }
        await settle()
        // logOut は configure(A) の完了を待っている（直列化）
        XCTAssertEqual(service.events, [.configure(a)])

        service.resumeHeldConfigure()
        await configuring.value
        await resetting.value

        XCTAssertEqual(service.events, [.configure(a), .logOut])
        XCTAssertNil(store.configuredUserID)
        XCTAssertNil(store.errorMessage)
        let result = await store.purchase(plan: .monthly, profile: ProfileStore())
        XCTAssertFalse(result)
        XCTAssertEqual(service.purchaseCount, 0)
    }

    /// configure(A) 中に configure(B) が決まったら、SDK には A → B の順で届き、最終状態は B。
    /// A が失敗して戻っても、B の決定と B の成功を打ち消さない
    func testConfigureOtherUserDuringConfigureRunsInOrderAndEndsWithLatest() async {
        let service = FakePurchasesService(isConfigured: true, holdsConfigure: true)
        let store = PurchasesStore(service: service)
        let a = userA
        let b = userB

        let first = Task { await store.configureIfNeeded(userID: a) }
        await service.waitForHeldConfigures(1)
        let second = Task { await store.configureIfNeeded(userID: b) }
        await settle()
        // configure(B) は configure(A) の完了を待っている（直列化）
        XCTAssertEqual(service.events, [.configure(a)])

        service.resumeHeldConfigure(failing: .offline)
        await first.value
        XCTAssertNil(store.errorMessage)  // 古い A の失敗文言を出さない
        await service.waitForHeldConfigures(2)
        service.resumeHeldConfigure()
        await second.value

        XCTAssertEqual(service.events, [.configure(a), .configure(b)])
        XCTAssertEqual(store.configuredUserID, b)
        XCTAssertNil(store.errorMessage)
        let result = await store.purchase(plan: .monthly, profile: ProfileStore())
        XCTAssertTrue(result)
    }

    /// ABA: A で configure 中 → ログアウト → 同じ A で再ログイン。1 回目が**成功**で戻っても、
    /// 2 回目（logOut の後）の完了までは紐付け完了を立てない
    func testSameUserReloginDuringConfigureIgnoresFirstSuccess() async {
        await assertSameUserReloginDuringConfigure(firstFailure: nil)
    }

    /// ABA: 1 回目が**失敗**で戻っても、2 回目の決定を取り消さず、古いエラー文言も出さない
    func testSameUserReloginDuringConfigureIgnoresFirstFailure() async {
        await assertSameUserReloginDuringConfigure(firstFailure: .offline)
    }

    /// 進行中の同一ユーザー configure に重ねて呼んでも SDK は 1 回だけ。重ねた側は完了を待ってから返る（AC-SS-18）
    func testConfigureSameUserWhileInFlightCallsServiceOnceAndWaits() async {
        let service = FakePurchasesService(isConfigured: true, holdsConfigure: true)
        let store = PurchasesStore(service: service)
        let a = userA
        let secondReturned = Flag()

        let first = Task { await store.configureIfNeeded(userID: a) }
        await service.waitForHeldConfigures(1)
        let second = Task {
            await store.configureIfNeeded(userID: a)
            secondReturned.value = true
        }
        await settle()
        XCTAssertFalse(secondReturned.value)

        service.resumeHeldConfigure()
        await first.value
        await second.value

        XCTAssertTrue(secondReturned.value)
        XCTAssertEqual(service.configureCount, 1)
        XCTAssertEqual(store.configuredUserID, a)
    }

    private func assertSameUserReloginDuringConfigure(
        firstFailure: AppError?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let service = FakePurchasesService(isConfigured: true, holdsConfigure: true)
        let store = PurchasesStore(service: service)
        let a = userA

        let first = Task { await store.configureIfNeeded(userID: a) }
        await service.waitForHeldConfigures(1)
        let resetting = Task { await store.resetSession() }
        await settle()
        let second = Task { await store.configureIfNeeded(userID: a) }
        await settle()
        // logOut も 2 回目の configure も、1 回目の完了を待っている
        XCTAssertEqual(service.events, [.configure(a)], file: file, line: line)

        service.resumeHeldConfigure(failing: firstFailure)
        await first.value
        await resetting.value
        await service.waitForHeldConfigures(2)

        // SDK は logOut 後で 2 回目の logIn 待ち。ここで紐付け完了扱いにしない・古い文言を出さない
        XCTAssertEqual(service.events, [.configure(a), .logOut, .configure(a)], file: file, line: line)
        XCTAssertNil(store.configuredUserID, file: file, line: line)
        XCTAssertNil(store.errorMessage, file: file, line: line)

        service.resumeHeldConfigure()
        await second.value

        XCTAssertEqual(store.configuredUserID, a, file: file, line: line)
        XCTAssertNil(store.errorMessage, file: file, line: line)
        let result = await store.purchase(plan: .monthly, profile: ProfileStore())
        XCTAssertTrue(result, file: file, line: line)
        XCTAssertEqual(service.purchaseCount, 1, file: file, line: line)
    }

    /// 「来ないはずの呼び出しが来ていない」ことを見る前に、他タスクへ実行機会を渡す。
    /// 正しい実装では結果がタイミングに依存しない（直列化で順序が固定される）。
    /// 改悪時の検出は、この猶予内に誤った呼び出しが走ることに依存する。
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 20_000_000)
        for _ in 0..<20 { await Task.yield() }
    }
}

/// テストの MainActor から読み書きするフラグ
@MainActor
private final class Flag {
    var value = false
}

/// 呼び出しを順に記録する fake。
///
/// `holdsConfigure: true` のとき、`configure` は SDK 呼び出しが中断した状態を模して
/// `resumeHeldConfigure` されるまで止まる（到着順 FIFO）。`events` は**呼び出し到着時**に記録する
/// ＝ SDK に操作が届いた順。`configure` / `logOut` は MainActor 外で走るので、共有状態は lock で守る。
final class FakePurchasesService: PurchasesProviding, @unchecked Sendable {
    enum Event: Equatable {
        case configure(UUID)
        case logOut
    }

    let isConfigured: Bool
    private let holdsConfigure: Bool
    private let lock = NSLock()
    var configureError: AppError?
    var purchaseError: AppError?
    var restoreError: AppError?
    private var recordedEvents: [Event] = []
    /// 止まっている configure（resume 待ち）
    private var heldConfigures: [CheckedContinuation<AppError?, Never>] = []
    /// これまでに止まった configure の累計
    private var heldTotal = 0
    /// `waitForHeldConfigures` の待ち手
    private var heldWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private(set) var purchaseCount = 0
    private(set) var restoreCount = 0
    private(set) var fetchOfferingsCount = 0

    var events: [Event] { lock.withLock { recordedEvents } }

    var configureCount: Int {
        events.filter { $0 != .logOut }.count
    }

    var logOutCount: Int { events.filter { $0 == .logOut }.count }

    init(isConfigured: Bool, holdsConfigure: Bool = false) {
        self.isConfigured = isConfigured
        self.holdsConfigure = holdsConfigure
    }

    func configure(userID: UUID) async throws {
        lock.withLock { recordedEvents.append(.configure(userID)) }
        if holdsConfigure {
            let failure = await withCheckedContinuation { (continuation: CheckedContinuation<AppError?, Never>) in
                let ready = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
                    heldConfigures.append(continuation)
                    heldTotal += 1
                    let total = heldTotal
                    let satisfied = heldWaiters.filter { $0.count <= total }.map(\.continuation)
                    heldWaiters.removeAll { $0.count <= total }
                    return satisfied
                }
                // resume は lock の外で（各待ち手は一覧から外した上で 1 回だけ resume する）
                ready.forEach { $0.resume() }
            }
            if let failure { throw failure }
            return
        }
        if let configureError { throw configureError }
    }

    /// 累計 `count` 件目の configure が止まるまで待つ。
    func waitForHeldConfigures(_ count: Int) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let alreadyReached = lock.withLock { () -> Bool in
                if heldTotal >= count { return true }
                heldWaiters.append((count, continuation))
                return false
            }
            if alreadyReached { continuation.resume() }
        }
    }

    /// 最も古い止まっている configure を再開する（`failing` を渡すとその error で失敗させる）。
    func resumeHeldConfigure(failing failure: AppError? = nil) {
        let continuation = lock.withLock { () -> CheckedContinuation<AppError?, Never>? in
            heldConfigures.isEmpty ? nil : heldConfigures.removeFirst()
        }
        guard let continuation else {
            XCTFail("止まっている configure がありません")
            return
        }
        continuation.resume(returning: failure)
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
        lock.withLock { recordedEvents.append(.logOut) }
    }
}
