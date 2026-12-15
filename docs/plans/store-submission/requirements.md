# requirements — store-submission（初回 App Store 申請に向けたコード変更）

起票: 2026-12-14（aidlc-planner）。未確定事項は `questions-requirements.md`（Q1〜Q7）。
**`[Answer]` が空の Q は Default を仮定**している。回答で変わるタスクは `plan.md` に明記した。

ロードマップ上の位置づけ: `docs/09-roadmap.md` 0-18「App Store 申請準備」（`PrivacyInfo.xcprivacy`・プライバシーポリシー公開を含む）と
1-9（課金）・1-11（AdMob）のリリース前仕上げ。**ロードマップ外の機能追加は無い**。

---

## 1. 背景とユーザー決定

- 初回 App Store 申請に **課金（RevenueCat）と広告（AdMob）を含める**（2026-12-14 ユーザー決定）
- アバター機能（PR #28 / `cursor/avatar-*`）は申請後に回す。本計画では触らない
- BE（`apps/api`）・Prisma・API 契約は変更しない（**API 契約変更なし**）

---

## 2. 現状把握（2026-12-14、一次ソースで確認）

| # | 事実 | 根拠 |
|---|---|---|
| S1 | RevenueCat の SPM 依存はコメントアウト中。理由だった `Network` 名衝突はパッケージ名 `Networking` への改名で解消済み | `meigicho/project.yml:26-31,104-106`、`docs/plans/STATUS.md` §3「RevenueCat（課金SDK）の一時無効化」・§7 |
| S2 | `PurchasesServiceFactory` は `#if canImport(RevenueCat)` かつキー非空のときだけ `RevenueCatPurchasesService` を返し、それ以外は `DisabledPurchasesService` | `meigicho/App/Purchases/PurchasesServiceFactory.swift:5-13` |
| S3 | `RevenueCatPurchasesService` のヘッダコメントは「無効化中」のまま（再有効化後は古くなる） | `meigicho/App/Purchases/RevenueCatPurchasesService.swift:6-11` |
| S4 | `RevenueCatPurchasesService.swift` は既に pbxproj の Sources に入っている（`#if canImport` で中身が空になっているだけ）。RevenueCat の **パッケージ参照は pbxproj に無い** | `meigicho/Meigicho.xcodeproj/project.pbxproj:16,257`、`XCRemoteSwiftPackageReference` は google-mobile-ads のみ（`:509-518`） |
| S5 | `Package.resolved` に RevenueCat の pin が無い | `meigicho/Meigicho.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` |
| S6 | **`App/Info.plist` は XcodeGen が `project.yml` の `info.properties` から生成する**。Info.plist だけ手で直しても `xcodegen generate` で上書きされる | `meigicho/project.yml:110-112` |
| S7 | **CI（`deploy-ios.yml` → `fastlane beta`）は `xcodegen generate` を実行しない**。コミット済みの `project.pbxproj` でビルドする | `.github/workflows/deploy-ios.yml`、`fastlane/Fastfile:84-98`、commit `4e4284a` |
| S8 | `PrivacyInfo.xcprivacy` はリポジトリに無い | `find meigicho -name '*.xcprivacy'` → 0 件 |
| S9 | `SKAdNetworkItems` / `NSUserTrackingUsageDescription` はどちらも Info.plist に無い | `python3 plistlib` で `App/Info.plist` を読んで確認 |
| S10 | Required Reason API の使用は **UserDefaults のみ**（ローカル SPM パッケージは静的にアプリへ入るので対象に含めた）: `AppEnvironment.swift:234`、`DataStore/Sync/SyncEngine.swift:56,63`、`Domain/AuthStore.swift:86,441-444`、`DesignSystem/Theme/ThemeStore.swift:14,26`、`Features/Forms/MembershipFormView.swift:43`（`@AppStorage`）。FileTimestamp / DiskSpace / SystemBootTime / ActiveKeyboards 系の API は該当なし | `grep` 結果（plan.md T2 にコマンドを記載） |
| S11 | 規約・ポリシー URL の定義は `PaywallView` の private static 2 本のみ。設定画面（`AccountView`）にはリンクが無い | `meigicho/Packages/Features/Sources/Features/Monetization/PaywallView.swift:17-18,66-67` |
| S12 | 設定画面の実体は `AccountView`（ナビ `AppRoute.account`、ホームから遷移）。**ゲストのときは `SignInView` に差し替わる** | `Features/Account/AccountView.swift:31-43`、`Features/Navigation/AppNavigationDestinations.swift:17-18`、`Features/Home/HomeView.swift:49,183` |
| S13 | `DEVELOPMENT_TEAM` は設定済み（`LK3WH7HBCH`）、`Release.API_BASE_URL` は実 URL、TestFlight 自動デプロイ導入済み。**`docs/12-app-store-release.md` はこれらを未整備として記述していて古い** | `meigicho/project.yml:72-73,90`、`.github/workflows/deploy-ios.yml`、`docs/12-app-store-release.md:14-21` |
| S14 | Sign in with Apple の entitlements ファイル / `CODE_SIGN_ENTITLEMENTS` が無い（申請ブロッカー候補 → Q5） | `git ls-files | grep entitlements` → 0 件 |
| S15 | `pbxproj` に `project.yml` に無い `CURRENT_PROJECT_VERSION = 6` / `MARKETING_VERSION = 1` がある（再生成で消える → Q7） | `project.pbxproj:337,347,364,374` |
| S16 | `docs/plans/STATUS.md` §16（公演名サジェスト）は「実装中」のままだが、PR #27 は main マージ済み・review.md は重大 0 | `git log`（`d1930e7`）、`docs/plans/event-name-suggestion/review.md` |
| S17 | 実行環境（Linux）に `swift` / `xcodebuild` / `xcodegen` / `plutil` は無い。`python3`（`plistlib`・`yaml` 6.0.3）はある | `which` で確認 |
| S18 | アバター PR（`cursor/avatar-upload-final-f7af` 等）は `AccountView.swift` を 8 行変更している（ファイル競合の可能性） | `git diff --stat main...origin/cursor/avatar-upload-final-f7af` |

