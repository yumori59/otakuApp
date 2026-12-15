# plan — store-submission（初回 App Store 申請に向けたコード変更）

前提: `requirements.md`（要件・現状把握 S1〜S18・AC 一覧）を先に読むこと。未確定事項は `questions-requirements.md`（Q1〜Q7）。
**Q1 回答前に T3 に着手しない。** その他の Q は Default を仮定して着手してよい（回答で変わる箇所は各タスクに記載）。

起票: 2026-12-14（aidlc-planner）。作業ブランチ: `claude/keen-thompson-8sqq7t`。

---

## 1. ゴール

初回 App Store 申請（課金・広告込み）に必要な **リポジトリ内のコード/設定/ドキュメント変更**を揃える:

1. RevenueCat SPM 依存の再有効化（キー空なら Disabled フォールバックのまま）
2. アプリ本体の `PrivacyInfo.xcprivacy`
3. `SKAdNetworkItems`（Google 公式リスト。値はユーザー提供）
4. 設定画面（+ ゲストのログイン画面）に利用規約・プライバシーポリシーへのリンク、URL 定数の一本化
5. docs（12 / STATUS / 09 / 08 §2.7）を現状に合わせる

条件付き: T1b（Q4: 実キー投入時のクラッシュ経路を塞ぐ）、T6（Q5: Sign in with Apple entitlements）。

API 契約変更なし。BE・Prisma・アバター（PR #28）は触らない。

---

## 2. 設計判断（採用案と却下案）

| # | 論点 | 採用 | 却下案と理由 |
|---|---|---|---|
| D1 | `project.pbxproj` / `Package.resolved` の再生成 | **実装者（Linux）は `project.yml` と `App/Info.plist` まで。pbxproj と Package.resolved はユーザーが Mac で `xcodegen generate` + パッケージ解決して同じブランチにコミット**（§6 M-1〜M-3） | (a) pbxproj を手編集 → XcodeGen の決定的 ID とずれて次回再生成で大量 churn、検証手段も無い。(b) CI に `xcodegen generate` を足す → Fastfile/workflow 変更でスコープ外、かつ既存ドリフト（S15）が CI で黙って消える |
| D2 | 未再生成のまま main に入った場合の検出 | **Linux でも実行できる grep ゲート**（§5 G-PBX）を設け、pbxproj に RevenueCat 参照と `PrivacyInfo.xcprivacy in Resources` が無ければ「マージ不可」とする。CI はこれを検出しない（`canImport(RevenueCat)` が false になり Disabled で**黙って**ビルドが通る・manifest も黙って欠ける）ため、人のゲートで止める | 何もしない → TestFlight に課金無し・manifest 無しのビルドがエラー無しで上がる |
| D3 | `SKAdNetworkItems` の置き場 | **`project.yml` の `info.properties`**（正）+ `App/Info.plist` を手で同内容に（Mac の再生成で差分ゼロを確認） | Info.plist だけ編集 → `xcodegen generate` で消える（S6） |
| D4 | `PrivacyInfo.xcprivacy` のバンドル方法 | `sources` を `- path: App` + `excludes: [PrivacyInfo.xcprivacy]` と `- path: App/PrivacyInfo.xcprivacy` + `buildPhase: resources` に分けて**明示**する | `- App` のまま XcodeGen の既定ビルドフェーズ判定に任せる → XcodeGen のバージョン次第で Resources に入らない可能性を排除できない（Mac 側の XcodeGen バージョン未確認）。明示すれば結果が決定的 |
| D5 | 規約 URL 定数の置き場 | **`Features/Sources/Features/Account/LegalLinks.swift`**（`enum LegalLinks { static let terms / privacy }`、internal）。`PaywallView` の private static を削除して参照替え | Domain / Core に置く → 利用者は Features だけで、パッケージ公開 API を増やす理由が無い。Info.plist 設定値化 → 環境で変わる値ではない |
| D6 | リンク UI の共通化 | `LegalLinks.swift` に小さな `LegalLinksSection`（View）も置き、`AccountView` と `SignInView` で共用。見た目は `PaywallView` の `linkButton`（caption / `DS.Gray.g600`）と揃えた `Button` + `openURL` | `Link` を直接 2 箇所に書く → 文言・スタイルが 2 箇所に分散する |
| D7 | T1b の振る舞いの置き場 | **判定は Domain `PurchasesStore`（`swift test` 可能）**、SDK 呼び分けは App の `RevenueCatPurchasesService`（テスト不可・Mac で手動確認） | App 層だけで直す → テストできない（`01-aidlc.md` iOS 例外: 振る舞いは Domain に寄せる） |
| D8 | Privacy Manifest のデータ種別 | Q2 Default: 実装済みの 5 種のみ宣言 + `docs/08` §2.7 に未導入注記 | §2.7 全行 → Sentry / analytics が未導入なのに申告 |

---

## 3. 影響範囲（層チェックリスト）

