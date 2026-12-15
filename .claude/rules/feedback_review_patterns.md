# 過去頻出バグパターン (SSOT)

このファイルが**頻出バグパターンの単一の正**。
`04-review.md` / `code-reviewer` / `nest-developer` / `swift-developer` は本ファイルを参照する。
**重複コピーを各所に置かない**。

実害が出たパターンを載せる。初期セットは設計上の再発リスク（観測前の予防観点）。
新たに再発したらレビュー後にここに追記する。

---

## バックエンド (NestJS: apps/api)

| # | パターン | 検出観点 |
|---|---|---|
| BE-1 | **ID 型の契約ミス** | 主キーは UUID（クライアント発行 UUID v7）。cuid 前提や誤った pipe / 検証を持ち込まない。`:id` は契約どおり受け、service で存在・所有者確認 |
| BE-2 | **クエリ/ボディ enum の黙殺フォールバック** | 未知値を黙って別値に落とさない。受理側・DTO・iOS 送信値を揃える。未知は 400 か明示ログ |
| BE-3 | **レイヤ違反 (Prisma 直叩き)** | Controller / UseCase から Prisma を直接叩かない。Service まで。ADR-009 |
| BE-4 | **Guard / ownerId スコープ漏れ** | 認証必須エンドポイントに Guard 漏れ、他ユーザーの id 直指定で読み書きできる経路は重大。共有公開 API は意図的に公開しマスキングを確認 |
| BE-5 | **prisma 実行ディレクトリ間違い** | 正は `apps/api/prisma/schema.prisma`。コマンドは `apps/api/` で実行 |
| BE-6 | **Prisma 例外の envelope 漏れ** | P2002(既存idへのPOST)/P2025(対象行なし)が AllExceptionsFilter で INTERNAL 500 になっていないか。契約上の CONFLICT 409/NOT_FOUND 404 に写すか、Service 側で事前検出する |
| BE-7 | **`@updatedAt` を「相手が見たか」の比較基準に使う** | 閲覧カウンタ更新（`view_count` など）自体が `updated_at` を進める。閲覧開始時刻で `last_viewed_at` を打つと `last_viewed_at < updated_at` が常に成立し、未読が二度と消えない。副作用の**後に**時刻を取り直すか、比較基準を内容変更に寄せる |
| BE-8 | **DTO プロパティにデコレータが 1 つも無い** | グローバル `ValidationPipe` は `whitelist: true, forbidNonWhitelisted: true`（`app.setup.ts`）。検証デコレータの無いプロパティは「未知の余計なプロパティ」として毎回 400 (`property X should not exist`) になる。形の検証を Service に委ねる場合でも `@IsObject()` 等を最低 1 つ付ける。DTO spec は素の `validate(dto)` だと再現しないので、whitelist 付きで検証する |
| BE-9 | **同じデータに書き込み経路が 2 本あるのに、検証が片方にしか無い** | REST (`POST /v1/applications`) は `assertOwned` で FK 所有者を検証していたのに、同期 (`POST /v1/sync/push`) は payload 内の FK を無検証で受けていた。他人の `event_id` を指定した申込が accepted され、被害者のツアー表に混入することを実測で確認（2026-08-14）。**書き込み経路を増やしたら、既存経路の検証を全て移植したか突き合わせる**。さらに FK 検証を足すときは **mapper / DTO 側から FK を全列挙して照合する** — 今回 `applications.rep_membership_id`（nullable・iOS も送信）だけ漏れ、同じ穴が 1 本残ったのをレビューで検出した |
| BE-10 | **トランザクション内の検証に `this.prisma` を使う** | 同一バッチで先に作った親（tours→events→applications の依存順 push）が見えず、正常系が全滅する。検証クエリは必ず引数で渡された `tx` を使う。**spec の `$transaction` モックが `tx` に `prisma` 自身を渡していると、この改悪をテストが検出できない**（別インスタンスを渡し、ルートの `prisma.*` が呼ばれていないことをアサートする） |
| BE-11 | **単一トランザクション内で per-item try/catch → reject を返す設計は、DB 例外が起きると accepted が嘘になる** | Postgres はトランザクション内で1クエリでもエラーになると abort 状態になり、以後 COMMIT しても暗黙 ROLLBACK される。`$transaction` 内でmutationごとに try/catch して個別に `rejected` へ積むだけの実装だと、**先に成功したはずの mutation もロールバックされて消えるのに、レスポンスは `accepted` のまま**という虚偽成功応答になる（`sync.service.ts`のpushで実測。同一バッチで正当な名義作成→ツアー名unique違反の順に送ると、名義がDBに保存されないのに`accepted`に含まれた。2026-08-18）。対策は二段構え: ①想定される例外（unique違反等）は**事前チェックで発生自体を防ぐ**（`tx`で`findFirst`してからupsert） ②予期しないDB例外（`AppError`以外）は握り潰さず**rethrowしてpush全体を失敗させる**（outboxは何もmarkSyncedされないので安全に再送できる。個別rejectで返すのは、ビジネスロジック起因の`AppError`だけに限定する） |

