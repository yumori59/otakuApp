# review — store-submission（初回 App Store 申請準備）

- レビュー日: 2026-12-14
- レビュアー: code-reviewer（実装者とは別セッション）
- 対象: `git diff main...HEAD`（ブランチ `claude/keen-thompson-8sqq7t`、4 コミット a4315bc / 4882d53 / fbe5f6f / 8178c15）
- 環境: Linux（swift / xcodebuild / xcodegen 無し）。**ビルド・テストは未実行**。コンパイル可否・SDK 挙動で確証の無いものは「要Mac確認」と明記した
- スコープ外（指摘しない）: アバター PR #28、BE / Prisma、T3 SKAdNetworkItems、T6 Sign in with Apple entitlements

## レビュー結果サマリ

- 重大: 0 件
- 中: 3 件
- 軽微/提案: 7 件

**重大ゼロ。** ただし本ブランチは現時点で `plan.md` §5.2 G-PBX を満たしていない（pbxproj に `XCRemoteSwiftPackageReference "purchases-ios"` も `PrivacyInfo.xcprivacy in Resources` も無い — 一次ソースで確認）。これは計画どおりの「Mac 作業待ち」状態であり欠陥ではないが、**Mac で再生成物をコミットするまでマージ不可**。

---

## 重大 (Must Fix)

なし。

---

## 中 (Should Fix)

### 中-1【確定】`PurchasesStore` の「打ち消し防止」がユーザー ID 比較なので、同一ユーザーの「ログイン → ログアウト → 再ログイン」で ABA が起きる

- 場所: `meigicho/Packages/Domain/Sources/Domain/Stores/PurchasesStore.swift:51-59`（`guard requestedUserID == userID` と `requestedUserID = nil`）、`:146-148`
- 状況: configure(A) #1 が SDK の `logIn` で中断中 → ログアウト（`resetSession`: requestedUserID=nil、logOut をキューへ）→ 同じユーザー A で再ログイン（configure(A) #2: requestedUserID=A、キューは #1 → logOut → #2）。
  - (i) #1 が成功して戻る: `requestedUserID == A` なので guard を通過し **`configuredUserID = A` を立ててしまう**。SDK はこの直後に logOut（匿名化）→ #2 の logIn 待ちになるため、その間に購入すると **RevenueCat の匿名 ID で購入**される。Webhook の `app_user_id` が `$RCAnonymousID:...` になり BE がユーザーに紐付けられない可能性がある（RC の transfer 設定次第。要RC確認）
  - (ii) #1 が失敗して戻る: guard を通過し **#2 の決定である `requestedUserID = A` を nil で上書き**し、古いエラー文言も出す。#2 が成功しても guard で弾かれ `configuredUserID` が立たない → 次にペイウォールを開いて再 configure されるまで「購入情報を準備できませんでした」が出続ける（自己回復はする）
- 発生条件は「1 回目の logIn がログアウト〜再ログイン〜`GET /v1/me` 完了より長く掛かる」こと（低速回線）。初回 `Purchases.configure` は同期なので、起動後最初のログインでは起きにくく、**2 回目以降（logIn 経路）**で起きうる。IOS-13 の趣旨（後から決まった操作を打ち消さない）そのものの穴。
- 修正案: ユーザー ID ではなく**決定ごとの世代番号**で比較する。
  ```swift
  private var sessionGeneration = 0
  // configureIfNeeded: sessionGeneration &+= 1; let generation = sessionGeneration
  // 完了後: guard sessionGeneration == generation else { return }
  // resetSession: sessionGeneration &+= 1
  ```
  重複 configure 抑止（AC-SS-18）用の `requestedUserID` 比較は残してよい。

### 中-2【確定】テストが直列化（sessionQueue）と打ち消し防止の改悪を検出できない