| 層 | 影響 |
|---|---|
| DB / BE / API 契約 | **なし** |
| iOS project | `meigicho/project.yml`（packages・dependencies・sources・info.properties・settings・entitlements）、`meigicho/App/Info.plist`（手同期）。**Mac 生成物**: `Meigicho.xcodeproj/project.pbxproj`、`project.xcworkspace/xcshareddata/swiftpm/Package.resolved` |
| iOS App | 新規 `App/PrivacyInfo.xcprivacy`、（T6）新規 `App/Meigicho.entitlements`、改修 `App/Purchases/RevenueCatPurchasesService.swift`（コメント / T1b）、（T1b）`App/Purchases/DisabledPurchasesService.swift`・`App/MeigichoApp.swift:116` |
| iOS Domain | （T1b）`Sources/Domain/Purchases/PurchasesTypes.swift`（protocol に `logOut()`）、`Sources/Domain/Stores/PurchasesStore.swift`、新規 `Tests/DomainTests/PurchasesStoreTests.swift` |
| iOS Features | 新規 `Account/LegalLinks.swift`、改修 `Monetization/PaywallView.swift`・`Account/AccountView.swift`・`Account/SignInView.swift` |
| docs | `docs/12-app-store-release.md`、`docs/plans/STATUS.md`、`docs/09-roadmap.md`（0-18 に 1 行リンク）、`docs/08-compliance-risk.md` §2.7（Q2） |

---

## 4. タスク分解

### T1 — RevenueCat 再有効化（設定のみ・テスト不要）【担当: swift-developer（sonnet）】

対象ファイル: `meigicho/project.yml`、`meigicho/App/Purchases/RevenueCatPurchasesService.swift`（**コメントのみ**。T1b 採用時は T1b がこのファイルを持つので T1 はコメント変更を T1b に譲る）

1. `project.yml:26-31` の `RevenueCat` パッケージ（`url: https://github.com/RevenueCat/purchases-ios` / `from: 5.14.0`）をコメント解除。直上の「一時無効化中」コメントを「2026-12-14 再有効化（初回リリースに課金を含める）。`Network` 名衝突は `Networking` 改名で解消済み（IOS-12）」に置換
2. `project.yml:104-106` の target dependency `- package: RevenueCat / product: RevenueCat` をコメント解除、コメント更新
3. `REVENUECAT_API_KEY: ""` は**空のまま**。直上に「空なら `PurchasesServiceFactory` が `DisabledPurchasesService` を返す。値は RevenueCat の Public App-Specific SDK Key（`appl_...`）— ユーザー作業 U-RC4」のコメントを追加
4. （Q7 Default）`targets.Meigicho.settings.base` に `CURRENT_PROJECT_VERSION: "6"` と `MARKETING_VERSION: "1"` を追加（pbxproj の現値と同値。値を変えない。コメントで「pbxproj にしか無かった値を移した / CI は fastlane が build 番号を上書き」）
5. `RevenueCatPurchasesService.swift:6-11` のヘッダコメントを「キーが空なら Factory が Disabled を返す。SDK 依存は `project.yml` で有効」に更新
6. `PurchasesServiceFactory.swift` は**変更しない**（AC-SS-02）

受入基準: AC-SS-01 / 02（Linux）、AC-SS-03 / 04 / 05（Mac — §6）

### T1b —（Q4 Default で採用）未 configure の SDK アクセス防止【担当: swift-developer（**opus 推奨**: 課金・セッション切替）】

対象ファイル: `Domain/Sources/Domain/Purchases/PurchasesTypes.swift`、`Domain/Sources/Domain/Stores/PurchasesStore.swift`、新規 `Domain/Tests/DomainTests/PurchasesStoreTests.swift`、`App/Purchases/RevenueCatPurchasesService.swift`、`App/Purchases/DisabledPurchasesService.swift`、`App/MeigichoApp.swift`（`:116` の 1 行のみ）

**Red（先に書く）** — `PurchasesStoreTests.swift` に fake `PurchasesProviding`（呼び出し回数を記録する actor / `@unchecked Sendable` クラス）を作り:

| AC | テスト |
|---|---|
| AC-SS-15 | `isConfigured == true` の fake で `configureIfNeeded` を**呼ばずに** `purchase(plan:profile:)` → fake の `purchase` 呼び出し 0 回、戻り値 false、`errorMessage == "購入情報を準備できませんでした。通信環境を確認してもう一度お試しください"`。`restore` も同様 |
| AC-SS-16 | `configureIfNeeded(userID:)` 後の `purchase` / `restore` は fake を 1 回呼ぶ |
| AC-SS-17 | `resetSession()`（async 化）で fake の `logOut()` が 1 回呼ばれ、その後 `purchase` は再び 0 回（未 configure 扱い） |
| AC-SS-18 | 同一 userID で `configureIfNeeded` を 2 回 → fake `configure` は 1 回。別 userID → 2 回目も呼ぶ |
| （回帰） | `isConfigured == false`（Disabled 相当）の fake では従来どおり `purchase` を呼び、fake の投げた `AppError.unknown(code:"PURCHASES_NOT_CONFIGURED", message:"課金機能は準備中です…")` のメッセージが `errorMessage` に出る |

**Green**:
1. `PurchasesProviding` に `func logOut() async` を追加。`DisabledPurchasesService` は no-op
2. `PurchasesStore.purchase` / `restore` の先頭: `if service.isConfigured && configuredUserID == nil { errorMessage = <上記文言>; return false }`（`isBusy` 操作より前）
3. `PurchasesStore.resetSession()` を `async` にし `configuredUserID = nil` → `await service.logOut()` → `clearMessages()`。`App/MeigichoApp.swift:116` を `await purchasesStore.resetSession()` に（`.task` 内なので await 可）
4. `RevenueCatPurchasesService.configure`: `if Purchases.isConfigured { _ = try await Purchases.shared.logIn(id) } else { Purchases.logLevel = .warn; Purchases.configure(withAPIKey:appUserID:) }`。`logOut`: `guard Purchases.isConfigured else { return }; _ = try? await Purchases.shared.logOut()`（匿名ユーザー時のエラーは無視）
5. ヘッダコメント更新（T1 の 5 を兼ねる）