## iOS (SwiftUI: meigicho)

| # | パターン | 検出観点 |
|---|---|---|
| IOS-1 | **未接続 View / Feature のデッドコード化** | 新規画面は遷移元・`AppRoute` / Tab 配線までが完了。死にコードを手本にしない |
| IOS-2 | **API 契約のパース追従漏れ** | BE のフィールド追加・改名・enum 変更に Network/Domain が追従しないと黙って欠落する。BE 変更時は対向を必ず grep |
| IOS-3 | **UI だけ在って配線が無い** | ボタン空・Repository 未接続・Sync 未配線。縦串 (UI→Store→Repository→Local/API) が通って完了 |
| IOS-4 | **仕様にない入力制約 / プラン上限の誤実装** | Free 名義上限など仕様と矛盾するバリデーション。`docs/01` / `07` と突き合わせる |
| IOS-5 | **パッケージ依存の逆流** | Features が DataStore/Network を直接参照しない（Composition Root で注入）。Domain に SwiftData を持ち込まない（`docs/05`） |
| IOS-6 | **`AuthState.signedOut` = ログアウトと決めつける** | オフライン起動の復帰失敗 (`SessionRestoreResult.unavailable`) でも `.signedOut` になる。ここでローカル DB / 同期カーソルを消すと未送信の編集が飛ぶ。破棄は Keychain のトークンが実際に消えているかで判定する |
| IOS-7 | **SDK をリンクしただけで起動時に落ちる設定を空のまま置く** | GoogleMobileAds の `GADApplicationIdentifier` は空文字 / キー欠落だと SDK が起動時検証で NSException を投げる（`GADMobileAds.start` を呼ばなくても落ちる）。「未設定なら初期化しない」ファクトリでは防げない。SDK 追加時は `xcodebuild build` だけで完了とせず、**シミュレータに install → launch してプロセス生存を確認**する |
| IOS-8 | **`project.yml` を直して `xcodegen generate` を忘れる** | ビルド設定と Info.plist の変数展開は `Meigicho.xcodeproj/project.pbxproj` に焼き込まれている。再生成しないと変更が効かず「直したのに直らない」になる |
| IOS-9 | **`GeometryReader` で高さを固定して子を包む** | `GeometryReader` は子をクリップせず理想サイズも尊重しない。固定高で包むと中身が後続コンテンツに重なる。高さは `.frame(minHeight:)` で下限として確保し、`GeometryReader` は `background` に置いて幅の計測だけに使う |
| IOS-10 | **`UIViewRepresentable` の中身を非同期で差し替えても SwiftUI は測り直さない** | SwiftUI が `sizeThatFits` を呼ぶのは中身が空のロード前だけ。あとから `UIHostingController.view` を貼っても枠は伸びず、はみ出して後続コンテンツに重なる（IOS-9 と同じ症状・原因は別）。UIKit 側で実寸を測って `@State` へ返し、`.frame(height:)` を確定させる |
| IOS-11 | **`MainActor.assumeIsolated` を「たぶんメインで呼ばれる」コールバックで使う** | `BGTaskScheduler.register(forTaskWithIdentifier:using:)` の `using: nil` は**デフォルトのバックグラウンドキュー**（メインキューではない）。そこで `assumeIsolated` すると実行時トラップで即クラッシュする。バックグラウンド起動でしか再現せずビルドもシミュレータも素通りする。キューを取るAPIは `DispatchQueue.main` を明示するか、`Task { @MainActor in }` に逃がす |
| IOS-12 | **Apple のフレームワークと同名のローカル SPM パッケージを作る** | 自作 HTTP 層を `Network` と名付けると Apple の `Network.framework` を隠す。Xcode 統合 SPM はパッケージのモジュール検索パスを全ターゲットで共有するので、**依存していないターゲットでも**ビルド順しだいで解決先が入れ替わる（クリーンビルドは通るのに 2 回目で `cannot find type 'NWPathMonitor'`）。`warning: 'X' is missing a dependency on 'Network'` が出たら赤信号。検証はクリーンビルド 1 回では足りず、**該当ファイルを touch した増分ビルド**まで見る。2026-08-09 に `Networking` へ改名して解消 |
| IOS-13 | **`await` の後で「自分の書き込みを打ち消す」後始末を書く** | 中断中に別経路が**より新しい**状態を書いていると、打ち消しがその新しい状態まで消す（ログアウト競合を直したら、サインイン直後にサイレントログアウトする経路が生まれる）。共有ストア（Keychain 等）への変更は**決定順に直列化**して「最後に決めた操作が最後に反映される」ようにする。後付けの undo で辻褄を合わせない。中断から戻った操作が反映してよいかの打ち消し判定は、ユーザー ID ではなく**決定ごとの世代番号**で比較する（同一 ID で「ログイン→ログアウト→再ログイン」の ABA になると ID 比較は破れる。store-submission `PurchasesStore`、2026-12-14） |