---

## 3. 機能要件

### F1. RevenueCat の再有効化

| ID | 要件 |
|---|---|
| F1-1 | `project.yml` の `packages.RevenueCat`（url `https://github.com/RevenueCat/purchases-ios`、`from: 5.14.0`）と `targets.Meigicho.dependencies` の `RevenueCat` をコメント解除する |
| F1-2 | `REVENUECAT_API_KEY` が空（または空白のみ）のときは従来どおり `DisabledPurchasesService` を返す（`PurchasesServiceFactory` の判定ロジックは変えない） |
| F1-3 | 「一時無効化中」という古いコメント（`project.yml`・`RevenueCatPurchasesService.swift`）を現状に合わせて書き換える |
| F1-4 | （Q7 Default）`pbxproj` にしか無い `CURRENT_PROJECT_VERSION` / `MARKETING_VERSION` を同値で `project.yml` に移す |
| F1-5 | （Q4 Default・T1b）実キー投入時に未 configure の `Purchases.shared` に触れる経路を塞ぐ: Domain `PurchasesStore` は configure 未完了で `purchase` / `restore` を呼ばない。RC サービスは `configure` 済みなら `logIn`、セッションリセットで `logOut` |

### F2. Privacy Manifest

| ID | 要件 |
|---|---|
| F2-1 | `meigicho/App/PrivacyInfo.xcprivacy` を追加し、アプリターゲットの **Resources** にバンドルされる |
| F2-2 | `NSPrivacyTracking = false`、`NSPrivacyTrackingDomains = []` |
| F2-3 | `NSPrivacyCollectedDataTypes` は Q2 Default に従い、実装に存在する 5 種（メール / ユーザーID / その他のユーザーコンテンツ / 購入履歴 / デバイスID）を `docs/08` §2.7 の「紐づくか」「用途」と一致させて宣言。全件 `Tracking = false` |
| F2-4 | `NSPrivacyAccessedAPITypes` に `NSPrivacyAccessedAPICategoryUserDefaults` / 理由 `CA92.1` を宣言（S10）。他カテゴリは grep で該当なしを確認した上で宣言しない |

### F3. SKAdNetworkItems

| ID | 要件 |
|---|---|
| F3-1 | `project.yml` の `info.properties` に `SKAdNetworkItems`（`SKAdNetworkIdentifier` の配列）を追加し、`App/Info.plist` を XcodeGen 出力と同じ内容に揃える |
| F3-2 | **ID 値は Google 公式リストをユーザーが提供したものだけ**を使う（Q1）。推測で書かない |
| F3-3 | `NSUserTrackingUsageDescription` を追加しない（`docs/08` §2.8） |