受入基準: AC-SS-15〜18（**Domain `swift test` は Mac のみ実行可**。Linux では書くだけで、緑を主張しない）

### T2 — PrivacyInfo.xcprivacy【担当: swift-developer（sonnet）】

対象ファイル: 新規 `meigicho/App/PrivacyInfo.xcprivacy`、`meigicho/project.yml`（`targets.Meigicho.sources`）

1. 着手前に Required Reason API を再 grep して S10 から増えていないことを確認し、結果を報告に貼る:
   ```bash
   cd /home/user/otakuApp/meigicho
   grep -rnE "UserDefaults|@AppStorage|NSUbiquitousKeyValueStore" --include=*.swift App Packages/*/Sources
   grep -rnE "creationDate|modificationDate|contentModificationDate|FileAttributeKey|URLResourceKey|getattrlist|fstat|\bstat\(" --include=*.swift App Packages/*/Sources
   grep -rnE "systemUptime|mach_absolute_time|kern\.boottime" --include=*.swift App Packages/*/Sources
   grep -rnE "volumeAvailableCapacity|systemFreeSize|NSFileSystemFree|statfs" --include=*.swift App Packages/*/Sources
   grep -rnE "activeInputModes|UITextInputMode" --include=*.swift App Packages/*/Sources
   ```
   UserDefaults 以外がヒットしたら**宣言を足さずに停止して報告**（理由コードの選定は計画側で確定する）
2. `PrivacyInfo.xcprivacy`（XML plist）の内容 — **キーと値はこのとおり**:
   - `NSPrivacyTracking` = `false`
   - `NSPrivacyTrackingDomains` = `[]`
   - `NSPrivacyCollectedDataTypes`（各要素は `NSPrivacyCollectedDataType` / `NSPrivacyCollectedDataTypeLinked` / `NSPrivacyCollectedDataTypeTracking` / `NSPrivacyCollectedDataTypePurposes`）:

     | Type | Linked | Tracking | Purposes |
     |---|---|---|---|
     | `NSPrivacyCollectedDataTypeEmailAddress` | true | false | `NSPrivacyCollectedDataTypePurposeAppFunctionality` |
     | `NSPrivacyCollectedDataTypeUserID` | true | false | `NSPrivacyCollectedDataTypePurposeAppFunctionality` |
     | `NSPrivacyCollectedDataTypeOtherUserContent` | true | false | `NSPrivacyCollectedDataTypePurposeAppFunctionality` |
     | `NSPrivacyCollectedDataTypePurchaseHistory` | true | false | `NSPrivacyCollectedDataTypePurposeAppFunctionality` |
     | `NSPrivacyCollectedDataTypeDeviceID` | false | false | `NSPrivacyCollectedDataTypePurposeThirdPartyAdvertising` |

     （Q2 が (b) になった場合は `NSPrivacyCollectedDataTypeProductInteraction`〔Linked true / Analytics, AppFunctionality〕、`NSPrivacyCollectedDataTypeCrashData`・`NSPrivacyCollectedDataTypePerformanceData`〔Linked false / AppFunctionality〕を追加）
   - `NSPrivacyAccessedAPITypes` = `[{ NSPrivacyAccessedAPIType: NSPrivacyAccessedAPICategoryUserDefaults, NSPrivacyAccessedAPITypeReasons: [CA92.1] }]`
3. `project.yml` の `targets.Meigicho.sources` を D4 の形に変更:
   ```yaml
   sources:
     - path: App
       excludes:
         - PrivacyInfo.xcprivacy
     - path: App/PrivacyInfo.xcprivacy
       buildPhase: resources
   ```
   （T6 で entitlements を足す場合、`.entitlements` は XcodeGen がビルドフェーズに入れないので excludes 不要）

受入基準: AC-SS-06（Linux）、AC-SS-07 / 08（Mac）

### T3 — SKAdNetworkItems（**Q1 回答待ち**）【担当: swift-developer（sonnet）】

対象ファイル: `meigicho/project.yml`（`info.properties`）、`meigicho/App/Info.plist`

1. `info.properties` に追加（`NSUserNotificationsUsageDescription` の後）。**ID は Q1 の `[Answer]` に貼られた値を一字一句そのまま、順序も維持**。値が無ければ着手しない:
   ```yaml
   # AdMob のアトリビューション用（docs/08 §2.8。トラッキング申告には影響しない）。
   # 値は Google 公式リスト（Q1 回答・取得日を併記）。更新時は公式ページから丸ごと差し替える
   SKAdNetworkItems:
     - SKAdNetworkIdentifier: <Q1 の値>
   ```
2. `App/Info.plist` に同内容を XcodeGen 出力形式（キーはアルファベット順。`REVENUECAT_API_KEY` と `UIBackgroundModes` の間、タブインデント）で追記
3. `NSUserTrackingUsageDescription` を足さない