- 場所: `meigicho/Packages/Domain/Tests/DomainTests/PurchasesStoreTests.swift:147-196`（`FakePurchasesService.configure` / `logOut` が一度も suspend しない）
- fake が即時完了するため、全テストが「前の操作が完全に終わってから次を呼ぶ」逐次シナリオしか通らない。例えば `PurchasesStore.swift:42` / `:152` の `await previous?.value` を消しても、`:53` の guard を消しても、9 件すべて緑のまま（目視で追跡）。コメントで IOS-13 対策と謳っている部分に検出力が無い。AC-SS-18 の「進行中の同一ユーザー configure を待つ」分岐（`:34-37`）も未カバー。
- 修正案: `CheckedContinuation` で configure / logOut を任意に止められる fake を用意し、最低限次を追加する。
  1. configure(A) を止めたまま `resetSession()` → configure(A) 完了 → `events == [.configure(A), .logOut]` かつ purchase がブロックされる
  2. configure(A) を止めたまま configure(B) → A 完了 → B 完了で `events` が決定順、`configuredUserID` 相当（purchase 可否）が B
  3. 中-1 の ABA（configure(A) 中断 → reset → configure(A)）で、#2 完了前に purchase がブロックされること
  4. configure(A) 中断中に configure(A) をもう一度呼ぶと service は 1 回しか呼ばれない

### 中-3【確定】pbxproj 未再生成のまま main に入ったときのリポジトリ側の安全弁が「人のゲート」だけ

- 場所: `meigicho/project.yml:26-30,79-83,111-113`、`meigicho/Meigicho.xcodeproj/project.pbxproj`（RevenueCat 参照・PrivacyInfo 無し）、`.github/workflows/deploy-ios.yml`（main の `meigicho/**` 変更で TestFlight へ自動アップロード、`xcodegen generate` 無し）
- 現状、未再生成で main に入ると `#if canImport(RevenueCat)` が false → `DisabledPurchasesService`、Privacy Manifest も欠落したビルドが**エラー無しで** TestFlight に上がる（plan R2 の認識どおり）。G-PBX（`plan.md` §5.2）は手動 grep で、PR 本文の注意書きに依存している。
- 修正案（workflow を触らずにできる最小の機械ゲート）: **既に pbxproj の Sources に入っている** `meigicho/App/Purchases/RevenueCatPurchasesService.swift` の末尾に
  ```swift
  #if !canImport(RevenueCat)
  #error("RevenueCat が解決されていません。meigicho で `xcodegen generate` → pbxproj / Package.resolved をコミットしてください（docs/plans/store-submission/plan.md §5.2）")
  #endif
  ```
  を置く（新規ファイルは pbxproj 未再生成だとコンパイル対象にならないので、既存ファイルに置くことが肝）。RevenueCat 参照と PrivacyInfo は同じ `xcodegen generate` で入るため、これで間接的に manifest 欠落も止まる。`PurchasesServiceFactory.swift` を変えないので AC-SS-02 も維持される。
  - トレードオフ: Debug でも RevenueCat 未解決だとビルド不可になる（再有効化後はそれが正しい）。採用しない場合は PR 本文の「マージ条件」明記を必須とする。

---

## 軽微 (Nice to Have)