## インフラ (Terraform / GitHub Actions: infra/terraform, .github/workflows)

| # | パターン | 検出観点 |
|---|---|---|
| INFRA-1 | **Cloud Run の予約環境変数を明示指定する** | `PORT` は Cloud Run が `ports.container_port` から自動注入する予約名。`env` で渡すと API が `reserved env names were provided: PORT` で apply/deploy ごと拒否する（`K_SERVICE` 等も同様） |
| INFRA-2 | **値の無い Secret を参照した Cloud Run を作ろうとする** | Secret Manager の「箱」だけ作って値を入れない状態でリビジョンを作ると起動失敗 → `terraform apply` 自体がエラーになる。「箱を作る apply → 値投入 → 本 apply」の順を手順書に書く |
| INFRA-3 | **PR で走る `terraform plan` に書き込み権限のSAを渡す** | plan は PR ブランチの HCL（provider 設定・data source）を CI 上で評価する＝PR の内容が実行される。plan 用は読み取り専用SAに分け、強権限SAは `attribute.job_workflow_ref` で apply ワークフローに限定する |
| INFRA-4 | **WIF の principalSet がコメントより広い** | `attribute.repository/...` はリポジトリ全体（全ブランチ・全ワークフロー）を指す。「main だけ」と書いてあっても実際は絞れていない。ブランチ/ワークフロー限定には対応する attribute を `attribute_mapping` に足す |
| INFRA-5 | **Terraform 管理外リソースへの権限付与漏れ** | state 用 GCS バケットは Terraform 管理外。CI 用SAのプロジェクトロールに GCS 権限が無いと `terraform init` が 403。バケット側 IAM を手順書に含める |

---

## 運用

- レビューは本表をチェックリストとして使う
- 実装時に本表を意識する
- 新規再発は修正後に 1 行追記する
