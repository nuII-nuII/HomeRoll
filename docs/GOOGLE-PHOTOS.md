# HomeRollでGoogleフォトを閲覧する実験

2026年12月11日。上流 HomeRoll v1.0.35、コミット `bea9453` を基準にした。

## 実装した範囲

Googleフォトでリンク共有されているアルバムを、HomeRollから直接開く。ログイン画面またはImmichライブラリのメニューにある **Google Photos shared album** を選択する。対応するリンクは `photos.app.goo.gl` の短縮リンクと `photos.google.com/share/…?key=…` の共有リンク。リンクを知っている人はアルバムを開けるため、実験には公開して差し支えない素材を使う。

- 初期表示は5列。取得できた撮影日時順に並べ、最新側から開く。撮影日時の取得は非公開仕様に基づく。表記にはiPhoneの現在のタイムゾーンを使う。
- 上流の `PhotoGrid`、`ViewerView`、`ZoomScroll` を再利用する。ピンチによる列数変更、横スワイプ、写真のズーム、グリッドからの拡大遷移と下スワイプでの復帰を実機で確認できる。
- 共有ページに埋め込まれた最初のページを読む。続きが明示されていれば画面に表示する。動画はサムネイルと再生経路を用意した。再生時の配信やデコーダーの挙動は実機確認が必要。
- 画像は必要に応じて512px以内のサムネイルと2048px以内のプレビューを要求する。近傍のサムネイルは上流のグリッドが先読みする。画像キャッシュはメモリ上で、共有アルバムを閉じると該当分を破棄する。共有リンクと配信URLもセッション中だけ保持する。
- 共有アルバムの機能は閲覧専用。専用の画像取得経路はImmichの認証、端末の写真アクセス、永続オフライン保存を使わない。Googleのアカウント認証、書き込み、リンク共有の設定変更もこの経路には含まない。

## 上流の構造とビルド