1. **【確定】ログアウト直後の古い configure 呼び出し**: `meigicho/App/MeigichoApp.swift:138-142`。`.task(id: authStore.state)` はキャンセルされても `profileStore.load()` が成功して戻れば（`ProfileStore.load` はキャンセルを見ない — `Packages/Domain/Sources/Domain/ProfileStore.swift:67-76`）、ログアウト後に `configureIfNeeded` が走りうる（profileStore.clear() との順序次第）。既存のテーマ適用と同じ競合だが、今回 SDK の logIn に直結したので `guard !Task.isCancelled, authStore.state == .signedIn else { return }` を `configureIfNeeded` の直前に置くのが安全。
2. **【確定】テストの文言重複**: `PurchasesStoreTests.swift:9` が `PurchasesStore.notReadyMessage`（`PurchasesStore.swift:24`、`@testable` で参照可）を文字列で複製している。参照に置き換えると文言変更時の二重修正が不要。
3. **【確定】`MARKETING_VERSION` が実際には効いていない**: `project.yml:89` で `MARKETING_VERSION: "1"` を移したが、`App/Info.plist:37-38,62-63` の `CFBundleShortVersionString` は `1.0`、`CFBundleVersion` は `1` のリテラル（XcodeGen 既定値）で `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)` を参照していない。移植は値を保存する目的としては正しい（pbxproj と同値を確認）が、「バージョンはここで決まる」と誤読されやすい。申請前に `info.properties` に `CFBundleShortVersionString: $(MARKETING_VERSION)` / `CFBundleVersion: $(CURRENT_PROJECT_VERSION)` を置くか、コメントで「Info.plist はリテラル」と明記するのを推奨（fastlane `increment_build_number` は agvtool 経由で両方を書くので CI は現状でも動く — 要Mac確認）。
4. **【要Mac確認】RevenueCat を起動時ではなくログイン後に configure している**: `RevenueCatPurchasesService.swift:25-35`。ゲスト中・ログイン前は StoreKit のトランザクション監視が無い（Ask to Buy の承認・プロモーション購入・中断購入の完了を拾えない）。既存設計の踏襲でありブロッカーではないが、Xcode コンソールに StoreKit の「transaction listener 無し」警告が出ないかを M 作業で確認。また `Purchases.configure` を MainActor 外（nonisolated async）から呼んでいるので、RC の main-thread 警告が出ないかも併せて確認。
5. **【確定・docs】App Privacy 申告の AdMob 分**: `docs/08-compliance-risk.md:496` は「位置情報 … 収集しない」のまま。Google の Apple App Store data disclosure ガイドでは Mobile Ads SDK が IP 由来の粗い位置情報・製品の操作・広告データ・診断データ等を収集すると案内している。`PrivacyInfo.xcprivacy` 側は SDK 自身の manifest で補われるので問題ないが、**App Store Connect のラベル入力時**に §2.7 をそのまま写すと AdMob 分が漏れる。docs/12 の追記（「AdMob 分は Google のガイドに従う」）で手当て済みなので、§2.7 にも同じ注記を 1 行足すと安全。
6. **【確定】Paywall の未 configure 文言**: `PurchasesStore.swift:24` の「通信環境を確認して…」は、ゲストや `GET /v1/me` 未完了（profile nil で `PaywallView.swift:84-86` が configure しない）でも出る。現状ゲストがペイウォールに到達する経路は少ないので軽微。
7. **【確定】`PaywallView` のリンクボタン実装の重複**: `PaywallView.swift:180-184` の `linkButton` と `LegalLinks.swift:24-28` が同一実装。Paywall は「購入を復元」と同じ行に並べる都合があるので無理に統合しなくてよいが、スタイル変更時は 2 箇所になる点に留意。

---

## 観点別の確認結果

### 1. PurchasesStore の並行性・状態遷移
- 直列化: configure / logOut は `sessionQueue` に「前タスクの完了を待ってから実行」で積まれ、デッドロック・永久待ちの経路は無い（各タスクは自分より前のタスクだけを待つので循環しない。`Task` は呼び出し側キャンセルの影響を受けないため、`.task(id:)` のキャンセルで鎖が切れることもない）。
- 状態破棄は最初の `await` より前（`PurchasesStore.swift:147-149`）で IOS-13 の注意どおり。
- 失敗時リトライ: `requestedUserID = nil`（`:55`）で次回再試行可。ただし中-1 の ABA あり。
- Swift 6 strict concurrency（目視・**要Mac確認**）: `Task { [service] () async -> (any Error)? in ... }` は MainActor 継承の Task で、捕捉は `service`（`Sendable` existential）・`previous`（`Task`）・`UUID` のみ。戻り値 `(any Error)?` も Sendable。型エラーになりそうな箇所は見当たらない。テストの fake は `@unchecked Sendable` で、操作は常に逐次なので実害のある競合は無い（既存 `FakeAuthRepository` 等と同じ平仄）。
- 未 configure ガード: `isAwaitingConfiguration`（`:76-78`）で purchase / restore / reloadOfferings が SDK に触れない。Disabled（`isConfigured == false`）は従来どおり service へ流れ「準備中」文言（回帰テストあり）。

### 2. RevenueCatPurchasesService（**要Mac確認**）
- `Purchases.isConfigured`（static）、`Purchases.shared.logIn(_:) async throws`、`logOut() async throws` はいずれも RevenueCat 4.x 以降の公開 API として存在する認識で、使い方（2 回目以降は logIn、匿名での logOut エラーは握る）も SDK の推奨どおり。
- **注意**: このファイルは RevenueCat 無効化以降 `#if canImport(RevenueCat)` で一度もコンパイルされていない。今回の差分外の既存部分（`fetchOfferings` / `purchase` / `mapEntitlement`、`Package` 型、`result.userCancelled`、`billingIssueDetectedAt`）も含め、`from: 5.14.0` で解決される最新 5.x で Swift 6 strict concurrency のビルドが通るかは Mac で初めて分かる。
- `PurchasesServiceFactory.swift` は差分なし（`git diff main...HEAD --stat` で確認）。キー空 → Disabled フォールバック維持（AC-SS-02）。
- `PurchasesProviding.logOut()` 追加に対し、準拠型は Disabled / RevenueCat / テスト fake の 3 つのみで全て追従済み（grep で確認）。