### F4. 規約・ポリシーへのリンク

| ID | 要件 |
|---|---|
| F4-1 | 利用規約 `https://meigicho.app/terms` / プライバシーポリシー `https://meigicho.app/privacy` の URL 定数を **Features 内の 1 箇所に一本化**し、`PaywallView` もそれを参照する（重複定義禁止） |
| F4-2 | ログイン済み: `AccountView` に「利用規約」「プライバシーポリシー」のリンクを置く |
| F4-3 | （Q3 Default）ゲスト: `SignInView` 末尾にも同じ 2 リンクを置く |
| F4-4 | リンクは外部ブラウザ（`openURL`）で開く。アプリ内 WebView は作らない |

### F5. ドキュメント更新

| ID | 要件 |
|---|---|
| F5-1 | `docs/12-app-store-release.md`: U2（DEVELOPMENT_TEAM）・U5（Release API_BASE_URL）・U6（RevenueCat）・TestFlight 自動デプロイ（§8）の記述を現状に合わせる。Privacy Manifest / SKAdNetwork / 規約リンクの状態、Sign in with Apple entitlements（Q5）を反映 |
| F5-2 | `docs/plans/STATUS.md`: §3 の RevenueCat 無効化節と §6「iOS 課金の現状」を再有効化後の状態に更新、§16 を「完了・main マージ済み」に更新、§17 として本計画を追記、「最終更新」日付を更新 |
| F5-3 | `docs/09-roadmap.md` 0-18 に本計画へのリンクを追記（新規項目は追加しない — 0-18 の範囲内） |
| F5-4 | （Q2 Default）`docs/08-compliance-risk.md` §2.7 の未実装 2 行に「未導入（導入時に Privacy Manifest と App Privacy に追加）」注記、ユーザーIDの由来「Supabase Auth」を「NestJS 発行のユーザー UUID」に修正 |

### F6. Sign in with Apple entitlements（Q5 Default で採用・条件付き）

| ID | 要件 |
|---|---|
| F6-1 | `meigicho/App/Meigicho.entitlements` に `com.apple.developer.applesignin = [Default]` を置き、`project.yml` の `targets.Meigicho.entitlements` で参照する |
| F6-2 | **ユーザーがプロビジョニングプロファイルに capability を追加するまで main にマージしない**（CI 署名失敗の防止） |

---

## 4. 非機能要件・制約

| ID | 内容 |
|---|---|
| N1 | 実キー・実 ID を書かない。`REVENUECAT_API_KEY` / `ADMOB_UNIT_*` / `GOOGLE_*` は空のまま、`ADMOB_APP_ID` は Google 公式テスト ID のまま |
| N2 | **IOS-7**: GoogleMobileAds は SDK リンクだけで起動時に `GADApplicationIdentifier` を検証して落ちる。`ADMOB_APP_ID` / `GADApplicationIdentifier` を空にしない・キーを消さない。SDK 構成を変えたら **シミュレータで install → launch してプロセス生存を確認**（RevenueCat 追加もこれに該当） |
| N3 | **IOS-8**: `project.yml` を変えたら `xcodegen generate` が必須。**この環境では実行不能**なので、実装者は `project.yml` と `App/Info.plist` を手で整合させ、`project.pbxproj` / `Package.resolved` の再生成はユーザー（Mac）作業とする |
| N4 | **IOS-12**: `Network` 名衝突の再発確認は **クリーンビルド 1 回では不十分**。`Reachability.swift`（`import Network`）と `RevenueCatPurchasesService.swift` を touch した増分ビルドまで確認し、`warning: 'X' is missing a dependency on 'Network'` が出ないこと |
| N5 | **ビルド成功を未検証のまま主張しない**。この環境で実行できない検証は「未実施（Mac 必要）」と報告する |
| N6 | 振る舞いロジックの追加（T1b のみ）はテスト先行（Domain `swift test`）。設定・配線・定数・docs はテスト不要 |
| N7 | アバター（PR #28）・BE・Prisma は触らない。`AccountView.swift` の変更はアバター PR と衝突しにくい位置（ログイン方法セクションの後）に限定する |
| N8 | `PrivacyInfo.xcprivacy` / Info.plist の申告は `docs/08` §2.7・§2.8 と食い違わない（食い違いは docs 側を本計画で直す — F5-4） |