受入基準: AC-SS-09 / 10（Linux）、AC-SS-11（Mac）

### T4 — 規約・ポリシーリンク【担当: swift-developer（sonnet）】

対象ファイル: 新規 `Features/Sources/Features/Account/LegalLinks.swift`、`Features/Monetization/PaywallView.swift`、`Features/Account/AccountView.swift`、`Features/Account/SignInView.swift`

1. `LegalLinks.swift`:
   - `enum LegalLinks { static let terms = URL(string: "https://meigicho.app/terms")!; static let privacy = URL(string: "https://meigicho.app/privacy")! }`（**URL リテラルはここだけ**）
   - `struct LegalLinksSection: View` — 「利用規約」「プライバシーポリシー」の 2 ボタン。`@Environment(\.openURL)` で開く。スタイルは `PaywallView.swift:183-187` の `linkButton` と同じ（`DSFont.caption` / `DS.Gray.g600`）
2. `PaywallView.swift:17-18` の private static を削除し、`:66-67` を `LegalLinks.terms` / `LegalLinks.privacy` に置換（表示は変えない）
3. `AccountView.swift`: `authProvidersCard`（`:122-123`）の直後、ログアウトボタン（`:125`）の前に `SectionHeader("規約とポリシー")` + `FormCard` 風の行で 2 リンク（または `LegalLinksSection`）。**それ以外の行は触らない**（アバター PR と衝突させない — N7）
4. （Q3 Default）`SignInView.swift` の `VStack` 末尾（`:102` 付近の `.padding(.bottom, 24)` の内側最下部）に `LegalLinksSection()` を中央寄せで配置。`reason` 有無どちらでも出す
5. 振る舞いロジックは無い（定数と配線のみ）ためテスト不要

受入基準: AC-SS-12（Linux）、AC-SS-13 / 14（Mac/実機・手動）

### T5 — docs 更新【担当: swift-developer か オーケストレーター（docs のみ）】

T1〜T4（・T6）の実装と §6 の Mac 検証結果が出てから書く（検証済みかどうかを正しく書くため）。

1. `docs/12-app-store-release.md`
   - 冒頭の「2026-08-07 時点」を更新日に、§1 表: U2 → 設定済み（`LK3WH7HBCH`）、U5 → Release `API_BASE_URL` は実 URL（`project.yml:90`）・本番デプロイ済み、U6 → 再有効化済み（キーはユーザー作業）、U3 → Q5 の結果、新規行: Privacy Manifest（済）/ SKAdNetwork（Q1 の結果）/ 規約リンク（済・公開ページはユーザー作業）
   - §3 の「`DEVELOPMENT_TEAM` を設定する」手順を「設定済み。変更時のみ」に
   - §6・§6.4 の「ダミー値」記述を削除
   - §7 を T1-4 の結果（`project.yml` に移した）に合わせる
   - §8 に「TestFlight へは `main` の `meigicho/**` 変更マージで `deploy-ios.yml` → `fastlane beta` が自動アップロード（審査提出は手動）」を追記。**CI は `xcodegen generate` しないので、`project.yml` 変更時は Mac で再生成した pbxproj をコミットすること**を明記
   - §5 の App Privacy 表を `docs/08` §2.7（F5-4 後）と一致させる（現状 §5 は「氏名」「広告データ」行があり §2.7 と不一致）。AdMob 分の申告は Google の「Apple App Store data disclosure」ガイドに従う旨を追記
2. `docs/plans/STATUS.md`: 「最終更新」日付、§3「RevenueCat の一時無効化」を「2026-12-14 再有効化（`docs/plans/store-submission/`）」に書き換え（経緯は 1〜2 行残す）、§6「iOS 課金の現状」更新、§16 を「✅ 完了・main マージ済み（PR #27、review 重大 0）」、§17 として本計画を追記、「全体像」に 1 行
3. `docs/09-roadmap.md` 0-18 の内容欄末尾に「コード側の準備は `docs/plans/store-submission/`」を追記（工数・新規行は変えない）
4. （Q2 Default）`docs/08-compliance-risk.md` §2.7: 「使用状況データ > 製品の操作」「診断 > クラッシュ/パフォーマンス」行に「**未導入**（導入時に Privacy Manifest と App Privacy に追加）」、ユーザーIDの由来「Supabase Auth」→「NestJS 発行のユーザー UUID」

受入基準: AC-SS-19

### T6 —（Q5 Default で採用）Sign in with Apple entitlements【担当: swift-developer（sonnet）】

対象ファイル: 新規 `meigicho/App/Meigicho.entitlements`、`meigicho/project.yml`

1. `Meigicho.entitlements`: `com.apple.developer.applesignin` = `["Default"]`
2. `project.yml` の `targets.Meigicho` に `entitlements: { path: App/Meigicho.entitlements }`（XcodeGen が `CODE_SIGN_ENTITLEMENTS` を設定）。properties を書くと XcodeGen がファイルを上書き生成するので、`properties` で同値を書くか、ファイルのみ置くかは実装者が XcodeGen の仕様に合わせて選び、**どちらでもファイル内容が上記と一致すること**
3. PR 説明に「**ユーザー作業 U-SIWA 完了まで main にマージしない**」と明記

受入基準: AC-SS-20（Linux）、AC-SS-21（ユーザー・実機）

---