### 3. project.yml
- `sources` の `path: App` + `excludes` と、ファイル単体 `path: App/PrivacyInfo.xcprivacy` + `buildPhase: resources` は XcodeGen の正しい構文。重複登録にはならない（**生成結果は要Mac確認**: pbxproj に `PrivacyInfo.xcprivacy in Resources` が 1 件だけ、Sources に入っていないこと）。
- RevenueCat の package / dependency は計画どおり（url / `from: 5.14.0`）。
- `CURRENT_PROJECT_VERSION: "6"` / `MARKETING_VERSION: "1"` は pbxproj のターゲット Debug/Release（`project.pbxproj:337,347,364,374`）と同値。軽微-3 参照。
- IOS-7: `ADMOB_APP_ID` は Google 公式テスト ID のまま（`project.yml:58`）、`GADApplicationIdentifier: $(ADMOB_APP_ID)` も維持。RevenueCat は Info.plist キーを要求しない。
- Info.plist は今回変更なし（info.properties も変更なしなので整合）。

### 4. PrivacyInfo.xcprivacy
- 5 種（Email / UserID / OtherUserContent / PurchaseHistory: Linked=true・AppFunctionality、DeviceID: Linked=false・ThirdPartyAdvertising）・全件 Tracking=false・`NSPrivacyTracking=false`・`NSPrivacyTrackingDomains=[]` は `docs/08` §2.7 の表と一致。
- Required Reason API を自分で grep（`UserDefaults|@AppStorage|@SceneStorage|attributesOfItem|attributesOfFileSystem|creationDate|modificationDate|*DateKey|systemUptime|mach_absolute_time|volumeAvailableCapacity|systemFreeSize|statfs|stat(|fstat|getattrlist|activeInputModes|CACurrentMediaTime` をテスト除外で `meigicho/` 全体）→ 該当は UserDefaults 系のみ（`AppEnvironment.swift:234`、`SyncEngine.swift:56,63`、`AuthStore.swift:86,441-444`、`ThemeStore.swift:14,26`、`MembershipFormView.swift:43`）。いずれもアプリ自身の読み書きで `CA92.1` が妥当。宣言漏れなし。
- Sentry / analytics は Swift ソースに存在しない（grep 0 件）ので Diagnostics / ProductInteraction を宣言しないのは正しい。
- トラッキング無し（NPA 固定・ATT 無し、`docs/08` §2.8）と整合。`NSUserTrackingUsageDescription` も無し。

### 5. 規約リンク
- URL リテラルは `meigicho/` 全体で `LegalLinks.swift:7-8` の各 1 箇所のみ（grep 確認、AC-SS-12）。`PaywallView` も参照に置換済み。
- `AccountView.swift:125-129`（ログイン方法の後・ログアウトの前、他の行は無変更）と `SignInView.swift:100-101` から参照（IOS-1 OK）。`SignInSheetView` は `SignInView(reason:)` をラップしているのでシートにも出る。`SignInView` は `ScrollView` 内なのでリンク追加でレイアウトが溢れることは無い（実表示は要Mac/実機の目視）。
- `openURL` で外部ブラウザ（F4-4 準拠）。

### 6. docs / コミットメッセージの正直さ
- STATUS §17 は「実装済み・Mac 検証待ち・未マージ」、§6 は「Mac での `swift test` は未実施」と明記。docs/12 の U2 / U5 / U6 更新は `project.yml`（DEVELOPMENT_TEAM・Release API_BASE_URL）と一致。テスト件数「9 件」も実数と一致。
- コミット 4882d53 / fbe5f6f はいずれも「Linux のため未実施」と明記しており、未検証のビルド成功・テスト緑を主張していない。

### 7. マージ条件と安全弁
- 中-3 のとおり。現状は人のゲートのみ。最低限、PR 本文に G-PBX（`plan.md` §5.2 の 2 行 grep）を「マージ条件」として明記すること。

---

## Mac で必ず確認すべき項目