---

## 5. スコープ外（明示）

- アバター機能（PR #28）
- BE / Prisma / API 契約の変更
- 実キー・実 ID の投入、App Store Connect / RevenueCat / AdMob 管理画面の設定（ユーザー作業として plan §7 に列挙）
- 規約・ポリシー公開ページ自体の作成とホスティング（ユーザー作業）
- `deploy-ios.yml` / `Fastfile` の変更（CI で `xcodegen generate` する案は却下 — plan §2 D1）
- ATT / UMP（`docs/08` §2.8 で Phase 2）、Sentry・analytics 導入
- `ITSAppUsesNonExemptEncryption` の追加（TestFlight の輸出コンプライアンス質問を省くための任意設定。必要なら別タスク）
- スクリーンショット・説明文・レビューノート（`docs/08` §1、ユーザー作業）

---

## 6. 受入基準（要約。テスト/検証手順の詳細は plan.md §5）

| AC-ID | 内容 | 検証場所 |
|---|---|---|
| AC-SS-01 | `project.yml` に RevenueCat の package（url/from）と target dependency がある | Linux（python yaml） |
| AC-SS-02 | キー空のとき Disabled にフォールバックする判定が変わっていない（`PurchasesServiceFactory.swift` 差分なし） | Linux（git diff） |
| AC-SS-03 | クリーンビルド + touch 増分ビルドが成功し `missing a dependency on 'Network'` 警告が無い | **Mac のみ** |
| AC-SS-04 | `Package.resolved` に `purchases-ios` の pin、pbxproj に `XCRemoteSwiftPackageReference "purchases-ios"` がある | Mac で生成 → Linux で grep 可 |
| AC-SS-05 | キー空のままシミュレータで起動し、プロセスが生存。ペイウォールの「購入」で「課金機能は準備中です…」が出る | **Mac のみ** |
| AC-SS-06 | `PrivacyInfo.xcprivacy` が plist として読め、Tracking=false・5 データ種別・UserDefaults/CA92.1 を持つ | Linux（plistlib） |
| AC-SS-07 | pbxproj に `PrivacyInfo.xcprivacy in Resources` があり、ビルド成果物 `.app` 直下に `PrivacyInfo.xcprivacy` がある | Mac で生成 → grep / ビルド確認は Mac |
| AC-SS-08 | Archive の Privacy Report にアプリ本体・GoogleMobileAds・RevenueCat の manifest が含まれる | **Mac のみ** |
| AC-SS-09 | `project.yml` と `App/Info.plist` の両方に `SKAdNetworkItems` があり、値が Q1 回答と完全一致 | Linux（yaml + plistlib） |
| AC-SS-10 | `NSUserTrackingUsageDescription` が `project.yml` にも `App/Info.plist` にも無い | Linux |
| AC-SS-11 | `xcodegen generate` 後に `App/Info.plist` の差分が無い（手同期が XcodeGen 出力と一致） | **Mac のみ** |
| AC-SS-12 | `https://meigicho.app/terms` / `/privacy` の文字列リテラルが `meigicho/` 全体で各 1 箇所 | Linux（grep） |
| AC-SS-13 | ログイン済みのアカウント設定画面に 2 リンクがあり、タップで Safari が開く | **Mac/実機（手動）** |
| AC-SS-14 | （Q3）ゲストのログイン画面・ログイン要求シートに 2 リンクがあり、タップで Safari が開く | **Mac/実機（手動）** |
| AC-SS-15〜18 | （Q4・T1b）未 configure 時の purchase/restore が service を呼ばずエラー文言を出す／configure 後は呼ぶ／resetSession で service の reset が呼ばれる／同一ユーザーで再 configure しない | Domain `swift test`（**Mac のみ**） |
| AC-SS-19 | docs 12 / STATUS / 09（/ 08）が F5 どおり更新されている | Linux（目視・grep） |
| AC-SS-20 | （Q5）entitlements に `com.apple.developer.applesignin`、pbxproj に `CODE_SIGN_ENTITLEMENTS = App/Meigicho.entitlements` | Linux（plistlib / grep） |
| AC-SS-21 | （Q5）TestFlight ビルドで Sign in with Apple が成功する | **ユーザー（実機）** |
