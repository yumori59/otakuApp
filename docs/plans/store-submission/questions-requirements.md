# questions — store-submission（初回 App Store 申請に向けたコード変更）

起票: 2026-12-14（aidlc-planner）。`requirements.md` / `plan.md` と対で読む。
`[Answer]:` が空の項目は **既定案（Default）を仮定して計画を書いている**。異なる回答が来たら plan の該当タスクを差し替える。

確定済み（オーケストレーター経由のユーザー決定・2026-12-14）:

- 初回リリースに **課金（RevenueCat）と広告（AdMob）を含める**
- アバター機能（PR #28 / `cursor/avatar-*`）は申請後。本計画では触らない
- 実キー・実 ID（`REVENUECAT_API_KEY` / `ADMOB_*` / `GOOGLE_*`）はエージェントが書かない。空のまま（AdMob のテスト App ID は現状維持）

---

## Q1. SKAdNetworkItems の ID リスト（T3 のブロッカー）

計画作成環境からは Google の公式ページ（developers.google.com）に到達できず（プロキシで 403）、最新リストを取得できなかった。
**推測で ID を書かない**方針のため、T3 は値の入手待ち。

- 入手元: Google AdMob iOS「Quick start」→「Update your Info.plist」節の `SKAdNetworkItems`（Google 自身の ID と、Google が案内する第三者購入者の ID の一覧）
- 必要なもの: 上記ページの XML/リストをそのまま（`<key>SKAdNetworkIdentifier</key><string>xxxx.skadnetwork</string>` の列）

選択肢:
- (a) ユーザーが公式リストを取得して本ファイルに貼る → 実装者がそのまま `project.yml` に転記する
- (b) Google 自身の ID 1 件のみ入れる（第三者購入者分は入れない）。この場合も **ID 値は公式ページで確認したものをユーザーが貼る**
- (c) 初回申請では入れない（`SKAdNetworkItems` は審査の必須要件ではない。アトリビューションが効かないだけで NPA 固定の広告配信自体は動く）

Default: (a)。回答が来るまで T3 は着手しない。他タスクは T3 を待たずに進める。

[Answer]: (c) 暫定（2026-12-14 オーケストレーター判断）: ID を推測できないため **T3 は本 PR から除外**。ユーザーが公式リストを貼った後に別コミットで実施。審査必須ではない
---

## Q2. PrivacyInfo.xcprivacy の収集データ種別 — `docs/08` §2.7 表と実装の食い違い

`docs/08-compliance-risk.md` §2.7 の表には **実装に存在しない収集元** が含まれている（2026-12-14 grep で確認）:

| §2.7 の行 | 由来（表の記載） | 実装の実態 |
|---|---|---|
| 使用状況データ > 製品の操作 | 自前の `analytics_events` | `meigicho/` に analytics の実装なし、`schema.prisma` に `analytics_events` なし |
| 診断 > クラッシュデータ / パフォーマンス | Sentry | `meigicho/` / `apps/api` に Sentry なし（roadmap 1-14 未着手） |
| 識別子 > ユーザーID | 「Supabase Auth」/ RevenueCat | Supabase Auth は使っていない（NestJS 発行 JWT のユーザー UUID）。ユーザー ID の収集自体はある |

選択肢:
- (a) **実装に存在するものだけ宣言する**（メール / ユーザーID / その他のユーザーコンテンツ / 購入履歴 / デバイスID）。§2.7 表の未実装 2 行に「未導入（導入時に追加）」の注記を入れ、ユーザーIDの由来を修正する
- (b) §2.7 の表どおり全行を宣言する（未実装分も過大申告）

Default: (a)。理由: 申告と実装の食い違いはどちら向きでも 5.1.1 / 5.6 のリスク（§2.7 冒頭の注意書き）で、過大申告は App Privacy ラベルが実態より悪く見えるだけ。Sentry / analytics 導入時に追加すればよい。

[Answer]: (a) 採用（Default）
---

## Q3. 「利用規約」「プライバシーポリシー」リンクをゲスト（未ログイン）にも見せるか

`AccountView`（`meigicho/Packages/Features/Sources/Features/Account/AccountView.swift:33-34`）は **ゲストのとき `SignInView` に差し替わる**ため、アカウント設定画面だけにリンクを置くとゲストからは到達できない。
App Store Review Guideline 5.1.1(i) はアプリ内から容易にプライバシーポリシーへアクセスできることを求めている。

選択肢:
- (a) ログイン済み: `AccountView` に「規約とポリシー」セクション、ゲスト: `SignInView` の末尾にも同じ 2 リンクを出す（`SignInView` は `SignInSheetView` からも使われるので、新規登録前にも規約が見える）
- (b) `AccountView`（ログイン済み）だけに置く

Default: (a)。

[Answer]: (a) 採用（Default）
---

## Q4. RevenueCat 有効化に伴う「未 configure で `Purchases.shared` を触ると落ちる」経路を本計画で塞ぐか（T1b）

本計画（キー空のまま）では `PurchasesServiceFactory` が `DisabledPurchasesService` を返すので発生しない。
**ユーザーが実キーを入れた瞬間に露出する**潜在不具合:

- `RevenueCatPurchasesService.isConfigured` は `!apiKey.isEmpty`（`meigicho/App/Purchases/RevenueCatPurchasesService.swift:20`）で、SDK を `configure` したかどうかではない
- `PurchasesStore.purchase` / `restore`（`meigicho/Packages/Domain/Sources/Domain/Stores/PurchasesStore.swift:45,66`）は `configureIfNeeded` 済みかを見ずに `service.purchase` を呼ぶ
- `configureIfNeeded` は `profileStore.profile` が取れたときだけ呼ばれる（`meigicho/App/MeigichoApp.swift:139-142`、`PaywallView.swift:86-89`）。`GET /v1/me` が失敗した状態でペイウォールの「購入」「購入を復元」を押すと、未 configure の `Purchases.shared` に触れる（RevenueCat SDK は未設定の `shared` アクセスで fatalError する — **実機/SDK での確認は未実施**）
- ログアウト → 別アカウントでログイン時に `Purchases.configure` を 2 回呼ぶ（`PurchasesStore.resetSession` は `configuredUserID` を消すだけ、`:96-99`）。RevenueCat の推奨はユーザー切替時に `logIn` / `logOut`

選択肢:
- (a) 本計画に含める（T1b: Domain `PurchasesStore` で「未 configure なら service を呼ばずエラー文言」をテスト先行、App の RC サービスは `Purchases.isConfigured` を見て `configure` / `logIn` を切り替え、`resetSession` で `logOut`）
- (b) 本計画では扱わず、実キー投入前の別タスクに回す

Default: (a)。理由: ユーザー決定で課金は初回リリースに含まれ、申請前に実キーが入るため、審査中のクラッシュ（2.1 リジェクト）に直結する。

[Answer]: (a) 採用（Default）
---

## Q5. Sign in with Apple の entitlements が無い（スコープ外だが申請ブロッカー候補）

`git ls-files` に `*.entitlements` が無く、`project.yml` / `project.pbxproj` に `CODE_SIGN_ENTITLEMENTS` も無い（2026-12-14 確認）。
`com.apple.developer.applesignin` が署名に含まれないと、TestFlight / App Store ビルドで Sign in with Apple が失敗する。
本アプリは Google ログインを提供しているので Sign in with Apple は Guideline 4.8 上必須で、**動かないと審査で落ちる**。

注意: entitlements を先に足すと、**プロビジョニングプロファイル（match / manual）に Sign in with Apple capability が入っていない場合 CI（`deploy-ios.yml`）の署名が失敗する**。ユーザー側の capability 有効化 → プロファイル再生成が先。

選択肢:
- (a) 本計画に T6 として含める（`App/Meigicho.entitlements` + `project.yml` の `entitlements` 設定）。**ユーザー作業 U-SIWA 完了まで main にマージしない**
- (b) 別計画に分ける（本計画の docs 更新で「未対応のブロッカー」として明記するだけ）

Default: (a)。

[Answer]: (b) 暫定（2026-12-14 オーケストレーター判断）: capability/プロファイル更新前に entitlements を足すと CI 署名が失敗するため **T6 は本 PR から除外**。申請前ブロッカーとして docs に明記し、ユーザー作業 U-SIWA 完了後に別 PR
---

## Q6. `REVENUECAT_API_KEY` の Release / CI への入れ方

TestFlight ビルドは CI（`.github/workflows/deploy-ios.yml` → `fastlane beta`）がコミット済みの `project.pbxproj` からビルドする。ローカル専用の xcconfig に置いたキーは CI ビルドに入らない。

選択肢:
- (a) ユーザーが `project.yml` の `REVENUECAT_API_KEY` に **RevenueCat の Public App-Specific SDK Key（`appl_...`）** を直接書いてコミットする（`ADMOB_APP_ID` と同じ扱い。公開 SDK キーはアプリバイナリの Info.plist に平文で載るので秘匿性はもともと無い）
- (b) GitHub Secret に置き、`fastlane beta` の `build_app(xcargs:)` で `REVENUECAT_API_KEY=...` を注入する（Fastfile / workflow 変更が必要。本計画のスコープ外）

Default: (a)（本計画ではキーは空のまま。投入はユーザー作業 U-RC4）。

[Answer]: (a) 採用（Default）。本 PR ではキーは空のまま
---

## Q7. `xcodegen generate` 実行時の既存ドリフトの扱い

`project.pbxproj` には `project.yml` に無い設定が入っている: `CURRENT_PROJECT_VERSION = 6` / `MARKETING_VERSION = 1`（`meigicho/Meigicho.xcodeproj/project.pbxproj:337,347,364,374`、commit `79ffa7f` で追加）。
本計画は `project.yml` 変更 → `xcodegen generate` が必須（IOS-8）なので、再生成でこれらが消える。

選択肢:
- (a) 同じ値を `project.yml` の `targets.Meigicho.settings.base` に移してから再生成する（ロスレス。値は変えない）
- (b) 消えるに任せる（fastlane `increment_build_number` が CI で毎回上書きする前提）

Default: (a)。加えて、ユーザーは **変更前の main で一度 `xcodegen generate` → `git diff`** を取り、上記以外のドリフトが無いことを確認する（plan §6 M-0）。

[Answer]: (a) 採用（Default）