## 5. 受入基準 → 検証（この環境で実行可/不可）

この環境: Linux。`swift` / `xcodebuild` / `xcodegen` / `plutil` **なし**、`python3`（`plistlib`・`yaml`）あり（requirements S17）。

### 5.1 実装者が Linux で実行する検証（必須・報告に結果を貼る）

```bash
cd /home/user/otakuApp/meigicho

# AC-SS-01 / 09 / 10 / 20: project.yml の構造
python3 - <<'PY'
import yaml
y = yaml.safe_load(open('project.yml'))
assert y['packages']['RevenueCat']['url'] == 'https://github.com/RevenueCat/purchases-ios'
assert y['packages']['RevenueCat']['from'] == '5.14.0'
t = y['targets']['Meigicho']
assert {'package': 'RevenueCat', 'product': 'RevenueCat'} in t['dependencies']
props = t['info']['properties']
assert 'NSUserTrackingUsageDescription' not in props
print('SKAdNetworkItems' in props, props.get('SKAdNetworkItems'))
print(t['sources'], t.get('entitlements'))
print('OK project.yml')
PY

# AC-SS-06 / 09 / 10 / 20: plist の構文と中身（plutil の代替）
python3 - <<'PY'
import plistlib
p = plistlib.load(open('App/PrivacyInfo.xcprivacy','rb'))
assert p['NSPrivacyTracking'] is False and p['NSPrivacyTrackingDomains'] == []
types = {d['NSPrivacyCollectedDataType']: d for d in p['NSPrivacyCollectedDataTypes']}
assert set(types) == {'NSPrivacyCollectedDataTypeEmailAddress','NSPrivacyCollectedDataTypeUserID',
  'NSPrivacyCollectedDataTypeOtherUserContent','NSPrivacyCollectedDataTypePurchaseHistory',
  'NSPrivacyCollectedDataTypeDeviceID'}
assert all(d['NSPrivacyCollectedDataTypeTracking'] is False for d in types.values())
assert p['NSPrivacyAccessedAPITypes'] == [{'NSPrivacyAccessedAPIType':'NSPrivacyAccessedAPICategoryUserDefaults','NSPrivacyAccessedAPITypeReasons':['CA92.1']}]
info = plistlib.load(open('App/Info.plist','rb'))
assert 'NSUserTrackingUsageDescription' not in info
assert info['GADApplicationIdentifier'] == '$(ADMOB_APP_ID)'   # IOS-7: 消さない
print(info.get('SKAdNetworkItems'))
print('OK plists')
PY

# AC-SS-02: Factory 無変更
git diff --exit-code main -- App/Purchases/PurchasesServiceFactory.swift

# AC-SS-12: URL リテラルは各 1 箇所
grep -rn "meigicho.app/terms" --include=*.swift . | wc -l     # => 1
grep -rn "meigicho.app/privacy" --include=*.swift . | wc -l   # => 1

# IOS-7: ADMOB_APP_ID がテスト ID のまま
grep -n "ADMOB_APP_ID: ca-app-pub-3940256099942544~1458002511" project.yml
```

### 5.2 G-PBX: マージ前ゲート（Mac 生成物のコミット確認。Linux で実行可）

Mac 作業（§6 M-1〜M-3）でコミットされた後に、誰でも Linux で確認できる:

```bash
cd /home/user/otakuApp/meigicho
grep -c 'XCRemoteSwiftPackageReference "purchases-ios"' Meigicho.xcodeproj/project.pbxproj     # >= 1
grep -c 'PrivacyInfo.xcprivacy in Resources' Meigicho.xcodeproj/project.pbxproj                  # >= 1
grep -c '"identity" : "purchases-ios"' Meigicho.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved  # >= 1
# T6 採用時
grep -c 'CODE_SIGN_ENTITLEMENTS = App/Meigicho.entitlements' Meigicho.xcodeproj/project.pbxproj  # >= 1
```

**どれかが 0 ならマージ不可**（D2: CI は黙って課金無し・manifest 無しでビルドを通してしまう）。

### 5.3 この環境では実行不能（Mac / CI / 実機）— 実装者は「未実施」と報告する

| 検証 | AC | 誰が |
|---|---|---|
| `xcodegen generate` / パッケージ解決 / ビルド / Domain・Core・Networking `swift test` | AC-SS-03,04,07,11,15〜18 | ユーザー（Mac） |
| シミュレータ install → launch 生存（IOS-7） | AC-SS-05 | ユーザー（Mac） |
| Archive → Privacy Report | AC-SS-08 | ユーザー（Mac） |
| 画面上のリンク動作 | AC-SS-13,14 | ユーザー（Mac/実機） |
| CI `deploy-ios.yml` の Release ビルド成功・TestFlight 処理完了・ITMS-91xxx（Privacy 関連）警告メールが無い | — | CI + ユーザー |
| TestFlight で Sign in with Apple | AC-SS-21 | ユーザー（実機） |

---

## 6. Mac での検証手順（ユーザー作業。順番どおり）