1. `cd meigicho && xcodegen generate` → `App/Info.plist` の差分が空（AC-SS-11）、pbxproj に `XCRemoteSwiftPackageReference "purchases-ios"` と `PrivacyInfo.xcprivacy in Resources`（Sources には無いこと）（AC-SS-04 / 07）
2. パッケージ解決後 `Package.resolved` に purchases-ios の pin（AC-SS-04）
3. クリーンビルド + `Reachability.swift` / `RevenueCatPurchasesService.swift` を touch した増分ビルドで BUILD SUCCEEDED、`missing a dependency on 'Network'` 警告なし（IOS-12 / AC-SS-03）。**RevenueCatPurchasesService.swift は無効化以来初のコンパイル**なので Swift 6 strict concurrency のエラー有無に特に注意
4. `swift test --package-path meigicho/Packages/Domain` 全緑（AC-SS-15〜18、既存テストの回帰含む）
5. キー空のままシミュレータに install → launch してプロセス生存（IOS-7 / AC-SS-05）、ペイウォールで「課金機能は準備中です…」
6. `.app` 直下に `PrivacyInfo.xcprivacy`、Archive の Privacy Report にアプリ本体・GoogleMobileAds・RevenueCat が出る（AC-SS-08）
7. 設定画面・ログイン画面・ログイン要求シートの規約リンクの表示とタップで Safari が開く（AC-SS-13 / 14）
8. （実キー投入後）ログイン → ログアウト → 別ユーザー / 同ユーザー再ログインで RC ダッシュボードの App User ID が期待どおりに切り替わる。コンソールに RC / StoreKit の警告が無い（軽微-4）

---

## 良かった点

- 「未 configure の `Purchases.shared` に触れない」判定を App 層ではなくテスト可能な Domain の `PurchasesStore` に寄せ、Disabled の既存挙動を回帰テストで固定している。
- `resetSession` で状態破棄を最初の `await` より前に置く、操作を決定順に鎖で直列化する、など IOS-13 を意識した設計とコメントが丁寧（中-1 の比較キーだけが惜しい）。
- `PurchasesServiceFactory` を触らずにフォールバックを維持し、変更範囲を最小化している。
- Required Reason API の調査範囲をローカル SPM パッケージまで広げ、根拠（file:line）を requirements に残している。
- pbxproj を手編集せず、未検証事項・マージ条件をコミットメッセージ・STATUS・docs/12 に正直に書いている。
- URL リテラルの一本化と、AccountView の変更位置をアバター PR と衝突しにくい場所に限定している。

---

# 再レビュー（コミット 58064ff）

- レビュー日: 2026-12-15
- レビュアー: code-reviewer（実装者とは別セッション）
- 対象: `git diff 2f920ae..58064ff`（PurchasesStore.swift / PurchasesStoreTests.swift / RevenueCatPurchasesService.swift / MeigichoApp.swift / feedback_review_patterns.md）
- 環境: Linux（swift / xcodebuild 無し）。**ビルド・テストは未実行**。以下の並行性・検出力の判定はコードを追った目視によるもの

## 再レビュー結果サマリ

- 重大: 0 件
- 中: 0 件（前回の中-1 / 中-2 / 中-3 はすべて解消）
- 軽微/提案: 4 件

## 前回指摘の解消状況

### 中-1 → 解消

- `PurchasesStore.swift:23,45-46,63,166` で、決定（configure / resetSession）ごとに `sessionGeneration` を進め、中断から戻った configure は `sessionGeneration == generation` のときだけ状態を反映する。重複抑止用の `requestedUserID` は残してある（`:39`。コメント `:17-18` で使い分けも明記）。
- ABA を追った結果（configure(A)#1 [gen1] 中断 → reset [gen2] → configure(A)#2 [gen3]。SDK キューは #1 → logOut → #2）:
  - #1 が成功で戻る: `3 != 1` で `:63` を return。`configuredUserID` は `:49` / `:167` で nil のまま → logOut〜#2 完了の間の購入はブロックされる。
  - #1 が失敗で戻る: 同様に return。`requestedUserID = A`（#2 の決定）とエラー文言は書き換えない。#2 成功で `configuredUserID = A`。
- 他の経路:
  - configure(A) 中に configure(B): B が gen を進め `configuredUserID = nil`。A の戻りは無視、B は A の後に SDK へ届き最終状態 B。
  - A→B→A: 3 回目は `requestedUserID(B) != A` なので新しい決定として積まれ、最終状態 A。正しい。
  - 進行中の同一ユーザー重複: `:39-42` で `sessionQueue?.value` を待って返る。SDK 呼び出しは 1 回。
  - offerings 取得中のログアウト / ユーザー切替: `loadOfferings(generation:)`（`:77-90`）が成功・失敗とも世代を確認するので前セッションの結果・文言を反映しない。`reloadOfferings` は現在の世代で呼ぶので通常どおり。
  - resetSession 連打: 各 logOut は前タスクを待つ鎖に積まれるだけ。各タスクは自分より前しか待たないので循環・永久待ちは無い。