HomeRollはGPL-3.0のSwift 6アプリ。SwiftUIが画面を構成し、UIKitのコレクションビューが写真グリッドとピンチを担当する。画像処理にはImageIO、動画にはAVFoundationを使う。取得時点の `project.yml` にSwift Package依存はなく、アプリ、共有拡張、ウィジェットをXcodeGenで生成する。必要環境はiOS 26、Xcode 26、XcodeGen。上流の `build-ipa.sh` が端末向けビルド、アドホック署名、IPAのパッケージングを行う。検索、カテゴリ、人物候補、画像修復の一部にはImmich側の機能やオプションのDockerサービスが関わる。[HomeRoll上流](https://github.com/silentprovider423/HomeRoll)

通常のフィードは `ImmichClient` の `/timeline/buckets` と `/timeline/bucket` を `TimelineStore` が読み、`Asset` と `GridItemRef` に変換する。写真の先読み、詳細、アルバム、人物、検索、位置情報、バックアップはそれぞれの画面やサービスでもImmichに直接依存する。今回の接続は `App/GooglePhotos/` で既存の表示用型に変換する。上流への差分は接続の入口、画像の読み分け、ビューアの閲覧専用制御が中心。上流の更新時には、この範囲とテストを一緒に確認する。

## Googleフォトの取得経路

| 手段 | 取得できる範囲 | 制約 |
| --- | --- | --- |
| 公式 Library API、rclone | アプリ自身が作成した写真・動画・アルバム | 2025年3月31日に既存ライブラリ向け読み取りスコープ廃止。写真を既にバックアップしている今回の用途に必要な一覧を取得できない。[認可スコープ](https://developers.google.com/photos/overview/authorization) · [rclone](https://rclone.org/googlephotos/) |
| 公式 Picker API | Googleの画面で明示的に選択した写真・動画と撮影時刻、寸法など | セッションとOAuth同意が必要。素材URLは60分で失効する。汎用ギャラリーを代替する用途は開発者ポリシーの禁止例に含まれる。[Picker](https://developers.google.com/photos/picker/guides/media-items) · [開発者ポリシー](https://developers.google.com/photos/support/api-policy) |
| 公式 Ambient API | 選択されたメディアソースから写真を表示 | スマートTV・フォトフレーム等向けの用途とOAuthフロー。今回のiPhone常用ギャラリーでの適用根拠は得られなかった。[Ambient API](https://developers.google.com/photos/ambient/guides/about) |
| Data Portability API／Takeout | データのコピーとGoogle側で生成されるアーカイブ | 一覧から画像を必要なときだけ取得する用途とは特性が異なる。定期エクスポートには同意期間・頻度の制約、アプリ公開時には審査がある。移行や独立バックアップの経路として検討できる。[Data Portability](https://developers.google.com/data-portability) · [時間制限付きアクセス](https://developers.google.com/data-portability/user-guide/time-based) |
| Google Photos Toolkit | GoogleフォトのWebセッション内でライブラリやアルバムなどを参照。削除などの変更操作も実装されている | Webのログイン前提と非公開仕様への依存。一般ユーザー向けの読み取り専用OAuth権限を確保できない。[GPTK](https://github.com/xob0t/Google-Photos-Toolkit) |
| gpmc、gotohp | モバイル内部API。ライブラリのページ、サムネイル、ダウンロードや動画マニフェストの実装例がある | 公式クライアント向け認証情報に依存。トークンに強い権限があり、失効や仕様変更時の復旧も課題。今回はソース調査まで。[gpmc](https://github.com/xob0t/gpmc) · [gotohp](https://github.com/xob0t/gotohp) |
| リンク共有ページ | 共有済み項目のID、日時、サイズ、プレビューURL、一部の動画情報 | 資格情報なしで動くが、リンクでアクセスできる範囲のみ。ページの構造や配信URLは非公開仕様で、変更や失効があり得る。[共有設定](https://support.google.com/photos/answer/9789702) · [実装事例](https://github.com/vikas5914/google-photos-album-image-url-fetch) |

今回の実験は、ユーザーが入力した共有リンクの取得とその配信URLへの画像リクエストに限定した。画像取得はHTTPSのGoogle配信先に限定し、CookieストレージとURLキャッシュを使わない。Googleの規約はrobots.txtなどの機械可読な指示に反する自動アクセスを制限している。確認時点のrobots.txtでは `/share/` と `/shared` は別のパスで、`/shared` や `/people` などが制限されていた。これは共有ページの取得仕様をGoogleが保証または承認しているという意味ではない。公開配布を計画する場合は、配布時点の条件を確認する。[利用規約](https://policies.google.com/terms) · [robots.txt](https://photos.google.com/robots.txt)

## 直接改造とImmich互換中継

| 案 | 利点 | コスト |
| --- | --- | --- |
| 直接改造 | 中継なし。Google配信先から端末へ直接読み込み。接続先ごとの機能を画面で制御できる | 上流のグリッドとビューアに接続点が必要。Google側のデータ取得手段と障害への対応はiOS側で保守する |
| Immich互換中継 | HomeRollの取得処理を再利用しやすい。中継側でメタデータの変換、索引、再試行を実装できる | 常時稼働先が必要。少なくともログイン、ユーザー情報、タイムライン、画像・動画の互換性を保ち、検索、人物、位置情報は別に実装する。中継を置いてもGoogle側の認証や利用条件は変わらない |

今回の範囲は直接改造を採用した。非公開ライブラリ全体をGoogleフォトに置いたまま読む方式は保留。非公式認証の取扱いは実データの安全性に直結するため、共有アルバムの実機検証とは切り離す。非公開のまま使うことを優先する場合は、エクスポートを別ストレージへ取り込む案が比較対象になる。

今後、検索は取得できた日時・ファイル名・説明などの範囲が前提になる。地図には座標の取得元と位置情報の取り扱いが必要。人物はGoogleフォトの人物グループを流用できる前提で設計せず、独立した端末内処理や既存Immichとの連携を評価する。公式Photos APIを使った顔クラスタリングは開発者ポリシー上の禁止用途。[開発者ポリシー](https://developers.google.com/photos/support/api-policy)

## ビルドとiPhone確認

1. GitHubの自分のフォークへ `experiment/google-photos` をpushする。フォークでワークフローが無効なら **Actions** タブで有効化し、ブランチへpushする。
2. **Actions → Build SideStore IPA** の成功した実行から **HomeRoll-GooglePhotos-IPA** をダウンロードし、ZIPを展開する。
3. iOS 26のiPhoneで展開した `HomeRoll.ipa` をファイルに保存する。SideStoreの **My Apps → ＋** から選択する。SideStoreのセットアップやインストール時のVPNは[公式手順](https://docs.sidestore.io/docs/installation/prerequisites)を参照。既存HomeRollと同じ上流Bundle IDなので、併用する場合はSideStoreでの衝突を先に確認する。
4. HomeRollの **Google Photos shared album** に開ける共有リンクを貼る。初期5列、最新が下、ピンチ、タップ時の拡大アニメーション、横スワイプと下スワイプでの復帰、動画の再生、共有解除後の再接続時エラーを確認する。
5. ストレージ削減の判断は、実機検証に加えて写真のバックアップを別途確認してから行う。

macOSのローカルビルドはXcode 26とXcodeGenを使い、リポジトリ直下で `./build-ipa.sh` を実行する。出力は `build-ipa/HomeRoll.ipa`。CIは同じスクリプトを使い、IPAのZIP構造を検査する。

## 確認したこと

Swift 6.2.3でフィクスチャテストを実行した。不正リンク・外部配信ホストの除外、時系列、重複排除、動画メタデータ、先頭ページの判定を確認した。同じSwift実装で公開サンプルの短縮URLから写真5枚・動画1本を取得できた。別の公開サンプルのHTMLから写真111枚を抽出した。サンプルの画像と動画の配信URLが実際に応答することも確認した。iOS SDKでのビルド、IPA生成、SideStore導入とジェスチャーの実機確認は未実施。