| # | 手順 | 期待結果 |
|---|---|---|
| M-0 | **変更前の `main`** で `cd meigicho && xcodegen generate && git status` | 差分なし。差分があれば既存ドリフト。内容を確認して報告（Q7 で既知の `CURRENT_PROJECT_VERSION`/`MARKETING_VERSION` が消える差分は想定内）。確認後 `git checkout -- .` で戻す |
| M-1 | 作業ブランチで `cd meigicho && xcodegen generate` | `App/Info.plist` の `git diff` が空（AC-SS-11。差分があれば手同期のズレ → 生成結果を正としてコミット）、pbxproj に RevenueCat・PrivacyInfo（・entitlements）が増える |
| M-2 | Xcode で `Meigicho.xcodeproj` を開き *File > Packages > Resolve Package Versions*（または `xcodebuild -resolvePackageDependencies -project meigicho/Meigicho.xcodeproj -scheme Meigicho`） | `Package.resolved` に `purchases-ios` が追加される（5.14.0 以上） |
| M-3 | pbxproj・Package.resolved・（Info.plist）を作業ブランチにコミット | §5.2 G-PBX が全て ≥1 |
| M-4 | **クリーンビルド**: `rm -rf /tmp/meigicho-build && xcodebuild -project meigicho/Meigicho.xcodeproj -scheme Meigicho -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/meigicho-build CODE_SIGNING_ALLOWED=NO build 2>&1 \| tee /tmp/clean.log` | `BUILD SUCCEEDED`。`grep -i "missing a dependency on 'Network'" /tmp/clean.log` が 0 件 |
| M-5 | **増分ビルド（IOS-12）**: `touch meigicho/Packages/DataStore/Sources/DataStore/Sync/Reachability.swift meigicho/App/Purchases/RevenueCatPurchasesService.swift meigicho/Packages/Networking/Sources/Networking/*.swift` → M-4 と同じコマンド（`rm -rf` なし）を **2 回** | 2 回とも `BUILD SUCCEEDED`、`cannot find type 'NWPathMonitor'` / `missing a dependency on 'Network'` が 0 件 |
| M-6 | `.app` 内容確認: `ls /tmp/meigicho-build/Build/Products/Debug-iphonesimulator/Meigicho.app/PrivacyInfo.xcprivacy` | 存在する（AC-SS-07） |
| M-7 | `swift test --package-path meigicho/Packages/Domain`（Core・Networking も） | 全緑。T1b 採用時は `PurchasesStoreTests` を含む（AC-SS-15〜18） |
| M-8 | シミュレータに install → launch（IOS-7）。キーは全て空のまま | 起動してプロセス生存。ログイン → 設定 → Plus → ペイウォールの「購入」で「課金機能は準備中です…」（AC-SS-05） |
| M-9 | 設定画面（ログイン済み）とログイン画面（ゲスト）の「利用規約」「プライバシーポリシー」をタップ | Safari で `https://meigicho.app/terms` / `/privacy` が開く（公開前は 404 でも可。URL が正しいこと）（AC-SS-13/14） |
| M-10 | *Product > Archive* → Organizer で *Generate Privacy Report* | アプリ本体 + GoogleMobileAds + RevenueCat の manifest が集約される（AC-SS-08） |
| M-11 | main マージ後、`deploy-ios.yml` の成功と TestFlight 処理完了を確認。Apple から Privacy 関連の警告メール（ITMS-91053 等）が来ないこと | `docs/08` §3.5 |

---

## 7. ユーザー作業一覧（エージェントは触れない / 用意できない）

| # | 作業 | 必要タイミング | 参照 |
|---|---|---|---|
| U-Q | `questions-requirements.md` Q1〜Q7 への回答（**特に Q1: SKAdNetwork 公式リスト**） | T3 着手前 | — |
| U-MAC | §6 M-0〜M-11（xcodegen 再生成・パッケージ解決・ビルド・テスト・起動確認・Privacy Report）と生成物のコミット | マージ前 | §6 |
| U-RC1 | App Store Connect: 有料 App 契約（Paid Apps Agreement）・銀行・税務情報 | IAP 審査前 | — |
| U-RC2 | App Store Connect: サブスクグループ `meigicho_plus`、`com.meigicho.plus.monthly`（¥350）/ `com.meigicho.plus.yearly`（¥2,800）、審査用スクリーンショット・説明 | 申請前 | `docs/07` §9.1、`docs/08` §3.2 |
| U-RC3 | RevenueCat: プロジェクト/アプリ作成、App Store Connect の In-App Purchase Key 登録、Entitlement `plus`、Offering `default`（`$rc_monthly` / `$rc_annual`）、Webhook `https://<Cloud Run URL>/v1/webhooks/revenuecat` + Authorization（BE の `REVENUECAT_WEBHOOK_SECRET` と同値。Secret Manager `revenuecat-webhook-secret`） | 申請前 | `docs/07` §9.2、`infra/terraform/secrets.tf:13` |
| U-RC4 | `project.yml` の `REVENUECAT_API_KEY` に Public SDK Key（`appl_...`）を設定 → `xcodegen generate` → pbxproj コミット（Q6） | 申請ビルド前 | Q6 |
| U-RC5 | サンドボックスで購入・復元・解約の実機テスト | 申請前 | `docs/09` 1-9 |
| U-AD1 | AdMob: アカウント・アプリ登録 → 実 `ADMOB_APP_ID`、広告ユニット ID 5 本 → `project.yml` 反映（**`ADMOB_APP_ID` は空にしない — IOS-7**） | 実配信前 | `docs/plans/admob-integration/plan.md` §10.1 U1〜U5 |
| U-AD2 | AdMob: 非パーソナライズ配信・カテゴリブロック・レーティング G | 実配信前 | 同 U4・`docs/08` §3.4 |
| U-AD3 | `app-ads.txt` を App Store の「マーケティング/サポート URL」と同じドメイン（`meigicho.app` 想定）に設置 | 実配信前 | AdMob 管理画面の指示 |
| U-AD4 | SKAdNetwork 公式リストの取得（= Q1） | T3 前 | Q1 |
| U-WEB | `https://meigicho.app/terms` / `/privacy`（＋サポート URL）の公開。文面は `docs/08` §2.6・§5 チェックリスト、法務確認（会員番号の平文保存を含む — `CLAUDE.md`） | 申請前 | `docs/08` §2.6 |
| U-SIWA | （Q5）Apple Developer で `jp.meigicho.app` に Sign in with Apple capability を有効化 → match / manual のプロビジョニングプロファイル再生成・GitHub Secrets 更新 → T6 をマージ | T6 マージ前 | `docs/11` §4.2 |
| U-PRIV | App Store Connect の App Privacy を `docs/08` §2.7（更新後）+ Google の AdMob データ開示ガイドに従って入力。トラッキング「なし」 | 申請前 | `docs/12` §5 |
| U-META | スクリーンショット・説明文・レビューノート・デモアカウント | 申請前 | `docs/08` §1、`docs/12` §10 |
| U-LEGAL | Resend の委託先追記・パスワードリセットメール・会員番号平文保存の法務確認 | 本番運用前 | `CLAUDE.md` 既知の未整備 |