- `configuredUserID = nil` を configure 冒頭で行う副作用: `:49` は `:39` の重複ガードを通過した後（＝ requestedUserID と異なる新しい決定のとき）にしか実行されない。既に A で紐付け済みのときの `configureIfNeeded(A)`（Paywall の `.task` など）は `:39` で早期 return するので、purchase が一時ブロックされることは無い。ブロックされるのは「失敗後の再試行」「ログアウト後」「別ユーザー」のみで、いずれも SDK が要求ユーザーに紐付いていない区間なのでブロックが正しい。妥当。

### 中-2 → 解消

- `FakePurchasesService(holdsConfigure: true)`（`PurchasesStoreTests.swift:298-377`）が `CheckedContinuation` で configure を止め、FIFO で再開できる。追加テストは前回提案の 4 ケースすべてに対応（`:150` reset 中断 / `:176` A→B / `:205,210` ABA 成功・失敗 / `:215` 同一ユーザー重複）。
- continuation の安全性（目視）:
  - `heldWaiters` は lock 内で一覧から外してから lock 外で resume（`:342-347`）。`waitForHeldConfigures` は「到達済みなら即 resume、未到達なら登録」のどちらか一方のみ（`:358-363`）。二重 resume の経路なし。
  - `resumeHeldConfigure` は `removeFirst` 済みのものだけを resume し、空なら `XCTFail`（`:369-376`）。
  - 各テストは held な configure をすべて resume しているので、**正しい実装**で未 resume のままハングする経路は無い（`:192`・`:260` の `waitForHeldConfigures(2)` も、2 回目 configure が前段完了後に必ず到達する）。
- Swift 6 隔離（目視・要Mac確認）: テストクラス・`Flag` は `@MainActor`、`Task { await store.configureIfNeeded… }` は MainActor 継承で `store` を同一隔離内で使う。fake は `@unchecked Sendable` で、MainActor 外から触られる `recordedEvents` / 待ち行列は `NSLock` で保護（`NSLock.withLock` は `NetworkingTests/ApiClientRefreshTests.swift:386` 等に前例あり、Domain は iOS 17 / macOS 14）。`notReadyMessage` を MainActor の計算プロパティにして nonisolated な初期化文脈から MainActor static を参照しない配慮も正しい（`:9-10`）。
- 検出力（改悪 → 落ちるテスト。目視追跡）:
  - `PurchasesStore.swift:52` の `await previous?.value` を外す → configure(B) が即 SDK へ届き `:187` が `[a, b]` で失敗。ABA の `:255` も失敗。
  - `:172` の `await previous?.value` を外す → logOut が即届き `:160` / `:255` が失敗。
  - `:63` の世代ガードを外す → ABA 成功版 `:264`（configuredUserID が A）、ABA 失敗版 `:265`（エラー文言）、A→B の `:191` が失敗。
  - 世代比較を前回のユーザー ID 比較に戻す → ABA 成功版 `:264` が失敗（中-1 の回帰を検出できる）。
  - `:166` の世代インクリメントを外す → `:167` / ABA が失敗。
  - `:39-42` の重複ガードで待たずに即 return → `:228` が失敗。
- 以上より、前回「9 件すべて緑のまま」だった改悪はすべて検出される。

### 中-3 → 解消

- `RevenueCatPurchasesService.swift` の構造は `#if canImport(RevenueCat)`（`:1`）〜 `#endif`（`:102`）の後に独立した `#if !canImport(RevenueCat) #error … #endif`（`:107-109`）。2 ブロックは排他で、RevenueCat 解決済みのビルドでは `#error` は評価されない。
- このファイルが Sources に入っているのは pbxproj の Meigicho アプリターゲットのみ（`project.pbxproj:16,257`。PBXBuildFile は 1 件）。`project.yml` のアプリ以外のターゲットや `Packages/*`（SPM、`swift test`）はこのファイルをコンパイルしないので影響なし。
- 前回の肝（新規ファイルではなく既に pbxproj に入っている既存ファイルに置く）も満たしている。`PurchasesServiceFactory.swift` は無変更なので、キー空 → Disabled フォールバック（AC-SS-02）は RevenueCat リンク済みでも維持される。