---

## 8. 並列実行可能なタスク

ファイル所有（同時に触らせない）:

| ファイル | 所有タスク |
|---|---|
| `meigicho/project.yml` | **T1 → T2 → T3 → T6 を 1 人が直列で**（同一ファイル） |
| `meigicho/App/Info.plist` | T3 |
| `meigicho/App/Purchases/RevenueCatPurchasesService.swift` | T1b（不採用なら T1） |
| `meigicho/App/MeigichoApp.swift`、Domain Purchases 一式 | T1b |
| Features `Account/*`・`Monetization/PaywallView.swift` | T4 |
| docs | T5 |

| Wave | 並列に発行するもの | 備考 |
|---|---|---|
| Wave 1 | **A**: T1 → T2 →（Q1 回答済みなら）T3 →（Q5 採用なら）T6（swift-developer 1 名・`project.yml` 所有）／ **B**: T4（swift-developer）／ **C**: T1b（swift-developer opus） | A/B/C はファイルが重ならない。T3 は Q1 待ちなら A から外し、回答後に同じ担当者で追加 |
| Wave 2 | ユーザー Mac 作業 §6 M-0〜M-10 | Wave 1 全完了後（pbxproj 再生成は 1 回にまとめる。T3 が遅れる場合は T3 後に M-1〜M-6 をもう一度） |
| Wave 3 | T5（docs）と code-reviewer（**別セッション**、差分 `main...HEAD`、保存先 `docs/plans/store-submission/review.md`） | T5 は Mac 検証結果を反映して書く |

---

## 9. 引き渡しプロンプト案（`06-delegation-prompts.md` の 7 要素）

### A: swift-developer（T1 → T2 → T3 → T6）

```
1. 目的: 初回 App Store 申請（課金・広告込み）に向けた iOS プロジェクト設定変更。docs/plans/store-submission/plan.md の T1/T2/T3/T6。
2. 対象: /home/user/otakuApp（ブランチ claude/keen-thompson-8sqq7t）。meigicho/project.yml、meigicho/App/Info.plist、
   新規 meigicho/App/PrivacyInfo.xcprivacy、新規 meigicho/App/Meigicho.entitlements、meigicho/App/Purchases/RevenueCatPurchasesService.swift（T1b 不採用時のコメントのみ）。
   まず .claude/skills/implementing-robustly/SKILL.md を読み従う。requirements.md / plan.md / questions-requirements.md を読む。
3. やること: plan.md §4 の T1 → T2 → T3 → T6 を順に（T3 は questions Q1 の [Answer] が空なら実施しない。T6 は Q5 が (b) なら実施しない）。
4. 既存例: meigicho/App/Ads/AdRendererFactory.swift（空設定→Disabled の形）、project.yml の GoogleMobileAds ブロック（コメントの書き方）。
5. 制約: 実キー/実IDを書かない（REVENUECAT_API_KEY・ADMOB_UNIT_*・GOOGLE_* は空、ADMOB_APP_ID はテストIDのまま）。
   SKAdNetwork ID を推測で書かない。NSUserTrackingUsageDescription を足さない。PurchasesServiceFactory.swift を変更しない。
   pbxproj / Package.resolved は手編集しない（Mac でユーザーが再生成）。IOS-7・IOS-8・IOS-12（.claude/rules/feedback_review_patterns.md）。
   Features / Domain / BE / Prisma / アバター関連は触らない。
6. 完了条件: plan.md §5.1 のコマンドが全て期待どおり。xcodebuild / xcodegen / swift test はこの環境に無いので「未実施（Mac 必要）」と書く。ビルド成功を主張しない。
7. 報告: 日本語。①変更ファイル（file:line）②§5.1 の実行結果（出力を貼る）と T2 の Required Reason API grep 結果 ③残課題（Mac 検証 §6 が未実施である旨を含む）。
```

### B: swift-developer（T4）

```
1. 目的: 設定画面とログイン画面に利用規約・プライバシーポリシーへのリンクを置き、URL 定数を一本化する（App Store Guideline 5.1.1(i)）。plan.md T4。
2. 対象: /home/user/otakuApp/meigicho/Packages/Features/Sources/Features/ の Account/LegalLinks.swift（新規）、Monetization/PaywallView.swift、Account/AccountView.swift、Account/SignInView.swift。
   まず .claude/skills/implementing-robustly/SKILL.md を読み従う。
3. やること: plan.md §4 T4 の 1〜4（Q3 が (b) なら 4 は実施しない）。
4. 既存例: PaywallView.swift:66-67,183-187（リンクボタンのスタイル）、AccountView.swift:122-123（SectionHeader + カード）。
5. 制約: URL リテラル https://meigicho.app/terms と /privacy は LegalLinks.swift の 1 箇所だけ。AccountView は authProvidersCard の後〜ログアウト前への追加のみ（アバター PR #28 と衝突させない）。
   WebView は作らない（openURL）。project.yml / App / Domain は触らない。
6. 完了条件: plan.md §5.1 の AC-SS-12 grep が各 1。xcodebuild はこの環境に無いので未実施と明記し、M-9 の手動確認手順を報告に含める。
7. 報告: 日本語。①変更ファイル（file:line）②grep 結果 ③残課題。
```

### C: swift-developer（T1b・Q4 採用時、model: opus）

```
1. 目的: RevenueCat 実キー投入時に、未 configure の Purchases.shared に触れて落ちる経路と、ユーザー切替時の二重 configure を塞ぐ。plan.md T1b。
2. 対象: /home/user/otakuApp/meigicho/Packages/Domain（PurchasesTypes.swift・Stores/PurchasesStore.swift・Tests/DomainTests/PurchasesStoreTests.swift 新規）、
   meigicho/App/Purchases/{RevenueCatPurchasesService,DisabledPurchasesService}.swift、meigicho/App/MeigichoApp.swift:116。
   まず .claude/skills/implementing-robustly/SKILL.md を読み従う。
3. やること: plan.md T1b の Red（AC-SS-15〜18 + 回帰をテストに）→ Green 1〜5。エラー文言は plan のとおり。
4. 既存例: Domain/Tests/DomainTests/ProfileStoreTests.swift / ShareLinkStoreTests.swift（fake の書き方）、PurchasesStore.swift の既存構成。
5. 制約: PurchasesServiceFactory.swift と project.yml は触らない（A の所有）。Features・BE は触らない。IOS-13（await 後の後始末で新しい状態を消さない）に注意:
   resetSession の logOut 待ちの間に別ユーザーの configureIfNeeded が走っても configuredUserID を消さない順序にする（configuredUserID = nil を await の前に）。
6. 完了条件: この環境には swift が無いので swift test は実行不能。テストとコードを書き終えた上で「Red/Green 未実行（Mac 必要）」と明記する。緑を主張しない。
7. 報告: 日本語。①変更ファイル（file:line）②書いたテストケースと AC の対応 ③残課題（Mac で `swift test --package-path meigicho/Packages/Domain` が必要）。
```

### code-reviewer（Wave 3・別セッション）

```
差分: main...claude/keen-thompson-8sqq7t。観点: .claude/rules/04-review.md + feedback_review_patterns.md（特に IOS-7/8/12/13）。
plan.md §5.2 G-PBX を実行し、Mac 生成物（pbxproj / Package.resolved）がコミットされているか確認。
PrivacyInfo.xcprivacy と docs/08 §2.7・docs/12 §5 の一致、URL 定数の一本化、実キー混入なしを確認。
スコープ外（指摘不要）: アバター、BE、ATT/UMP、CI 変更。結果は docs/plans/store-submission/review.md に保存。
```

---

## 10. リスク

| # | リスク | 対策 |
|---|---|---|
| R1 | `RevenueCatPurchasesService.swift` は実 SDK に対して Swift 6 strict concurrency で**ビルドされた記録が無い**（STATUS §3: 追加直後に衝突で無効化）。コンパイルエラーが Mac で初めて出る可能性 | M-4 で検出。修正は同ブランチで swift-developer に戻す（App 層のみ） |
| R2 | pbxproj 未再生成のまま main マージ → CI が課金無し・manifest 無しの TestFlight ビルドを**エラー無しで**上げる | G-PBX をマージ条件にする（D2）。**追記（review 中-3 対応）**: `RevenueCatPurchasesService.swift` 末尾の `#if !canImport(RevenueCat) #error` により、未再生成のままではビルド自体が失敗する（黙って課金無しで出ない）。Mac 再生成まで本ブランチはビルドできないのが意図どおり |
| R3 | 再生成で既存ドリフトが消える | M-0 で事前確認、Q7 で既知分は project.yml に移す |
| R4 | T6 を capability 未設定のままマージ → CI 署名失敗 | U-SIWA 完了まで T6 マージ禁止 |
| R5 | アバター PR と `AccountView.swift` が衝突 | 追加位置を限定（N7）。後からマージする側が解消 |
| R6 | SKAdNetwork リストが古くなる | `project.yml` のコメントに取得日を書き、更新は丸ごと差し替え |