### 軽微修正の妥当性

- `MeigichoApp.swift:142-143` の `guard !Task.isCancelled`: guard と `configureIfNeeded` の同期部分（世代を進めるところまで）の間に suspension point が無いので、ログアウトで `.task(id:)` がキャンセルされた後の古い logIn を止められる。キャンセル前に configure が始まっていれば、後から来る `resetSession` が世代を進め logOut を後ろに積むので安全。妥当。
- テスト文言は `PurchasesStore.notReadyMessage` 参照に置換（`PurchasesStoreTests.swift:10`）。妥当。
- `feedback_review_patterns.md` IOS-13 への世代番号の追記は 1 行追記の方針どおり。

## 新規指摘

### 重大 / 中

なし。

### 軽微 (Nice to Have)

1. **【確定】改悪時にテストが「失敗」ではなく「ハング」する経路がある**: XCTest には既定のタイムアウトが無い。例えば `PurchasesStore.swift:39` の重複ガード自体を消すと、`testConfigureSameUserWhileInFlightCallsServiceOnceAndWaits` の 2 回目 configure が held のまま再開されず `await second.value`（`PurchasesStoreTests.swift:232`）で止まる。正しい実装ではハングしないので必須ではないが、CI 化するときは test plan のタイムアウト（`executionTimeAllowance`）か、`waitForHeldConfigures` / `.value` 待ちにタイムアウト付きのラッパーを入れると切り分けが楽。
2. **【確定・docs】STATUS のテスト件数が古い**: `docs/plans/STATUS.md:193` は「`PurchasesStoreTests` 9件」のまま。実数は 14 件。
3. **【確定・docs】plan の D2 / R2 の記述が安全弁導入前のまま**: `plan.md:31`（「CI はこれを検出しない … 黙ってビルドが通る」）と `:401`。`#error` により「未再生成だとビルドが失敗する」に変わったので 1 行更新しておくと、後から読む人が G-PBX を唯一のゲートと誤解しない。あわせて、**このブランチは Mac で pbxproj を再生成・コミットするまでビルドできない**（意図どおり）ことを PR 本文に書いておくこと。
4. **【提案】重複呼び出し側の戻りと状態反映の順序**: `:41` の重複呼び出しは「SDK 操作の完了」を待って返るが、`configuredUserID = userID`（`:69`）と offerings 反映は元の呼び出し側の継続で行われるため、MainActor 上の再開順しだいで重複側が一瞬早く戻りうる。現状の呼び出し元（`PaywallView.swift:84-86`）は戻り値に依存せずユーザー操作を待つだけなので実害なし。コメント `:40`「完了を待ってから返す」は「SDK 操作の完了」と読める表現にしておくと誤用を防げる。

## 重大ゼロ判定

**重大ゼロ・中ゼロ。** コード面では PR 作成可。ただし前回どおり、**Mac で `xcodegen generate` した pbxproj / Package.resolved をコミットし G-PBX（`plan.md` §5.2）を満たすまでマージ不可**（今回の `#error` により、満たさないとビルド自体が通らない）。

## Mac で追加確認すべき項目（前回の一覧に加えて）

1. **現在の pbxproj のまま**ビルドすると `RevenueCatPurchasesService.swift` の `#error` で**失敗する**こと（安全弁が効く確認）→ `xcodegen generate` 後は BUILD SUCCEEDED になり `#error` が出ないこと。
2. `swift test --package-path meigicho/Packages/Domain --filter PurchasesStoreTests` が全緑で、**ハングせずに終わる**こと。並行系テストはスケジューリング依存の `settle()` を使うので、`--repeat` 相当（`for i in $(seq 20); do swift test --filter PurchasesStoreTests || break; done`）で数十回回してフレークが無いこと。
3. Swift 6 strict concurrency で `PurchasesStoreTests.swift` の fake（`withCheckedContinuation` 内の `lock.withLock`、`@unchecked Sendable`）と `Task { … }` 捕捉に警告・エラーが出ないこと。
4. （実キー投入後）ログイン直後にすぐログアウト → 同じアカウントで再ログイン、を低速回線（Network Link Conditioner）で行い、RC ダッシュボードの App User ID が匿名 ID にならず当該ユーザーになること、ペイウォールで購入が「準備できませんでした」→ 紐付け完了後に可能になること。
